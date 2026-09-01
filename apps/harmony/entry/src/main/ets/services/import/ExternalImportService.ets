import { common, Want, wantConstant } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo, statfs } from '@kit.CoreFileKit';
import { ImportedAsset } from '../../models/ImportedAsset';
import { ImportService } from './ImportService';
import { BoundedFileCopyService } from './BoundedFileCopyService';
import {
  evaluateExternalImportByteBudget,
  evaluateExternalImportStorageBudget,
  ExternalImportByteBudgetDecision,
  ExternalImportRejectionSummary,
  externalImportReceiptMessage,
  externalShareFileName,
  isDirectExternalImportFile,
  isSafeExternalReceiptId,
  isSupportedExternalShareUri,
  LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES,
  LUMEN_EXTERNAL_IMPORT_MAX_FILES,
  LUMEN_SHARE_ACTION_MULTIPLE,
  LUMEN_SHARE_ACTION_SINGLE,
  normalizeExternalShareUris,
  safeExternalShareFileName
} from './ExternalImportMath';

const INBOX_DIRECTORY_NAME: string = 'lumen-share-inbox';
const RECEIPT_SUFFIX: string = '.receipt.json';
const RECEIPT_KIND: string = 'lumen-external-import-receipt';
const RECEIPT_SCHEMA_VERSION: number = 1;
const MAX_RECEIPT_BYTES: number = 2 * 1024 * 1024;

interface ExternalImportCopyOutcome {
  accepted: boolean;
  bytes: number;
  reason: ExternalImportByteBudgetDecision;
}

export type ExternalImportReceiptMode = 'single' | 'multiple' | 'failed';

export interface ExternalImportReceipt {
  kind: string;
  schemaVersion: number;
  receiptId: string;
  receivedAt: string;
  mode: ExternalImportReceiptMode;
  asset?: ImportedAsset;
  inboxUris: string[];
  displayNames: string[];
  rejectedCount: number;
  message: string;
}

export interface ExternalImportReceiveResult {
  handled: boolean;
  acceptedCount: number;
  message: string;
}

/**
 * 系统分享/近场文件 Want 接收层。授权 URI 在 Ability 收到后立即
 * 复制进沙箱：单文件进入通用导入库，多文件保留在持久收件箱，
 * 由页面让用户选择 HDR/堆栈/全景/银河/延时后才创建真实 AssetSet。
 */
export class ExternalImportService {
  private static pendingReceipts: ExternalImportReceipt[] = [];
  private static queuedReceiptIds: string[] = [];
  private static receiveQueue: Promise<void> = Promise.resolve();

  static recoverPendingReceipts(context: common.Context): number {
    ExternalImportService.ensureInbox(context);
    let names: string[] = [];
    try {
      names = fileIo.listFileSync(ExternalImportService.inboxRoot(context));
    } catch (_error) {
      return 0;
    }
    names.sort();
    let recovered = 0;
    for (let index = 0; index < names.length; index += 1) {
      const name = names[index];
      if (!name.endsWith(RECEIPT_SUFFIX)) {
        continue;
      }
      const receipt = ExternalImportService.readReceipt(context, `${ExternalImportService.inboxRoot(context)}/${name}`);
      if (receipt !== undefined && ExternalImportService.enqueue(receipt)) {
        recovered += 1;
      }
    }
    return recovered;
  }

  static async receiveWant(context: common.Context, want: Want): Promise<ExternalImportReceiveResult> {
    // 多个 onNewWant 可以重叠进入；串行接收使容量快照与后续落盘属于同一事务，
    // 不会让两批各自通过 8 GiB 预算后合计超限。失败不能毒化后续接收队列。
    const receive = ExternalImportService.receiveQueue.then((): Promise<ExternalImportReceiveResult> =>
      ExternalImportService.receiveWantSerial(context, want));
    ExternalImportService.receiveQueue = receive.then((): void => {}, (): void => {});
    return receive;
  }

  private static async receiveWantSerial(context: common.Context, want: Want): Promise<ExternalImportReceiveResult> {
    const streamUris = ExternalImportService.readStreamUris(want);
    const primaryUri = typeof want.uri === 'string' ? want.uri : '';
    const action = typeof want.action === 'string' ? want.action : '';
    const isShareAction = action === LUMEN_SHARE_ACTION_SINGLE || action === LUMEN_SHARE_ACTION_MULTIPLE;
    if (!isShareAction && primaryUri.trim() === '' && streamUris.length === 0) {
      return { handled: false, acceptedCount: 0, message: '' };
    }

    const uris = normalizeExternalShareUris(primaryUri, streamUris, LUMEN_EXTERNAL_IMPORT_MAX_FILES);
    const rejectedByType = ExternalImportService.countRejectedUris(primaryUri, streamUris);
    const receiptId = util.generateRandomUUID();
    const payloadDirectory = ExternalImportService.payloadDirectory(context, receiptId);
    ExternalImportService.ensureInbox(context);
    // 已存在的未处理分享也占用同一份收件箱预算，防止通过连续 Want
    // 绕过单批总量限制并持续写满本地存储。
    let inboxBytes = ExternalImportService.currentInboxPayloadBytes(context);
    if (!fileIo.accessSync(payloadDirectory)) {
      fileIo.mkdirSync(payloadDirectory);
    }

    const inboxUris: string[] = [];
    const displayNames: string[] = [];
    const rejectionSummary: ExternalImportRejectionSummary = {
      unsupportedOrExcess: rejectedByType,
      unreadable: 0,
      empty: 0,
      fileTooLarge: 0,
      inboxTooLarge: 0,
      storageReserve: 0
    };
    for (let index = 0; index < uris.length; index += 1) {
      const destination = `${payloadDirectory}/${safeExternalShareFileName(uris[index], index)}`;
      try {
        const outcome = await ExternalImportService.copyAuthorizedUri(
          uris[index], destination, inboxBytes, context.filesDir
        );
        if (!outcome.accepted) {
          ExternalImportService.recordCopyRejection(rejectionSummary, outcome.reason);
          continue;
        }
        inboxBytes += outcome.bytes;
        inboxUris.push(destination);
        displayNames.push(externalShareFileName(uris[index]));
      } catch (_error) {
        rejectionSummary.unreadable += 1;
      }
    }

    let rejectedCount = ExternalImportService.rejectedCount(rejectionSummary);
    let receipt: ExternalImportReceipt;
    if (inboxUris.length === 1) {
      try {
        const asset = await ImportService.importExternalUri(context, inboxUris[0]);
        asset.originalUri = uris.length === 1 ? uris[0] : asset.originalUri;
        receipt = ExternalImportService.createReceipt(
          receiptId,
          'single',
          asset,
          [],
          displayNames,
          rejectedCount,
          rejectedCount === 0
            ? `已接收 ${asset.fileName}`
            : externalImportReceiptMessage(1, rejectionSummary)
        );
        ExternalImportService.removePayloadDirectory(payloadDirectory);
      } catch (_error) {
        rejectionSummary.unreadable += 1;
        rejectedCount = ExternalImportService.rejectedCount(rejectionSummary);
        receipt = ExternalImportService.createReceipt(
          receiptId,
          'failed',
          undefined,
          [],
          displayNames,
          rejectedCount,
          '分享文件无法导入；请重新分享，或改用“文件 / RAW 导入”选择原文件'
        );
        ExternalImportService.removePayloadDirectory(payloadDirectory);
      }
    } else if (inboxUris.length > 1) {
      receipt = ExternalImportService.createReceipt(
        receiptId,
        'multiple',
        undefined,
        inboxUris,
        displayNames,
        rejectedCount,
        externalImportReceiptMessage(inboxUris.length, rejectionSummary)
      );
    } else {
      receipt = ExternalImportService.createReceipt(
        receiptId,
        'failed',
        undefined,
        [],
        [],
        Math.max(1, rejectedCount),
        externalImportReceiptMessage(0, rejectionSummary)
      );
      ExternalImportService.removePayloadDirectory(payloadDirectory);
    }

    ExternalImportService.writeReceipt(context, receipt);
    ExternalImportService.enqueue(receipt);
    return {
      handled: true,
      acceptedCount: receipt.mode === 'single' ? 1 : receipt.inboxUris.length,
      message: receipt.message
    };
  }

  static consumePendingReceipt(): ExternalImportReceipt | undefined {
    if (ExternalImportService.pendingReceipts.length === 0) {
      return undefined;
    }
    return ExternalImportService.copyReceipt(ExternalImportService.pendingReceipts.shift() as ExternalImportReceipt);
  }

  static acknowledgeReceipt(context: common.Context, receiptId: string): void {
    if (!isSafeExternalReceiptId(receiptId)) {
      return;
    }
    const queuedIndex = ExternalImportService.queuedReceiptIds.indexOf(receiptId);
    if (queuedIndex >= 0) {
      ExternalImportService.queuedReceiptIds.splice(queuedIndex, 1);
    }
    for (let index = ExternalImportService.pendingReceipts.length - 1; index >= 0; index -= 1) {
      if (ExternalImportService.pendingReceipts[index].receiptId === receiptId) {
        ExternalImportService.pendingReceipts.splice(index, 1);
      }
    }
    ExternalImportService.removeFile(`${ExternalImportService.inboxRoot(context)}/${receiptId}${RECEIPT_SUFFIX}`);
    ExternalImportService.removePayloadDirectory(ExternalImportService.payloadDirectory(context, receiptId));
  }

  private static readStreamUris(want: Want): string[] {
    if (want.parameters === undefined) {
      return [];
    }
    const value = want.parameters[wantConstant.Params.PARAMS_STREAM];
    if (typeof value === 'string') {
      return [value];
    }
    if (!Array.isArray(value)) {
      return [];
    }
    const values = value as Object[];
    const result: string[] = [];
    for (let index = 0; index < values.length; index += 1) {
      if (typeof values[index] === 'string') {
        result.push(values[index] as string);
      }
    }
    return result;
  }

  private static countRejectedUris(primaryUri: string, streamUris: string[]): number {
    const candidates: string[] = primaryUri.trim() === '' ? streamUris : [primaryUri].concat(streamUris);
    const supportedUnique: string[] = [];
    let rejected = 0;
    for (let index = 0; index < candidates.length; index += 1) {
      const uri = candidates[index].trim();
      if (uri === '') {
        continue;
      }
      if (!isSupportedExternalShareUri(uri)) {
        rejected += 1;
      } else if (supportedUnique.indexOf(uri) < 0) {
        supportedUnique.push(uri);
      }
    }
    return rejected + Math.max(0, supportedUnique.length - LUMEN_EXTERNAL_IMPORT_MAX_FILES);
  }

  private static createReceipt(receiptId: string, mode: ExternalImportReceiptMode,
    asset: ImportedAsset | undefined, inboxUris: string[], displayNames: string[], rejectedCount: number,
    message: string): ExternalImportReceipt {
    return {
      kind: RECEIPT_KIND,
      schemaVersion: RECEIPT_SCHEMA_VERSION,
      receiptId,
      receivedAt: new Date().toISOString(),
      mode,
      asset,
      inboxUris: inboxUris.slice(),
      displayNames: displayNames.slice(),
      rejectedCount: Math.max(0, rejectedCount),
      message
    };
  }

  private static async copyAuthorizedUri(
    sourceUri: string,
    destination: string,
    currentInboxBytes: number,
    storagePath: string
  ): Promise<ExternalImportCopyOutcome> {
    let opened: fileIo.File | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      const sourceStat = fileIo.statSync(opened.fd);
      const initialDecision = evaluateExternalImportByteBudget(sourceStat.size, currentInboxBytes);
      if (initialDecision !== 'accepted') {
        return { accepted: false, bytes: 0, reason: initialDecision };
      }
      const storageDecision = ExternalImportService.storageBudgetDecision(sourceStat.size, storagePath);
      if (storageDecision !== 'accepted') {
        return { accepted: false, bytes: 0, reason: storageDecision };
      }
      target = fileIo.openSync(destination, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE);
      await BoundedFileCopyService.copyExactBytes(opened.fd, target.fd, sourceStat.size);
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      const stat = await fileIo.stat(destination);
      const verifiedDecision = evaluateExternalImportByteBudget(stat.size, currentInboxBytes);
      if (verifiedDecision !== 'accepted') {
        ExternalImportService.removeFile(destination);
        return { accepted: false, bytes: 0, reason: verifiedDecision };
      }
      if (stat.size !== sourceStat.size) {
        throw new Error('分享文件复制前后大小不一致');
      }
      const postCopyStorageDecision = ExternalImportService.storageBudgetDecision(0, storagePath);
      if (postCopyStorageDecision !== 'accepted') {
        ExternalImportService.removeFile(destination);
        return { accepted: false, bytes: 0, reason: postCopyStorageDecision };
      }
      return { accepted: true, bytes: stat.size, reason: 'accepted' };
    } catch (error) {
      if (target !== undefined) {
        try { fileIo.closeSync(target); } catch (_closeError) {}
        target = undefined;
      }
      ExternalImportService.removeFile(destination);
      throw error as Error;
    } finally {
      if (target !== undefined) {
        try { fileIo.closeSync(target); } catch (_error) {}
      }
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_error) {
        }
      }
    }
  }

  private static recordCopyRejection(
    summary: ExternalImportRejectionSummary,
    reason: ExternalImportByteBudgetDecision
  ): void {
    if (reason === 'empty') {
      summary.empty += 1;
    } else if (reason === 'file-too-large') {
      summary.fileTooLarge += 1;
    } else if (reason === 'inbox-too-large') {
      summary.inboxTooLarge += 1;
    } else if (reason === 'storage-reserve') {
      summary.storageReserve += 1;
    } else {
      summary.unreadable += 1;
    }
  }

  private static rejectedCount(summary: ExternalImportRejectionSummary): number {
    return Math.max(0, summary.unsupportedOrExcess) + Math.max(0, summary.unreadable) +
      Math.max(0, summary.empty) + Math.max(0, summary.fileTooLarge) + Math.max(0, summary.inboxTooLarge) +
      Math.max(0, summary.storageReserve);
  }

  private static storageBudgetDecision(fileBytes: number, storagePath: string): ExternalImportByteBudgetDecision {
    try {
      const freeBytes = statfs.getFreeSizeSync(storagePath);
      const totalBytes = statfs.getTotalSizeSync(storagePath);
      return evaluateExternalImportStorageBudget(fileBytes, freeBytes, totalBytes);
    } catch (_error) {
      // 无法读取可用空间就不开始大文件复制，避免在未知状态下写满系统卷。
      return 'storage-reserve';
    }
  }

  private static writeReceipt(context: common.Context, receipt: ExternalImportReceipt): void {
    const path = `${ExternalImportService.inboxRoot(context)}/${receipt.receiptId}${RECEIPT_SUFFIX}`;
    const temporaryPath = `${path}.tmp`;
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const encoded = new util.TextEncoder('utf-8').encodeInto(JSON.stringify(receipt));
      const written = fileIo.writeSync(opened.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error('分享收件回执未完整写入');
      }
      fileIo.fsyncSync(opened.fd);
      fileIo.closeSync(opened);
      opened = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
    } catch (error) {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_closeError) {
        }
      }
      ExternalImportService.removeFile(temporaryPath);
      throw error as Error;
    }
  }

  private static readReceipt(context: common.Context, path: string): ExternalImportReceipt | undefined {
    try {
      const receiptStat = fileIo.statSync(path);
      if (!Number.isSafeInteger(receiptStat.size) || receiptStat.size <= 0 ||
        receiptStat.size > MAX_RECEIPT_BYTES || receiptStat.isDirectory()) return undefined;
      const receipt = JSON.parse(fileIo.readTextSync(path)) as ExternalImportReceipt;
      if (receipt === undefined || receipt === null || receipt.kind !== RECEIPT_KIND ||
        receipt.schemaVersion !== RECEIPT_SCHEMA_VERSION || !isSafeExternalReceiptId(receipt.receiptId) ||
        (receipt.mode !== 'single' && receipt.mode !== 'multiple' && receipt.mode !== 'failed') ||
        !Array.isArray(receipt.inboxUris) || !Array.isArray(receipt.displayNames) ||
        receipt.inboxUris.length > LUMEN_EXTERNAL_IMPORT_MAX_FILES ||
        receipt.displayNames.length > LUMEN_EXTERNAL_IMPORT_MAX_FILES ||
        typeof receipt.message !== 'string' || !Number.isSafeInteger(receipt.rejectedCount) ||
        receipt.rejectedCount < 0 ||
        path !== `${ExternalImportService.inboxRoot(context)}/${receipt.receiptId}${RECEIPT_SUFFIX}`) {
        return undefined;
      }
      if ((receipt.mode === 'multiple' && (receipt.inboxUris.length < 2 ||
        receipt.displayNames.length !== receipt.inboxUris.length)) ||
        (receipt.mode !== 'multiple' && receipt.inboxUris.length !== 0)) return undefined;
      for (let index = 0; index < receipt.displayNames.length; index += 1) {
        if (typeof receipt.displayNames[index] !== 'string') return undefined;
      }
      const expectedDirectory = ExternalImportService.payloadDirectory(context, receipt.receiptId);
      let receiptBytes = 0;
      for (let index = 0; index < receipt.inboxUris.length; index += 1) {
        if (!isDirectExternalImportFile(expectedDirectory, receipt.inboxUris[index]) ||
          receipt.inboxUris.indexOf(receipt.inboxUris[index]) !== index ||
          !fileIo.accessSync(receipt.inboxUris[index])) {
          return undefined;
        }
        const stat = fileIo.statSync(receipt.inboxUris[index]);
        if (stat.isDirectory()) return undefined;
        const decision = evaluateExternalImportByteBudget(stat.size, receiptBytes);
        if (decision !== 'accepted') {
          return undefined;
        }
        receiptBytes += stat.size;
      }
      if (receipt.mode === 'single' && (receipt.asset === undefined ||
        !isDirectExternalImportFile(`${context.filesDir}/lumen-assets`, receipt.asset.uri) ||
        !fileIo.accessSync(receipt.asset.uri) || fileIo.statSync(receipt.asset.uri).isDirectory())) {
        return undefined;
      }
      return receipt;
    } catch (_error) {
      return undefined;
    }
  }

  private static enqueue(receipt: ExternalImportReceipt): boolean {
    if (ExternalImportService.queuedReceiptIds.indexOf(receipt.receiptId) >= 0) {
      return false;
    }
    ExternalImportService.queuedReceiptIds.push(receipt.receiptId);
    ExternalImportService.pendingReceipts.push(ExternalImportService.copyReceipt(receipt));
    return true;
  }

  private static copyReceipt(receipt: ExternalImportReceipt): ExternalImportReceipt {
    return JSON.parse(JSON.stringify(receipt)) as ExternalImportReceipt;
  }

  private static ensureInbox(context: common.Context): void {
    const root = ExternalImportService.inboxRoot(context);
    if (!fileIo.accessSync(root)) {
      fileIo.mkdirSync(root);
    }
  }

  private static inboxRoot(context: common.Context): string {
    return `${context.filesDir}/${INBOX_DIRECTORY_NAME}`;
  }

  private static payloadDirectory(context: common.Context, receiptId: string): string {
    return `${ExternalImportService.inboxRoot(context)}/${receiptId}`;
  }

  private static currentInboxPayloadBytes(context: common.Context): number {
    const root = ExternalImportService.inboxRoot(context);
    let total = 0;
    try {
      const entries = fileIo.listFileSync(root);
      for (let index = 0; index < entries.length; index += 1) {
        const entryPath = `${root}/${entries[index]}`;
        const entryStat = fileIo.statSync(entryPath);
        if (!entryStat.isDirectory()) {
          // 单文件分享会立即进入素材库，但在回执被页面确认前仍属于本轮外部接收；
          // 把它计入预算，避免连续 sendData Want 绕过 8 GiB 限制。
          if (entries[index].endsWith(RECEIPT_SUFFIX)) {
            const receipt = ExternalImportService.readReceipt(context, entryPath);
            if (receipt !== undefined && receipt.mode === 'single' && receipt.asset !== undefined) {
              const assetStat = fileIo.statSync(receipt.asset.uri);
              if (Number.isSafeInteger(assetStat.size) && assetStat.size > 0) {
                if (total >= LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES ||
                  assetStat.size > LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES - total) {
                  return LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES;
                }
                total += assetStat.size;
              }
            }
          }
          continue;
        }
        const payloadEntries = fileIo.listFileSync(entryPath);
        for (let payloadIndex = 0; payloadIndex < payloadEntries.length; payloadIndex += 1) {
          const payloadPath = `${entryPath}/${payloadEntries[payloadIndex]}`;
          const payloadStat = fileIo.statSync(payloadPath);
          if (payloadStat.isDirectory() || !Number.isSafeInteger(payloadStat.size) || payloadStat.size <= 0) {
            continue;
          }
          if (total >= LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES ||
            payloadStat.size > LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES - total) {
            return LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES;
          }
          total += payloadStat.size;
        }
      }
    } catch (_error) {
      // 无法证明现有占用时按满额处理，避免错误路径继续写入并放大存储风险。
      return LUMEN_EXTERNAL_IMPORT_MAX_INBOX_BYTES;
    }
    return total;
  }

  private static removePayloadDirectory(path: string): void {
    if (!fileIo.accessSync(path)) {
      return;
    }
    try {
      const names = fileIo.listFileSync(path);
      for (let index = 0; index < names.length; index += 1) {
        ExternalImportService.removeFile(`${path}/${names[index]}`);
      }
      fileIo.rmdirSync(path);
    } catch (_error) {
    }
  }

  private static removeFile(path: string): void {
    if (!fileIo.accessSync(path)) {
      return;
    }
    try {
      fileIo.unlinkSync(path);
    } catch (_error) {
    }
  }
}
