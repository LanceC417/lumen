import { common, wantConstant } from '@kit.AbilityKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { systemShare } from '@kit.ShareKit';
import { CanvasExportFormat } from '../../models/CanvasExportContracts';
import {
  ExportDeliveryAction,
  ExportDeliveryError,
  ExportDeliveryResult
} from '../../models/ExportDeliveryContracts';

export {
  ExportDeliveryAction,
  ExportDeliveryError,
  ExportDeliveryResult,
  ExportDeliveryStatus
} from '../../models/ExportDeliveryContracts';

interface PreparedSandboxFile {
  uri: string;
  cleanupPath?: string;
}

const PERMISSION_ERROR_CODES: number[] = [201, 13900012];
const PNG_SIGNATURE: number[] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/** 系统分享和用户确认式图库保存。只有系统明确回报完成时才返回“完成”。 */
export class ExportDeliveryService {
  private static galleryCopySequence: number = 0;
  static async viewImage(context: common.UIAbilityContext, sourceUri: string,
    format: CanvasExportFormat): Promise<string> {
    await ExportDeliveryService.validateImage(sourceUri, format);
    const mimeType = format === 'PNG' ? 'image/png' : format === 'TIFF' ? 'image/tiff' : 'image/jpeg';
    try {
      await context.startAbility({
        action: 'ohos.want.action.viewData',
        uri: ExportDeliveryService.toTransferableUri(sourceUri),
        type: mimeType,
        flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
      });
      return '已使用系统图片查看器打开导出文件';
    } catch (error) {
      const message = (error as Error).message;
      throw new ExportDeliveryError('VIEW_FAILED',
        message === '' ? '系统暂时无法打开导出文件' : `系统暂时无法打开导出文件：${message}`);
    }
  }

  static async shareImage(
    context: common.UIAbilityContext,
    sourceUri: string,
    format: CanvasExportFormat,
    title?: string
  ): Promise<ExportDeliveryResult> {
    await ExportDeliveryService.validateImage(sourceUri, format);
    const record: systemShare.SharedRecord = {
      utd: ExportDeliveryService.utd(format),
      uri: ExportDeliveryService.toTransferableUri(sourceUri),
      title: ExportDeliveryService.safeTitle(title)
    };
    const controller = new systemShare.ShareController(new systemShare.SharedData(record));
    return new Promise<ExportDeliveryResult>((resolve: (result: ExportDeliveryResult) => void) => {
      let settled = false;
      const completedCallback = (operation: systemShare.ShareOperationResult): void => {
        finish({
          action: '系统分享',
          status: '完成',
          sourceUri,
          targetName: operation.targetAbilityInfo.name,
          message: '系统已确认分享操作完成'
        });
      };
      const dismissCallback = (): void => {
        finish({
          action: '系统分享',
          status: '已取消',
          sourceUri,
          message: '已关闭系统分享面板，未分享文件'
        });
      };
      const cleanup = (): void => {
        try {
          controller.off('shareCompleted', completedCallback);
        } catch (_error) {
        }
        try {
          controller.off('dismiss', dismissCallback);
        } catch (_error) {
        }
      };
      const finish = (result: ExportDeliveryResult): void => {
        if (settled) {
          return;
        }
        settled = true;
        cleanup();
        resolve(result);
      };

      try {
        controller.on('shareCompleted', completedCallback);
        controller.on('dismiss', dismissCallback);
        controller.show(context, {
          selectionMode: systemShare.SelectionMode.SINGLE,
          previewMode: systemShare.SharePreviewMode.DETAIL
        }).catch((error: BusinessError): void => {
          finish(ExportDeliveryService.failureResult('系统分享', sourceUri, error));
        });
      } catch (error) {
        // on/show也可同步抛错；Promise自动拒绝不会释放已经注册的监听，必须走同一结算出口。
        finish(ExportDeliveryService.failureResult('系统分享', sourceUri, error as BusinessError));
      }
    });
  }

  static async saveImageToGallery(
    context: common.UIAbilityContext,
    sourceUri: string,
    format: CanvasExportFormat,
    title?: string
  ): Promise<ExportDeliveryResult> {
    await ExportDeliveryService.validateImage(sourceUri, format);
    const prepared = await ExportDeliveryService.prepareGallerySource(context, sourceUri, format);
    let helper: photoAccessHelper.PhotoAccessHelper | undefined = undefined;
    try {
      // 获取系统图库服务也可能失败，必须纳入临时副本的同一个清理事务。
      helper = photoAccessHelper.getPhotoAccessHelper(context);
      const config: photoAccessHelper.PhotoCreationConfig = {
        title: ExportDeliveryService.safeTitle(title),
        fileNameExtension: ExportDeliveryService.extension(format),
        photoType: photoAccessHelper.PhotoType.IMAGE
      };
      const createdUris = await helper.showAssetsCreationDialog([prepared.uri], [config]);
      if (createdUris.length === 0) {
        return {
          action: '保存到图库',
          status: '已取消',
          sourceUri,
          message: '已取消保存，图库中未创建照片'
        };
      }
      return {
        action: '保存到图库',
        status: '完成',
        sourceUri,
        destinationUri: createdUris[0],
        message: '照片已保存到系统图库'
      };
    } catch (error) {
      return ExportDeliveryService.failureResult('保存到图库', sourceUri, error as BusinessError);
    } finally {
      if (helper !== undefined) try { await helper.release(); } catch (_error) {}
      if (prepared.cleanupPath !== undefined) {
        try {
          fileIo.unlinkSync(prepared.cleanupPath);
        } catch (_error) {
        }
      }
    }
  }

  private static async validateImage(sourceUri: string, format: CanvasExportFormat): Promise<void> {
    if (sourceUri.trim() === '') {
      throw new ExportDeliveryError('INVALID_SOURCE', '没有可分享或保存的导出文件');
    }
    let stat: fileIo.Stat;
    try {
      stat = await fileIo.stat(sourceUri);
    } catch (_error) {
      throw new ExportDeliveryError('SOURCE_NOT_FOUND', '导出文件不存在或已经失去访问权限');
    }
    if (stat.size <= 0) {
      throw new ExportDeliveryError('EMPTY_SOURCE', '导出文件为空，不能分享或保存');
    }

    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      const header = new ArrayBuffer(8);
      const bytesRead = fileIo.readSync(opened.fd, header);
      const bytes = new Uint8Array(header);
      if (!ExportDeliveryService.matchesFormat(bytes, bytesRead, format)) {
        throw new ExportDeliveryError('UNSUPPORTED_FORMAT', `文件内容不是有效的 ${format} 图片`);
      }
    } finally {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_error) {
        }
      }
    }
  }

  private static matchesFormat(bytes: Uint8Array, length: number, format: CanvasExportFormat): boolean {
    if (format === 'JPEG') {
      return length >= 2 && bytes[0] === 0xFF && bytes[1] === 0xD8;
    }
    if (format === 'PNG') {
      if (length < PNG_SIGNATURE.length) {
        return false;
      }
      for (let index = 0; index < PNG_SIGNATURE.length; index += 1) {
        if (bytes[index] !== PNG_SIGNATURE[index]) {
          return false;
        }
      }
      return true;
    }
    return length >= 4 && ((bytes[0] === 0x49 && bytes[1] === 0x49 && bytes[2] === 42 && bytes[3] === 0) ||
      (bytes[0] === 0x4D && bytes[1] === 0x4D && bytes[2] === 0 && bytes[3] === 42));
  }

  private static async prepareGallerySource(
    context: common.UIAbilityContext,
    sourceUri: string,
    format: CanvasExportFormat
  ): Promise<PreparedSandboxFile> {
    if (sourceUri.indexOf('://') < 0 &&
      (sourceUri.startsWith(context.filesDir) || sourceUri.startsWith(context.cacheDir))) {
      return { uri: fileUri.getUriFromPath(sourceUri) };
    }

    const directory = `${context.cacheDir}/lumen-delivery`;
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    // 同一毫秒内连续发起两次图库保存时，各自拥有独立副本，不能互相清理在用文件。
    ExportDeliveryService.galleryCopySequence += 1;
    const destination = `${directory}/delivery-${Date.now()}-${ExportDeliveryService.galleryCopySequence}.${
      ExportDeliveryService.extension(format)}`;
    let source: fileIo.File | undefined = undefined;
    try {
      source = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      const expectedSize = fileIo.statSync(source.fd).size;
      await fileIo.copyFile(source.fd, destination, 0);
      const copied = await fileIo.stat(destination);
      if (expectedSize <= 0 || copied.size !== expectedSize) {
        throw new Error('缓存副本不完整');
      }
      return { uri: fileUri.getUriFromPath(destination), cleanupPath: destination };
    } catch (error) {
      try {
        if (fileIo.accessSync(destination)) {
          fileIo.unlinkSync(destination);
        }
      } catch (_cleanupError) {
      }
      const message = (error as Error).message;
      throw new ExportDeliveryError(
        'CACHE_COPY_FAILED',
        message === '' ? '无法准备图库保存文件' : `无法准备图库保存文件：${message}`
      );
    } finally {
      if (source !== undefined) {
        try {
          fileIo.closeSync(source);
        } catch (_error) {
        }
      }
    }
  }

  private static toTransferableUri(sourceUri: string): string {
    if (sourceUri.indexOf('://') >= 0) {
      return sourceUri;
    }
    return fileUri.getUriFromPath(sourceUri);
  }

  private static extension(format: CanvasExportFormat): string {
    if (format === 'PNG') {
      return 'png';
    }
    return format === 'TIFF' ? 'tif' : 'jpg';
  }

  private static utd(format: CanvasExportFormat): string {
    if (format === 'PNG') {
      return uniformTypeDescriptor.UniformDataType.PNG;
    }
    if (format === 'TIFF') {
      return uniformTypeDescriptor.UniformDataType.TIFF;
    }
    return uniformTypeDescriptor.UniformDataType.JPEG;
  }

  private static safeTitle(title: string | undefined): string {
    if (title === undefined || title.trim() === '') {
      return 'Lumen 成片';
    }
    return title.trim().replace(/[\\/:*?"<>|]/g, '-').substring(0, 96);
  }

  private static failureResult(
    action: ExportDeliveryAction,
    sourceUri: string,
    error: BusinessError
  ): ExportDeliveryResult {
    const code = error.code === undefined ? 0 : error.code;
    if (PERMISSION_ERROR_CODES.indexOf(code) >= 0) {
      return {
        action,
        status: '权限被拒绝',
        sourceUri,
        errorCode: code,
        message: `${action}未完成：系统未授予所需访问权限`
      };
    }
    return {
      action,
      status: '失败',
      sourceUri,
      errorCode: code,
      message: error.message === '' ? `${action}失败，请稍后重试` : `${action}失败：${error.message}`
    };
  }
}
