import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  BatchExportError,
  BatchExportFailure,
  BatchExportItem,
  BatchExportItemStatus,
  BatchExportProgressHandler,
  BatchExportProgressUpdate,
  BatchExportQueue,
  BatchExportQueueProgress,
  BatchExportQueueStatus,
  LUMEN_BATCH_EXPORT_FILE_KIND,
  LUMEN_BATCH_EXPORT_MAX_ITEMS,
  LUMEN_BATCH_EXPORT_SCHEMA_VERSION
} from '../../models/BatchExportContracts';
import {
  CanvasExportFormat,
  CanvasExportProgress,
  CanvasExportResult,
  CanvasExportSettings
} from '../../models/CanvasExportContracts';
import { EditorSession } from '../../models/EditorSession';
import { EditorSessionService } from '../editor/EditorSessionService';
import { ProjectRepositoryService } from '../project/ProjectRepositoryService';
import { CanvasExportService } from './CanvasExportService';
import {
  DEFAULT_OUTPUT_COLOR_PROFILE,
  normalizeOutputColorProfile,
  supportsOutputColorProfile
} from './ColorProfileMath';
import {
  BatchExportStateCounts,
  resolveRecoveredBatchExportStatus,
  shouldCheckpointBatchProgress,
  summarizeBatchExportStates
} from './BatchExportStateMath';

export {
  BatchExportError,
  BatchExportFailure,
  BatchExportItem,
  BatchExportItemStatus,
  BatchExportProgressHandler,
  BatchExportProgressUpdate,
  BatchExportQueue,
  BatchExportQueueProgress,
  BatchExportQueueStatus
} from '../../models/BatchExportContracts';

const BATCH_DIRECTORY_NAME: string = 'lumen-batch-export';
const QUEUE_DIRECTORY_NAME: string = 'queues';
const QUARANTINE_DIRECTORY_NAME: string = 'quarantine';
const QUEUE_FILE_SUFFIX: string = '.batch-export.json';
const MAX_QUEUE_FILE_BYTES: number = 16 * 1024 * 1024;
const PNG_SIGNATURE: number[] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

interface BatchExportRecoveryResult {
  queue: BatchExportQueue;
  changed: boolean;
}

/**
 * 真实批量导出队列。
 *
 * - 创建队列时只接受项目库中已经保存、且与传入文档一致的 EditorSession。
 * - 每项仍由 CanvasExportService 执行完整合成，因此输入素材/蒙版覆盖保护不会被绕过。
 * - CanvasExportService 当前没有中断编码 API，暂停和取消会在正在处理的一项结束后生效；
 *   队列绝不会把一个仍在写入的文件提前标记为完成。
 * - succeeded 项在恢复和再次执行前都会验证非空及 JPEG/PNG/TIFF 文件头，验证通过才会跳过。
 */
export class BatchExportService {
  private static activeQueueIds: string[] = [];

  /** 同一批次共用一套导出设置。 */
  static createQueue(
    context: common.Context,
    sessions: EditorSession[],
    destinationUris: string[],
    settings: CanvasExportSettings,
    requestedNames?: string[]
  ): BatchExportQueue {
    const itemSettings: CanvasExportSettings[] = [];
    for (let index = 0; index < sessions.length; index += 1) {
      itemSettings.push(BatchExportService.copySettings(settings));
    }
    return BatchExportService.createQueueWithItemSettings(
      context,
      sessions,
      destinationUris,
      itemSettings,
      requestedNames
    );
  }

  /** 每个项目可指定独立的 JPEG/PNG/TIFF、尺寸和元数据设置。 */
  static createQueueWithItemSettings(
    context: common.Context,
    sessions: EditorSession[],
    destinationUris: string[],
    itemSettings: CanvasExportSettings[],
    requestedNames?: string[]
  ): BatchExportQueue {
    BatchExportService.assertRequestCounts(sessions.length, destinationUris, itemSettings, requestedNames);
    const savedSessions = BatchExportService.resolveSavedSessions(context, sessions);
    return BatchExportService.createQueueInternal(
      context,
      savedSessions,
      destinationUris,
      itemSettings,
      requestedNames
    );
  }

  /** 从项目 ID 创建队列；项目会在创建时解析为不可变的已保存快照。 */
  static createQueueForProjectIds(
    context: common.Context,
    projectIds: string[],
    destinationUris: string[],
    settings: CanvasExportSettings,
    requestedNames?: string[]
  ): BatchExportQueue {
    const itemSettings: CanvasExportSettings[] = [];
    for (let index = 0; index < projectIds.length; index += 1) {
      itemSettings.push(BatchExportService.copySettings(settings));
    }
    return BatchExportService.createQueueForProjectIdsWithItemSettings(
      context,
      projectIds,
      destinationUris,
      itemSettings,
      requestedNames
    );
  }

  static createQueueForProjectIdsWithItemSettings(
    context: common.Context,
    projectIds: string[],
    destinationUris: string[],
    itemSettings: CanvasExportSettings[],
    requestedNames?: string[]
  ): BatchExportQueue {
    BatchExportService.assertRequestCounts(projectIds.length, destinationUris, itemSettings, requestedNames);
    const sessions = BatchExportService.loadProjectSessions(context, projectIds);
    return BatchExportService.createQueueInternal(
      context,
      sessions,
      destinationUris,
      itemSettings,
      requestedNames
    );
  }

  static loadQueue(context: common.Context, queueId: string): BatchExportQueue | undefined {
    BatchExportService.ensureDirectories(context);
    BatchExportService.assertSafeId(queueId);
    const path = BatchExportService.queuePath(context, queueId);
    const queue = BatchExportService.readQueueFile(path, queueId);
    if (queue === undefined) {
      if (fileIo.accessSync(path)) {
        BatchExportService.quarantine(context, path, `${queueId}${QUEUE_FILE_SUFFIX}`);
      }
      return undefined;
    }
    // 同一进程内的运行队列由 executeQueue 持有；只有没有活跃执行器时，running 才代表上次异常中断。
    if (BatchExportService.isActive(queueId)) {
      return BatchExportService.copyQueue(queue);
    }
    const recovered = BatchExportService.recoverQueue(queue);
    if (recovered.changed) {
      BatchExportService.writeQueue(context, recovered.queue);
    }
    return BatchExportService.copyQueue(recovered.queue);
  }

  static listQueues(context: common.Context): BatchExportQueue[] {
    BatchExportService.ensureDirectories(context);
    const names = fileIo.listFileSync(BatchExportService.queueDirectory(context));
    const queues: BatchExportQueue[] = [];
    for (let index = 0; index < names.length; index += 1) {
      const name = names[index];
      if (!name.endsWith(QUEUE_FILE_SUFFIX)) {
        continue;
      }
      const queueId = name.substring(0, name.length - QUEUE_FILE_SUFFIX.length);
      const path = `${BatchExportService.queueDirectory(context)}/${name}`;
      const queue = BatchExportService.readQueueFile(path, queueId);
      if (queue === undefined) {
        BatchExportService.quarantine(context, path, name);
        continue;
      }
      if (BatchExportService.isActive(queueId)) {
        queues.push(BatchExportService.copyQueue(queue));
        continue;
      }
      const recovered = BatchExportService.recoverQueue(queue);
      if (recovered.changed) {
        BatchExportService.writeQueue(context, recovered.queue);
      }
      queues.push(BatchExportService.copyQueue(recovered.queue));
    }
    queues.sort((left: BatchExportQueue, right: BatchExportQueue): number =>
      Date.parse(right.createdAt) - Date.parse(left.createdAt));
    return queues;
  }

  /** 显式启动 queued 队列；失败项不会在没有 retryFailed/retryIncomplete 的情况下偷偷重做。 */
  static async executeQueue(
    context: common.Context,
    queueId: string,
    onProgress?: BatchExportProgressHandler
  ): Promise<BatchExportQueue> {
    if (BatchExportService.isActive(queueId)) {
      throw new BatchExportError('QUEUE_BUSY', '该批量导出队列正在运行');
    }
    let queue = BatchExportService.requireQueue(context, queueId);
    if (queue.status !== 'queued') {
      throw new BatchExportError('INVALID_STATE', '只有等待执行的批量导出队列可以启动');
    }

    BatchExportService.activeQueueIds.push(queueId);
    try {
      const startedAt = new Date().toISOString();
      queue.status = 'running';
      queue.pauseRequested = false;
      queue.cancelRequested = false;
      queue.recoveredAfterRestart = false;
      if (queue.startedAt === '') {
        queue.startedAt = startedAt;
      }
      queue.finishedAt = '';
      queue.updatedAt = startedAt;
      BatchExportService.updateQueueProgress(queue, -1, '', '批量导出已开始');
      BatchExportService.writeQueue(context, queue);
      BatchExportService.emitProgress(onProgress, queue, -1, undefined, '批量导出已开始');

      for (let itemIndex = 0; itemIndex < queue.items.length; itemIndex += 1) {
        BatchExportService.mergeControlRequests(context, queue);
        if (queue.cancelRequested) {
          BatchExportService.acknowledgeCancelled(context, queue, itemIndex);
          BatchExportService.emitProgress(onProgress, queue, itemIndex, undefined, '批量导出已取消');
          return BatchExportService.copyQueue(queue);
        }
        if (queue.pauseRequested) {
          BatchExportService.acknowledgePaused(context, queue, itemIndex);
          BatchExportService.emitProgress(onProgress, queue, itemIndex, undefined, '批量导出已暂停');
          return BatchExportService.copyQueue(queue);
        }

        const item = queue.items[itemIndex];
        if (item.status === 'succeeded') {
          if (BatchExportService.isValidCompletedOutput(item)) {
            BatchExportService.updateQueueProgress(queue, itemIndex, item.itemId, `已验证并跳过 ${item.requestedName}`);
            BatchExportService.writeQueue(context, queue);
            BatchExportService.emitProgress(onProgress, queue, itemIndex, undefined,
              `已验证并跳过 ${item.requestedName}`);
            continue;
          }
          BatchExportService.resetInvalidSucceededItem(item);
        }
        if (item.status !== 'pending') {
          continue;
        }

        await BatchExportService.executeItem(context, queue, itemIndex, onProgress);
        BatchExportService.mergeControlRequests(context, queue);
        if (queue.cancelRequested) {
          BatchExportService.acknowledgeCancelled(context, queue, itemIndex + 1);
          BatchExportService.emitProgress(onProgress, queue, itemIndex, undefined, '批量导出已取消');
          return BatchExportService.copyQueue(queue);
        }
        if (queue.pauseRequested) {
          BatchExportService.acknowledgePaused(context, queue, itemIndex + 1);
          BatchExportService.emitProgress(onProgress, queue, itemIndex, undefined, '批量导出已暂停');
          return BatchExportService.copyQueue(queue);
        }
      }

      BatchExportService.finishQueue(context, queue);
      BatchExportService.emitProgress(onProgress, queue, queue.items.length - 1, undefined, queue.progress.message);
      return BatchExportService.copyQueue(queue);
    } finally {
      BatchExportService.removeActive(queueId);
    }
  }

  static requestPause(context: common.Context, queueId: string): BatchExportQueue {
    const queue = BatchExportService.requireQueue(context, queueId);
    if (queue.status === 'paused' || queue.status === 'pause-requested') {
      return BatchExportService.copyQueue(queue);
    }
    if (queue.status === 'queued' && !BatchExportService.isActive(queueId)) {
      queue.status = 'paused';
      queue.pauseRequested = false;
      queue.progress.message = '批量导出已暂停，尚未开始新的文件';
    } else if (queue.status === 'running' && BatchExportService.isActive(queueId)) {
      queue.status = 'pause-requested';
      queue.pauseRequested = true;
      queue.progress.message = '将在当前文件完成后暂停';
    } else {
      throw new BatchExportError('INVALID_STATE', '当前批量导出状态不能暂停');
    }
    queue.updatedAt = new Date().toISOString();
    queue.progress.updatedAt = queue.updatedAt;
    BatchExportService.writeQueue(context, queue);
    return BatchExportService.copyQueue(queue);
  }

  static async resumeQueue(
    context: common.Context,
    queueId: string,
    onProgress?: BatchExportProgressHandler
  ): Promise<BatchExportQueue> {
    if (BatchExportService.isActive(queueId)) {
      throw new BatchExportError('QUEUE_BUSY', '该批量导出队列仍在运行');
    }
    const queue = BatchExportService.requireQueue(context, queueId);
    if (queue.status !== 'paused') {
      throw new BatchExportError('INVALID_STATE', '只有已暂停的批量导出队列可以继续');
    }
    queue.status = 'queued';
    queue.pauseRequested = false;
    queue.cancelRequested = false;
    queue.finishedAt = '';
    queue.updatedAt = new Date().toISOString();
    BatchExportService.updateQueueProgress(queue, queue.progress.currentItemIndex,
      queue.progress.currentItemId, '批量导出等待继续');
    BatchExportService.writeQueue(context, queue);
    return BatchExportService.executeQueue(context, queueId, onProgress);
  }

  static requestCancel(context: common.Context, queueId: string): BatchExportQueue {
    const queue = BatchExportService.requireQueue(context, queueId);
    if (queue.status === 'succeeded') {
      throw new BatchExportError('INVALID_STATE', '已完成的批量导出不能取消');
    }
    if (queue.status === 'cancelled' || queue.status === 'cancel-requested') {
      return BatchExportService.copyQueue(queue);
    }
    if (BatchExportService.isActive(queueId)) {
      queue.status = 'cancel-requested';
      queue.cancelRequested = true;
      queue.pauseRequested = false;
      queue.progress.message = '将在当前文件完成后取消其余导出';
      queue.updatedAt = new Date().toISOString();
      queue.progress.updatedAt = queue.updatedAt;
      BatchExportService.writeQueue(context, queue);
      return BatchExportService.copyQueue(queue);
    }

    queue.cancelRequested = true;
    BatchExportService.acknowledgeCancelled(context, queue, 0);
    return BatchExportService.copyQueue(queue);
  }

  /** 重置失败项；调用方随后显式 executeQueue，避免点击“重试”后无法控制地立刻占用设备。 */
  static retryFailed(context: common.Context, queueId: string, itemIds?: string[]): BatchExportQueue {
    return BatchExportService.resetRetryableItems(context, queueId, itemIds, false);
  }

  /** 重置失败或已经取消的未完成项，已验证的 succeeded 输出仍保持完成并会被跳过。 */
  static retryIncomplete(context: common.Context, queueId: string, itemIds?: string[]): BatchExportQueue {
    return BatchExportService.resetRetryableItems(context, queueId, itemIds, true);
  }

  static deleteQueue(context: common.Context, queueId: string): boolean {
    if (BatchExportService.isActive(queueId)) {
      throw new BatchExportError('QUEUE_BUSY', '运行中的批量导出队列不能删除');
    }
    BatchExportService.ensureDirectories(context);
    BatchExportService.assertSafeId(queueId);
    const path = BatchExportService.queuePath(context, queueId);
    if (!fileIo.accessSync(path)) {
      return false;
    }
    fileIo.unlinkSync(path);
    // 删除队列记录不会删除已经成功输出的用户文件。
    return !fileIo.accessSync(path);
  }

  static formatError(error: Error): string {
    const batchError = error as BatchExportError;
    if (batchError.code !== undefined) {
      return `批量导出失败：${batchError.message}`;
    }
    return error.message === '' ? '批量导出失败，请检查项目和保存位置' : `批量导出失败：${error.message}`;
  }

  private static createQueueInternal(
    context: common.Context,
    sessions: EditorSession[],
    destinationUris: string[],
    itemSettings: CanvasExportSettings[],
    requestedNames?: string[]
  ): BatchExportQueue {
    BatchExportService.ensureDirectories(context);
    const normalizedUris = BatchExportService.normalizeDestinationUris(destinationUris);
    const normalizedSettings: CanvasExportSettings[] = [];
    const names: string[] = [];
    for (let index = 0; index < sessions.length; index += 1) {
      const setting = BatchExportService.normalizeSettings(itemSettings[index]);
      normalizedSettings.push(setting);
      const requested = requestedNames === undefined ?
        BatchExportService.defaultName(sessions[index], setting.format) : requestedNames[index];
      names.push(BatchExportService.normalizeRequestedName(requested, setting.format));
    }
    BatchExportService.assertUniqueSources(sessions);
    BatchExportService.assertUniqueValues(normalizedUris, 'DUPLICATE_DESTINATION', '多个项目不能写入同一个目标 URI');
    BatchExportService.assertUniqueNames(names);

    const now = new Date().toISOString();
    const queueId = util.generateRandomUUID();
    const items: BatchExportItem[] = [];
    for (let index = 0; index < sessions.length; index += 1) {
      const snapshot = BatchExportService.copySession(sessions[index]);
      snapshot.dirty = false;
      items.push({
        itemId: util.generateRandomUUID(),
        sourceProjectId: snapshot.document.projectId,
        sourceProjectName: snapshot.document.projectName,
        requestedName: names[index],
        destinationUri: normalizedUris[index],
        settings: normalizedSettings[index],
        sessionSnapshot: snapshot,
        status: 'pending',
        attemptCount: 0,
        createdAt: now,
        startedAt: '',
        finishedAt: '',
        updatedAt: now
      });
    }
    const queue: BatchExportQueue = {
      kind: LUMEN_BATCH_EXPORT_FILE_KIND,
      schemaVersion: LUMEN_BATCH_EXPORT_SCHEMA_VERSION,
      queueId,
      status: 'queued',
      pauseRequested: false,
      cancelRequested: false,
      recoveredAfterRestart: false,
      items,
      progress: BatchExportService.createProgress(items.length, now),
      createdAt: now,
      startedAt: '',
      finishedAt: '',
      updatedAt: now
    };
    BatchExportService.writeQueue(context, queue);
    return BatchExportService.copyQueue(queue);
  }

  private static async executeItem(
    context: common.Context,
    queue: BatchExportQueue,
    itemIndex: number,
    onProgress?: BatchExportProgressHandler
  ): Promise<void> {
    const item = queue.items[itemIndex];
    const startedAt = new Date().toISOString();
    item.status = 'running';
    item.attemptCount += 1;
    item.startedAt = startedAt;
    item.finishedAt = '';
    item.updatedAt = startedAt;
    item.failure = undefined;
    item.result = undefined;
    item.progress = {
      stage: '准备',
      completed: 0,
      total: 1,
      message: `正在准备 ${item.requestedName}`
    };
    queue.updatedAt = startedAt;
    BatchExportService.updateQueueProgress(queue, itemIndex, item.itemId, item.progress.message);
    BatchExportService.writeQueue(context, queue);
    BatchExportService.emitProgress(onProgress, queue, itemIndex, item.progress, item.progress.message);

    let progressPersistenceFailureMessage: string = '';
    let lastProgressCheckpointAt: number = Date.now();
    try {
      const result = await CanvasExportService.renderCanvas(
        item.sessionSnapshot,
        item.destinationUri,
        item.settings,
        (progress: CanvasExportProgress): void => {
          if (progressPersistenceFailureMessage !== '') {
            return;
          }
          try {
            item.progress = BatchExportService.copyRenderProgress(progress);
            item.updatedAt = new Date().toISOString();
            queue.updatedAt = item.updatedAt;
            BatchExportService.updateQueueProgress(queue, itemIndex, item.itemId, progress.message);
            const now = Date.now();
            if (shouldCheckpointBatchProgress(
              lastProgressCheckpointAt,
              now,
              progress.completed,
              progress.total
            )) {
              BatchExportService.mergeControlRequests(context, queue);
              BatchExportService.writeQueue(context, queue);
              lastProgressCheckpointAt = now;
            }
            BatchExportService.emitProgress(onProgress, queue, itemIndex, progress, progress.message);
          } catch (error) {
            progressPersistenceFailureMessage = (error as Error).message;
          }
        }
      );
      if (progressPersistenceFailureMessage !== '') {
        throw new BatchExportError(
          'PERSISTENCE_FAILED',
          `导出文件已生成，但队列进度未能可靠落盘：${progressPersistenceFailureMessage}`
        );
      }
      if (!BatchExportService.matchesCompletedResult(item, result)) {
        throw new BatchExportError('OUTPUT_VALIDATION_FAILED', `${item.requestedName} 的输出文件校验失败`);
      }
      const finishedAt = new Date().toISOString();
      item.status = 'succeeded';
      item.result = BatchExportService.copyResult(result);
      item.failure = undefined;
      item.progress = {
        stage: '完成',
        completed: 1,
        total: 1,
        message: `已完成 ${item.requestedName}`
      };
      item.finishedAt = finishedAt;
      item.updatedAt = finishedAt;
      queue.updatedAt = finishedAt;
      BatchExportService.mergeControlRequests(context, queue);
      BatchExportService.updateQueueProgress(queue, itemIndex, item.itemId, item.progress.message);
      BatchExportService.writeQueue(context, queue);
      BatchExportService.emitProgress(onProgress, queue, itemIndex, item.progress, item.progress.message);
    } catch (error) {
      const finishedAt = new Date().toISOString();
      item.status = 'failed';
      item.result = undefined;
      item.failure = BatchExportService.failureFromError(error as Error, finishedAt);
      item.progress = undefined;
      item.finishedAt = finishedAt;
      item.updatedAt = finishedAt;
      queue.updatedAt = finishedAt;
      BatchExportService.cleanupEmptyDestination(item.destinationUri);
      BatchExportService.mergeControlRequests(context, queue);
      BatchExportService.updateQueueProgress(queue, itemIndex, item.itemId,
        `${item.requestedName} 失败：${item.failure.message}`);
      BatchExportService.writeQueue(context, queue);
      BatchExportService.emitProgress(onProgress, queue, itemIndex, undefined,
        `${item.requestedName} 失败：${item.failure.message}`);
    }
  }

  private static finishQueue(context: common.Context, queue: BatchExportQueue): void {
    const now = new Date().toISOString();
    const states: string[] = [];
    for (let index = 0; index < queue.items.length; index += 1) {
      states.push(queue.items[index].status);
    }
    const counts = summarizeBatchExportStates(states);
    if (counts.succeeded === queue.items.length) {
      queue.status = 'succeeded';
      queue.progress.message = `已成功导出 ${counts.succeeded} 个项目`;
    } else if (counts.failed > 0) {
      queue.status = 'failed';
      queue.progress.message = `${counts.succeeded} 项成功，${counts.failed} 项失败`;
    } else if (counts.cancelled > 0 && counts.incomplete === 0) {
      queue.status = 'cancelled';
      queue.progress.message = `批量导出已取消，已完成 ${counts.succeeded} 项`;
    } else {
      queue.status = 'failed';
      queue.progress.message = '批量导出未完整结束，请重试未完成项';
    }
    queue.pauseRequested = false;
    queue.cancelRequested = queue.status === 'cancelled';
    queue.finishedAt = now;
    queue.updatedAt = now;
    BatchExportService.updateQueueProgress(queue, queue.items.length - 1, '', queue.progress.message);
    BatchExportService.writeQueue(context, queue);
  }

  private static acknowledgePaused(context: common.Context, queue: BatchExportQueue, nextIndex: number): void {
    const now = new Date().toISOString();
    for (let index = 0; index < queue.items.length; index += 1) {
      if (queue.items[index].status === 'running') {
        queue.items[index].status = 'pending';
        queue.items[index].progress = undefined;
        queue.items[index].startedAt = '';
        queue.items[index].updatedAt = now;
      }
    }
    queue.status = 'paused';
    queue.pauseRequested = false;
    queue.cancelRequested = false;
    queue.updatedAt = now;
    BatchExportService.updateQueueProgress(queue, nextIndex, '', '批量导出已暂停，可继续未完成项');
    BatchExportService.writeQueue(context, queue);
  }

  private static acknowledgeCancelled(context: common.Context, queue: BatchExportQueue, nextIndex: number): void {
    const now = new Date().toISOString();
    for (let index = 0; index < queue.items.length; index += 1) {
      const item = queue.items[index];
      if (item.status === 'pending' || item.status === 'running') {
        item.status = 'cancelled';
        item.progress = undefined;
        item.result = undefined;
        item.failure = undefined;
        item.finishedAt = now;
        item.updatedAt = now;
        BatchExportService.cleanupEmptyDestination(item.destinationUri);
      }
    }
    queue.status = 'cancelled';
    queue.pauseRequested = false;
    queue.cancelRequested = true;
    queue.finishedAt = now;
    queue.updatedAt = now;
    BatchExportService.updateQueueProgress(queue, nextIndex, '', '批量导出已取消');
    BatchExportService.writeQueue(context, queue);
  }

  private static resetRetryableItems(
    context: common.Context,
    queueId: string,
    itemIds: string[] | undefined,
    includeCancelled: boolean
  ): BatchExportQueue {
    if (BatchExportService.isActive(queueId)) {
      throw new BatchExportError('QUEUE_BUSY', '运行中的批量导出不能重置');
    }
    const queue = BatchExportService.requireQueue(context, queueId);
    const now = new Date().toISOString();
    let resetCount = 0;
    for (let index = 0; index < queue.items.length; index += 1) {
      const item = queue.items[index];
      const selected = itemIds === undefined || itemIds.indexOf(item.itemId) >= 0;
      const retryableStatus = item.status === 'failed' || (includeCancelled && item.status === 'cancelled');
      if (!selected || !retryableStatus) {
        continue;
      }
      item.status = 'pending';
      item.progress = undefined;
      item.result = undefined;
      item.failure = undefined;
      item.startedAt = '';
      item.finishedAt = '';
      item.updatedAt = now;
      BatchExportService.cleanupEmptyDestination(item.destinationUri);
      resetCount += 1;
    }
    if (resetCount === 0) {
      throw new BatchExportError('INVALID_STATE', '没有符合条件的失败或取消项目可重试');
    }
    queue.status = 'queued';
    queue.pauseRequested = false;
    queue.cancelRequested = false;
    queue.finishedAt = '';
    queue.updatedAt = now;
    BatchExportService.updateQueueProgress(queue, -1, '', `已有 ${resetCount} 项等待重试`);
    BatchExportService.writeQueue(context, queue);
    return BatchExportService.copyQueue(queue);
  }

  private static resolveSavedSessions(context: common.Context, sessions: EditorSession[]): EditorSession[] {
    const saved: EditorSession[] = [];
    for (let index = 0; index < sessions.length; index += 1) {
      const supplied = sessions[index];
      if (supplied === undefined || supplied === null || supplied.document === undefined ||
        supplied.document === null || supplied.dirty) {
        throw new BatchExportError('UNSAVED_SESSION', `第 ${index + 1} 个项目还有未保存修改`);
      }
      let persisted: EditorSession | undefined = undefined;
      try {
        persisted = ProjectRepositoryService.loadProject(context, supplied.document.projectId);
      } catch (error) {
        throw new BatchExportError('UNSAVED_SESSION', `第 ${index + 1} 个项目无法从项目库校验：${(error as Error).message}`);
      }
      if (persisted === undefined) {
        throw new BatchExportError('UNSAVED_SESSION', `${supplied.document.projectName} 尚未保存到项目库`);
      }
      if (JSON.stringify(persisted.document) !== JSON.stringify(supplied.document)) {
        throw new BatchExportError('UNSAVED_SESSION', `${supplied.document.projectName} 与已保存版本不一致`);
      }
      persisted.dirty = false;
      saved.push(persisted);
    }
    return saved;
  }

  private static loadProjectSessions(context: common.Context, projectIds: string[]): EditorSession[] {
    BatchExportService.assertUniqueValues(projectIds, 'DUPLICATE_SOURCE', '项目 ID 重复，不能创建批量导出');
    const sessions: EditorSession[] = [];
    for (let index = 0; index < projectIds.length; index += 1) {
      let session: EditorSession | undefined = undefined;
      try {
        session = ProjectRepositoryService.loadProject(context, projectIds[index]);
      } catch (error) {
        throw new BatchExportError('PROJECT_NOT_FOUND', `项目 ${projectIds[index]} 无法读取：${(error as Error).message}`);
      }
      if (session === undefined) {
        throw new BatchExportError('PROJECT_NOT_FOUND', `项目 ${projectIds[index]} 不存在或已经损坏`);
      }
      session.dirty = false;
      sessions.push(session);
    }
    return sessions;
  }

  private static assertRequestCounts(
    sourceCount: number,
    destinationUris: string[],
    itemSettings: CanvasExportSettings[],
    requestedNames?: string[]
  ): void {
    if (!Number.isInteger(sourceCount) || sourceCount < 1) {
      throw new BatchExportError('INVALID_INPUT', '批量导出至少需要一个已保存项目');
    }
    if (sourceCount > LUMEN_BATCH_EXPORT_MAX_ITEMS) {
      throw new BatchExportError('TOO_MANY_ITEMS', `一次最多批量导出 ${LUMEN_BATCH_EXPORT_MAX_ITEMS} 个项目`);
    }
    if (!Array.isArray(destinationUris) || destinationUris.length !== sourceCount) {
      throw new BatchExportError('COUNT_MISMATCH',
        `项目数量 ${sourceCount} 与保存 URI 数量 ${destinationUris.length} 不一致`);
    }
    if (!Array.isArray(itemSettings) || itemSettings.length !== sourceCount) {
      throw new BatchExportError('COUNT_MISMATCH',
        `项目数量 ${sourceCount} 与导出设置数量 ${itemSettings.length} 不一致`);
    }
    if (requestedNames !== undefined && (!Array.isArray(requestedNames) || requestedNames.length !== sourceCount)) {
      const nameCount = requestedNames === undefined ? 0 : requestedNames.length;
      throw new BatchExportError('COUNT_MISMATCH',
        `项目数量 ${sourceCount} 与输出名称数量 ${nameCount} 不一致`);
    }
  }

  private static normalizeDestinationUris(destinationUris: string[]): string[] {
    const normalized: string[] = [];
    for (let index = 0; index < destinationUris.length; index += 1) {
      const uri = destinationUris[index];
      if (typeof uri !== 'string' || uri.trim() === '') {
        throw new BatchExportError('INVALID_INPUT', `第 ${index + 1} 个保存 URI 为空`);
      }
      normalized.push(uri.trim());
    }
    return normalized;
  }

  private static normalizeSettings(settings: CanvasExportSettings): CanvasExportSettings {
    if (!BatchExportService.isValidSettings(settings)) {
      throw new BatchExportError('INVALID_INPUT', '批量导出包含无效的格式、质量或尺寸设置');
    }
    return BatchExportService.copySettings(settings);
  }

  private static isValidSettings(settings: CanvasExportSettings): boolean {
    if (settings === undefined || settings === null ||
      (settings.format !== 'JPEG' && settings.format !== 'PNG' && settings.format !== 'TIFF') ||
      !Number.isFinite(settings.quality) || settings.quality < 1 || settings.quality > 100) {
      return false;
    }
    if (settings.width !== undefined && (!Number.isInteger(settings.width) || settings.width <= 0)) {
      return false;
    }
    if (settings.height !== undefined && (!Number.isInteger(settings.height) || settings.height <= 0)) {
      return false;
    }
    if (settings.transparentBackground !== undefined && typeof settings.transparentBackground !== 'boolean') {
      return false;
    }
    if (settings.backgroundColor !== undefined && typeof settings.backgroundColor !== 'string') {
      return false;
    }
    const profile = normalizeOutputColorProfile(settings.colorProfile === undefined
      ? DEFAULT_OUTPUT_COLOR_PROFILE : settings.colorProfile);
    if (profile === undefined || !supportsOutputColorProfile(settings.format, profile)) {
      return false;
    }
    if (settings.outputSharpening !== undefined &&
      (!Number.isFinite(settings.outputSharpening) || settings.outputSharpening < 0 ||
        settings.outputSharpening > 100)) {
      return false;
    }
    return settings.metadataPolicy === undefined || settings.metadataPolicy === '保留基础信息' ||
      settings.metadataPolicy === '移除全部信息';
  }

  private static defaultName(session: EditorSession, format: CanvasExportFormat): string {
    let base = session.document.projectName.trim().replace(/[\\/:*?"<>|]/g, '-');
    if (base === '') {
      base = session.document.projectId;
    }
    return `${base}.${BatchExportService.extension(format)}`;
  }

  private static normalizeRequestedName(name: string, format: CanvasExportFormat): string {
    if (typeof name !== 'string') {
      throw new BatchExportError('INVALID_NAME', '输出名称必须是文本');
    }
    const normalized = name.trim();
    if (normalized.length < 1 || normalized.length > 255 || /[\\/:*?"<>|\u0000-\u001F]/.test(normalized)) {
      throw new BatchExportError('INVALID_NAME', '输出名称应为 1–255 个字符，且不能包含文件名保留符号');
    }
    const lower = normalized.toLowerCase();
    let matches = false;
    if (format === 'JPEG') {
      matches = lower.endsWith('.jpg') || lower.endsWith('.jpeg');
    } else if (format === 'PNG') {
      matches = lower.endsWith('.png');
    } else {
      matches = lower.endsWith('.tif') || lower.endsWith('.tiff');
    }
    if (!matches) {
      throw new BatchExportError('OUTPUT_EXTENSION_MISMATCH',
        `${normalized} 的扩展名与 ${format} 设置不一致`);
    }
    return normalized;
  }

  private static extension(format: CanvasExportFormat): string {
    if (format === 'PNG') {
      return 'png';
    }
    return format === 'TIFF' ? 'tif' : 'jpg';
  }

  private static assertUniqueSources(sessions: EditorSession[]): void {
    const ids: string[] = [];
    for (let index = 0; index < sessions.length; index += 1) {
      ids.push(sessions[index].document.projectId);
    }
    BatchExportService.assertUniqueValues(ids, 'DUPLICATE_SOURCE', '同一个项目不能在一个批次中重复导出');
  }

  private static assertUniqueNames(names: string[]): void {
    const lowerNames: string[] = [];
    for (let index = 0; index < names.length; index += 1) {
      lowerNames.push(names[index].toLowerCase());
    }
    BatchExportService.assertUniqueValues(lowerNames, 'DUPLICATE_NAME', '输出名称重复，请为每项指定唯一名称');
  }

  private static assertUniqueValues(values: string[], code: 'DUPLICATE_SOURCE' | 'DUPLICATE_DESTINATION' |
    'DUPLICATE_NAME', message: string): void {
    for (let index = 0; index < values.length; index += 1) {
      for (let comparedIndex = index + 1; comparedIndex < values.length; comparedIndex += 1) {
        if (values[index] === values[comparedIndex]) {
          throw new BatchExportError(code, message);
        }
      }
    }
  }

  private static recoverQueue(queue: BatchExportQueue): BatchExportRecoveryResult {
    let changed = false;
    const now = new Date().toISOString();
    for (let index = 0; index < queue.items.length; index += 1) {
      const item = queue.items[index];
      if (item.status === 'succeeded' && !BatchExportService.isValidCompletedOutput(item)) {
        BatchExportService.resetInvalidSucceededItem(item);
        changed = true;
      }
      if (item.status === 'running') {
        item.status = 'pending';
        item.progress = undefined;
        item.result = undefined;
        item.failure = undefined;
        item.startedAt = '';
        item.finishedAt = '';
        item.updatedAt = now;
        changed = true;
      }
    }

    const recoveredStatus = resolveRecoveredBatchExportStatus(
      queue.status,
      queue.pauseRequested,
      queue.cancelRequested
    );
    if (recoveredStatus === 'cancelled' && queue.status !== 'cancelled') {
      for (let index = 0; index < queue.items.length; index += 1) {
        const item = queue.items[index];
        if (item.status === 'pending' || item.status === 'running') {
          item.status = 'cancelled';
          item.progress = undefined;
          item.finishedAt = now;
          item.updatedAt = now;
          BatchExportService.cleanupEmptyDestination(item.destinationUri);
        }
      }
      queue.status = 'cancelled';
      queue.cancelRequested = true;
      queue.pauseRequested = false;
      queue.finishedAt = now;
      changed = true;
    } else if (recoveredStatus === 'paused' && queue.status !== 'paused') {
      queue.status = 'paused';
      queue.pauseRequested = false;
      queue.cancelRequested = false;
      changed = true;
    } else if (recoveredStatus === 'queued' && queue.status === 'running') {
      queue.status = 'queued';
      queue.pauseRequested = false;
      queue.cancelRequested = false;
      queue.finishedAt = '';
      changed = true;
    }

    if (BatchExportService.hasPending(queue) &&
      (queue.status === 'succeeded' || (queue.status === 'failed' && !BatchExportService.hasFailedOrCancelled(queue)))) {
      queue.status = 'queued';
      queue.finishedAt = '';
      changed = true;
    }
    if (changed) {
      queue.recoveredAfterRestart = true;
      queue.updatedAt = now;
      BatchExportService.updateQueueProgress(queue, queue.progress.currentItemIndex, '',
        queue.status === 'paused' ? '已恢复暂停队列' :
          queue.status === 'cancelled' ? '已恢复并完成取消' : '已恢复未完成的批量导出');
    }
    const result: BatchExportRecoveryResult = { queue, changed };
    return result;
  }

  private static hasPending(queue: BatchExportQueue): boolean {
    for (let index = 0; index < queue.items.length; index += 1) {
      if (queue.items[index].status === 'pending' || queue.items[index].status === 'running') {
        return true;
      }
    }
    return false;
  }

  private static hasFailedOrCancelled(queue: BatchExportQueue): boolean {
    for (let index = 0; index < queue.items.length; index += 1) {
      if (queue.items[index].status === 'failed' || queue.items[index].status === 'cancelled') {
        return true;
      }
    }
    return false;
  }

  private static resetInvalidSucceededItem(item: BatchExportItem): void {
    const now = new Date().toISOString();
    item.status = 'pending';
    item.result = undefined;
    item.progress = undefined;
    item.failure = {
      code: 'OUTPUT_VALIDATION_FAILED',
      message: '先前的完成输出已丢失、为空或文件头无效，将重新导出',
      recoverable: true,
      occurredAt: now
    };
    item.startedAt = '';
    item.finishedAt = '';
    item.updatedAt = now;
  }

  private static isValidCompletedOutput(item: BatchExportItem): boolean {
    if (item.status !== 'succeeded' || item.result === undefined || item.result.path !== item.destinationUri ||
      item.result.format !== item.settings.format || item.result.bytesWritten <= 0 ||
      item.result.colorProfile !== (item.settings.colorProfile ?? DEFAULT_OUTPUT_COLOR_PROFILE) ||
      item.result.outputSharpening !== Math.round(item.settings.outputSharpening ?? 0)) {
      return false;
    }
    return BatchExportService.matchesFileHeader(item.destinationUri, item.settings.format);
  }

  private static matchesCompletedResult(item: BatchExportItem, result: CanvasExportResult): boolean {
    return result.path === item.destinationUri && result.format === item.settings.format && result.bytesWritten > 0 &&
      result.colorProfile === (item.settings.colorProfile ?? DEFAULT_OUTPUT_COLOR_PROFILE) &&
      result.outputSharpening === Math.round(item.settings.outputSharpening ?? 0) &&
      BatchExportService.matchesFileHeader(item.destinationUri, item.settings.format);
  }

  private static matchesFileHeader(uri: string, format: CanvasExportFormat): boolean {
    let opened: fileIo.File | undefined = undefined;
    try {
      const stat = fileIo.statSync(uri);
      if (stat.size <= 0) {
        return false;
      }
      opened = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const header = new ArrayBuffer(8);
      const bytesRead = fileIo.readSync(opened.fd, header);
      const bytes = new Uint8Array(header);
      if (format === 'JPEG') {
        return bytesRead >= 2 && bytes[0] === 0xFF && bytes[1] === 0xD8;
      }
      if (format === 'PNG') {
        if (bytesRead < PNG_SIGNATURE.length) {
          return false;
        }
        for (let index = 0; index < PNG_SIGNATURE.length; index += 1) {
          if (bytes[index] !== PNG_SIGNATURE[index]) {
            return false;
          }
        }
        return true;
      }
      return bytesRead >= 4 &&
        ((bytes[0] === 0x49 && bytes[1] === 0x49 && bytes[2] === 42 && bytes[3] === 0) ||
          (bytes[0] === 0x4D && bytes[1] === 0x4D && bytes[2] === 0 && bytes[3] === 42));
    } catch (_error) {
      return false;
    } finally {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_error) {
        }
      }
    }
  }

  private static cleanupEmptyDestination(uri: string): void {
    try {
      if (fileIo.statSync(uri).size === 0) {
        fileIo.unlinkSync(uri);
      }
    } catch (_error) {
      // 部分文档提供方只授予写入权限而不允许删除；取消状态仍如实保存，不能宣称清理成功。
    }
  }

  private static mergeControlRequests(context: common.Context, queue: BatchExportQueue): void {
    const diskQueue = BatchExportService.readQueueFile(BatchExportService.queuePath(context, queue.queueId), queue.queueId);
    if (diskQueue === undefined) {
      throw new BatchExportError('PERSISTENCE_FAILED', '运行中的批量导出队列文件已经丢失或损坏');
    }
    if (diskQueue.cancelRequested || diskQueue.status === 'cancel-requested') {
      queue.cancelRequested = true;
      queue.pauseRequested = false;
      queue.status = 'cancel-requested';
    } else if (diskQueue.pauseRequested || diskQueue.status === 'pause-requested') {
      queue.pauseRequested = true;
      queue.status = 'pause-requested';
    }
  }

  private static updateQueueProgress(
    queue: BatchExportQueue,
    currentItemIndex: number,
    currentItemId: string,
    message: string
  ): void {
    const states: string[] = [];
    for (let index = 0; index < queue.items.length; index += 1) {
      states.push(queue.items[index].status);
    }
    const counts: BatchExportStateCounts = summarizeBatchExportStates(states);
    queue.progress = {
      totalItems: queue.items.length,
      completedItems: counts.completed,
      succeededItems: counts.succeeded,
      failedItems: counts.failed,
      cancelledItems: counts.cancelled,
      currentItemIndex,
      currentItemId,
      fraction: queue.items.length === 0 ? 0 : counts.completed / queue.items.length,
      message,
      updatedAt: new Date().toISOString()
    };
  }

  private static createProgress(totalItems: number, now: string): BatchExportQueueProgress {
    return {
      totalItems,
      completedItems: 0,
      succeededItems: 0,
      failedItems: 0,
      cancelledItems: 0,
      currentItemIndex: -1,
      currentItemId: '',
      fraction: 0,
      message: '等待开始批量导出',
      updatedAt: now
    };
  }

  private static emitProgress(
    handler: BatchExportProgressHandler | undefined,
    queue: BatchExportQueue,
    itemIndex: number,
    renderProgress: CanvasExportProgress | undefined,
    message: string
  ): void {
    if (handler === undefined) {
      return;
    }
    const item = itemIndex >= 0 && itemIndex < queue.items.length ? queue.items[itemIndex] : undefined;
    const update: BatchExportProgressUpdate = {
      queueId: queue.queueId,
      queueStatus: queue.status,
      itemIndex,
      itemId: item === undefined ? '' : item.itemId,
      itemName: item === undefined ? '' : item.requestedName,
      itemStatus: item === undefined ? 'pending' : item.status,
      totalItems: queue.progress.totalItems,
      completedItems: queue.progress.completedItems,
      succeededItems: queue.progress.succeededItems,
      failedItems: queue.progress.failedItems,
      cancelledItems: queue.progress.cancelledItems,
      fraction: queue.progress.fraction,
      message
    };
    if (renderProgress !== undefined) {
      update.renderProgress = BatchExportService.copyRenderProgress(renderProgress);
    }
    try {
      handler(update);
    } catch (_error) {
    }
  }

  private static failureFromError(error: Error, occurredAt: string): BatchExportFailure {
    const batchError = error as BatchExportError;
    const code = batchError.code === undefined ? (error.name === '' ? 'EXPORT_FAILED' : error.name) : batchError.code;
    return {
      code,
      message: error.message === '' ? '导出引擎未返回可用错误信息' : error.message,
      recoverable: true,
      occurredAt
    };
  }

  private static requireQueue(context: common.Context, queueId: string): BatchExportQueue {
    const queue = BatchExportService.loadQueue(context, queueId);
    if (queue === undefined) {
      throw new BatchExportError('QUEUE_NOT_FOUND', '批量导出队列不存在或文件已损坏');
    }
    return queue;
  }

  private static writeQueue(context: common.Context, queue: BatchExportQueue): void {
    BatchExportService.ensureDirectories(context);
    queue.updatedAt = new Date().toISOString();
    if (!BatchExportService.isValidQueue(queue)) {
      throw new BatchExportError('PERSISTENCE_FAILED', '批量导出队列状态结构无效，未覆盖已有记录');
    }
    const path = BatchExportService.queuePath(context, queue.queueId);
    const temporaryPath = `${path}.tmp-${util.generateRandomUUID()}`;
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const content = JSON.stringify(queue, null, 2);
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      if (encoded.byteLength > MAX_QUEUE_FILE_BYTES) {
        throw new Error(`队列状态超过 ${MAX_QUEUE_FILE_BYTES / 1024 / 1024} MiB 安全上限`);
      }
      const written = fileIo.writeSync(file.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error(`队列状态未完整写入：${written}/${encoded.byteLength} 字节`);
      }
      fileIo.fsyncSync(file.fd);
      fileIo.closeSync(file);
      file = undefined;
      fileIo.moveFileSync(temporaryPath, path, 0);
      if (BatchExportService.readQueueFile(path, queue.queueId) === undefined) {
        throw new Error('队列状态写回后校验失败');
      }
    } catch (error) {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_closeError) {
        }
      }
      if (fileIo.accessSync(temporaryPath)) {
        try {
          fileIo.unlinkSync(temporaryPath);
        } catch (_cleanupError) {
        }
      }
      throw new BatchExportError('PERSISTENCE_FAILED', `批量导出队列写入失败：${(error as Error).message}`);
    }
  }

  private static readQueueFile(path: string, expectedId?: string): BatchExportQueue | undefined {
    if (!fileIo.accessSync(path)) {
      return undefined;
    }
    try {
      const stat = fileIo.statSync(path);
      if (stat.size <= 0 || stat.size > MAX_QUEUE_FILE_BYTES) {
        return undefined;
      }
      const queue = JSON.parse(fileIo.readTextSync(path)) as BatchExportQueue;
      if (!BatchExportService.isValidQueue(queue) || (expectedId !== undefined && queue.queueId !== expectedId)) {
        return undefined;
      }
      return BatchExportService.copyQueue(queue);
    } catch (_error) {
      return undefined;
    }
  }

  private static isValidQueue(queue: BatchExportQueue): boolean {
    if (queue === undefined || queue === null || queue.kind !== LUMEN_BATCH_EXPORT_FILE_KIND ||
      queue.schemaVersion !== LUMEN_BATCH_EXPORT_SCHEMA_VERSION || !BatchExportService.isSafeId(queue.queueId) ||
      !BatchExportService.isQueueStatus(queue.status) || typeof queue.pauseRequested !== 'boolean' ||
      typeof queue.cancelRequested !== 'boolean' || typeof queue.recoveredAfterRestart !== 'boolean' ||
      !Array.isArray(queue.items) || queue.items.length < 1 || queue.items.length > LUMEN_BATCH_EXPORT_MAX_ITEMS ||
      queue.progress === undefined || queue.progress === null || !BatchExportService.isTimestamp(queue.createdAt) ||
      !BatchExportService.isTimestamp(queue.updatedAt) ||
      (queue.startedAt !== '' && !BatchExportService.isTimestamp(queue.startedAt)) ||
      (queue.finishedAt !== '' && !BatchExportService.isTimestamp(queue.finishedAt))) {
      return false;
    }
    if (!BatchExportService.isValidProgress(queue.progress, queue.items.length)) {
      return false;
    }
    const ids: string[] = [];
    const uris: string[] = [];
    const names: string[] = [];
    for (let index = 0; index < queue.items.length; index += 1) {
      const item = queue.items[index];
      if (!BatchExportService.isValidItem(item)) {
        return false;
      }
      if (ids.indexOf(item.itemId) >= 0 || uris.indexOf(item.destinationUri) >= 0 ||
        names.indexOf(item.requestedName.toLowerCase()) >= 0) {
        return false;
      }
      ids.push(item.itemId);
      uris.push(item.destinationUri);
      names.push(item.requestedName.toLowerCase());
    }
    return true;
  }

  private static isValidItem(item: BatchExportItem): boolean {
    if (item === undefined || item === null || !BatchExportService.isSafeId(item.itemId) ||
      typeof item.sourceProjectId !== 'string' || item.sourceProjectId === '' ||
      typeof item.sourceProjectName !== 'string' || typeof item.requestedName !== 'string' ||
      item.requestedName.trim() === '' || typeof item.destinationUri !== 'string' || item.destinationUri.trim() === '' ||
      !BatchExportService.isValidSettings(item.settings) || item.sessionSnapshot === undefined ||
      item.sessionSnapshot === null || item.sessionSnapshot.document === undefined ||
      item.sessionSnapshot.document === null || item.sessionSnapshot.document.projectId !== item.sourceProjectId ||
      item.sessionSnapshot.dirty !== false || !BatchExportService.isItemStatus(item.status) ||
      !Number.isInteger(item.attemptCount) || item.attemptCount < 0 ||
      !BatchExportService.isTimestamp(item.createdAt) || !BatchExportService.isTimestamp(item.updatedAt) ||
      (item.startedAt !== '' && !BatchExportService.isTimestamp(item.startedAt)) ||
      (item.finishedAt !== '' && !BatchExportService.isTimestamp(item.finishedAt))) {
      return false;
    }
    if (item.status === 'succeeded') {
      return item.result !== undefined && item.result.path === item.destinationUri &&
        item.result.format === item.settings.format && item.result.bytesWritten > 0;
    }
    return true;
  }

  private static isValidProgress(progress: BatchExportQueueProgress, totalItems: number): boolean {
    return progress.totalItems === totalItems && Number.isInteger(progress.completedItems) &&
      Number.isInteger(progress.succeededItems) && Number.isInteger(progress.failedItems) &&
      Number.isInteger(progress.cancelledItems) && Number.isInteger(progress.currentItemIndex) &&
      typeof progress.currentItemId === 'string' && Number.isFinite(progress.fraction) &&
      progress.fraction >= 0 && progress.fraction <= 1 && typeof progress.message === 'string' &&
      BatchExportService.isTimestamp(progress.updatedAt);
  }

  private static isQueueStatus(status: BatchExportQueueStatus): boolean {
    return status === 'queued' || status === 'running' || status === 'pause-requested' || status === 'paused' ||
      status === 'cancel-requested' || status === 'cancelled' || status === 'failed' || status === 'succeeded';
  }

  private static isItemStatus(status: BatchExportItemStatus): boolean {
    return status === 'pending' || status === 'running' || status === 'succeeded' || status === 'failed' ||
      status === 'cancelled';
  }

  private static copySession(session: EditorSession): EditorSession {
    return EditorSessionService.cloneSession(session);
  }

  private static copyQueue(queue: BatchExportQueue): BatchExportQueue {
    return JSON.parse(JSON.stringify(queue)) as BatchExportQueue;
  }

  private static copySettings(settings: CanvasExportSettings): CanvasExportSettings {
    return JSON.parse(JSON.stringify(settings)) as CanvasExportSettings;
  }

  private static copyResult(result: CanvasExportResult): CanvasExportResult {
    return JSON.parse(JSON.stringify(result)) as CanvasExportResult;
  }

  private static copyRenderProgress(progress: CanvasExportProgress): CanvasExportProgress {
    return {
      stage: progress.stage,
      completed: progress.completed,
      total: progress.total,
      message: progress.message
    };
  }

  private static isActive(queueId: string): boolean {
    return BatchExportService.activeQueueIds.indexOf(queueId) >= 0;
  }

  private static removeActive(queueId: string): void {
    const index = BatchExportService.activeQueueIds.indexOf(queueId);
    if (index >= 0) {
      BatchExportService.activeQueueIds.splice(index, 1);
    }
  }

  private static ensureDirectories(context: common.Context): void {
    const directories: string[] = [
      BatchExportService.batchDirectory(context),
      BatchExportService.queueDirectory(context),
      BatchExportService.quarantineDirectory(context)
    ];
    for (let index = 0; index < directories.length; index += 1) {
      if (!fileIo.accessSync(directories[index])) {
        fileIo.mkdirSync(directories[index]);
      }
    }
  }

  private static batchDirectory(context: common.Context): string {
    return `${context.filesDir}/${BATCH_DIRECTORY_NAME}`;
  }

  private static queueDirectory(context: common.Context): string {
    return `${BatchExportService.batchDirectory(context)}/${QUEUE_DIRECTORY_NAME}`;
  }

  private static quarantineDirectory(context: common.Context): string {
    return `${BatchExportService.batchDirectory(context)}/${QUARANTINE_DIRECTORY_NAME}`;
  }

  private static queuePath(context: common.Context, queueId: string): string {
    return `${BatchExportService.queueDirectory(context)}/${queueId}${QUEUE_FILE_SUFFIX}`;
  }

  private static quarantine(context: common.Context, sourcePath: string, sourceName: string): void {
    if (!fileIo.accessSync(sourcePath)) {
      return;
    }
    const safeName = sourceName.replace(/[\\/:*?"<>|]/g, '-');
    try {
      fileIo.moveFileSync(sourcePath,
        `${BatchExportService.quarantineDirectory(context)}/${Date.now()}-${safeName}`, 0);
    } catch (_error) {
    }
  }

  private static assertSafeId(queueId: string): void {
    if (!BatchExportService.isSafeId(queueId)) {
      throw new BatchExportError('INVALID_INPUT', '批量导出队列 ID 无效');
    }
  }

  private static isSafeId(value: string): boolean {
    if (typeof value !== 'string' || value.length < 1 || value.length > 128 || value === '.' || value === '..') {
      return false;
    }
    for (let index = 0; index < value.length; index += 1) {
      const code = value.charCodeAt(index);
      const digit = code >= 48 && code <= 57;
      const uppercase = code >= 65 && code <= 90;
      const lowercase = code >= 97 && code <= 122;
      const punctuation = code === 45 || code === 46 || code === 95;
      if (!digit && !uppercase && !lowercase && !punctuation) {
        return false;
      }
    }
    return true;
  }

  private static isTimestamp(value: string): boolean {
    return typeof value === 'string' && value !== '' && Number.isFinite(Date.parse(value));
  }
}
