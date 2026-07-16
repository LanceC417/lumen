import { common } from '@kit.AbilityKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { systemShare } from '@kit.ShareKit';
import {
  TimelapseVideoDeliveryAction,
  TimelapseVideoDeliveryCleanupStatus,
  TimelapseVideoDeliveryError,
  TimelapseVideoDeliveryErrorCode,
  TimelapseVideoDeliveryResult
} from '../../models/TimelapseVideoDeliveryContracts';
import { isMp4FtypHeader, normalizeMp4FileName } from './TimelapseVideoDeliveryMath';

export {
  TimelapseVideoDeliveryAction,
  TimelapseVideoDeliveryCleanupStatus,
  TimelapseVideoDeliveryError,
  TimelapseVideoDeliveryErrorCode,
  TimelapseVideoDeliveryResult,
  TimelapseVideoDeliveryStatus
} from '../../models/TimelapseVideoDeliveryContracts';

const MP4_SUFFIX_CHOICE: string = 'MPEG-4 视频|mp4';
const PERMISSION_ERROR_CODES: number[] = [201, 13900012];

interface ValidatedVideoSource {
  sizeBytes: number;
}

class TimelapseVideoCopyFailure extends Error {
  readonly cleanupStatus: TimelapseVideoDeliveryCleanupStatus;
  readonly deliveryError: TimelapseVideoDeliveryError;

  constructor(cleanupStatus: TimelapseVideoDeliveryCleanupStatus, deliveryError: TimelapseVideoDeliveryError) {
    super(deliveryError.message);
    this.name = 'TimelapseVideoCopyFailure';
    this.cleanupStatus = cleanupStatus;
    this.deliveryError = deliveryError;
  }
}

/**
 * 将应用沙箱内的真实 MP4 交付给用户。
 *
 * 另存链路由系统选择器创建目标，使用 FD 到 FD 的文件复制，fsync 后再校验
 * 完整字节数和 ftyp。任何失败都会先将可写目标清空，再尝试删除，不会留下半成品。
 */
export class TimelapseVideoDeliveryService {
  static async pickAndSave(
    context: common.UIAbilityContext,
    sourceUri: string,
    suggestedName?: string
  ): Promise<TimelapseVideoDeliveryResult> {
    let source: ValidatedVideoSource;
    try {
      source = TimelapseVideoDeliveryService.validateSource(sourceUri);
    } catch (error) {
      return TimelapseVideoDeliveryService.failureResult(
        '另存为 MP4', sourceUri, error as TimelapseVideoDeliveryError
      );
    }

    const targetName = normalizeMp4FileName(suggestedName);
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [targetName];
    options.fileSuffixChoices = [MP4_SUFFIX_CHOICE];

    let destinations: string[];
    try {
      destinations = await new picker.DocumentViewPicker(context).save(options);
    } catch (error) {
      const pickerError = TimelapseVideoDeliveryService.wrapError(
        'PICKER_FAILED', '无法打开或完成系统保存选择器', error as BusinessError
      );
      return TimelapseVideoDeliveryService.failureResult('另存为 MP4', sourceUri, pickerError);
    }
    if (destinations.length === 0) {
      return {
        action: '另存为 MP4',
        status: '已取消',
        sourceUri,
        targetName,
        message: '已取消保存，未写入视频'
      };
    }

    const destinationUri = destinations[0].trim();
    if (destinationUri === '') {
      return TimelapseVideoDeliveryService.failureResult('另存为 MP4', sourceUri,
        new TimelapseVideoDeliveryError('INVALID_DESTINATION', '系统保存选择器未返回有效目标'));
    }
    if (destinationUri === sourceUri) {
      return TimelapseVideoDeliveryService.failureResult('另存为 MP4', sourceUri,
        new TimelapseVideoDeliveryError('INVALID_DESTINATION', '保存目标不能覆盖当前源视频'), destinationUri);
    }

    try {
      const bytesWritten = await TimelapseVideoDeliveryService.copyAndValidate(
        sourceUri, destinationUri, source.sizeBytes
      );
      return {
        action: '另存为 MP4',
        status: '完成',
        sourceUri,
        destinationUri,
        targetName,
        bytesWritten,
        message: '延时视频已保存到选定位置'
      };
    } catch (error) {
      const failedCopy = error as TimelapseVideoCopyFailure;
      const result = TimelapseVideoDeliveryService.failureResult(
        '另存为 MP4', sourceUri, failedCopy.deliveryError, destinationUri
      );
      result.cleanupStatus = failedCopy.cleanupStatus;
      return result;
    }
  }

  static async shareVideo(
    context: common.UIAbilityContext,
    sourceUri: string,
    title?: string
  ): Promise<TimelapseVideoDeliveryResult> {
    try {
      TimelapseVideoDeliveryService.validateSource(sourceUri);
    } catch (error) {
      return TimelapseVideoDeliveryService.failureResult(
        '系统分享', sourceUri, error as TimelapseVideoDeliveryError
      );
    }

    let controller: systemShare.ShareController;
    try {
      const record: systemShare.SharedRecord = {
        utd: uniformTypeDescriptor.UniformDataType.MPEG4,
        uri: TimelapseVideoDeliveryService.toTransferableUri(sourceUri),
        title: TimelapseVideoDeliveryService.safeTitle(title)
      };
      controller = new systemShare.ShareController(new systemShare.SharedData(record));
    } catch (error) {
      const shareError = TimelapseVideoDeliveryService.wrapError(
        'SHARE_FAILED', '无法准备系统分享数据', error as BusinessError
      );
      return TimelapseVideoDeliveryService.failureResult('系统分享', sourceUri, shareError);
    }
    return new Promise<TimelapseVideoDeliveryResult>((resolve: (result: TimelapseVideoDeliveryResult) => void) => {
      let settled = false;
      const completedCallback = (operation: systemShare.ShareOperationResult): void => {
        finish({
          action: '系统分享',
          status: '完成',
          sourceUri,
          targetName: operation.targetAbilityInfo.name,
          message: '系统已确认视频分享完成'
        });
      };
      const dismissCallback = (): void => {
        finish({
          action: '系统分享',
          status: '已取消',
          sourceUri,
          message: '已关闭系统分享面板，未分享视频'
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
      const finish = (result: TimelapseVideoDeliveryResult): void => {
        if (settled) {
          return;
        }
        settled = true;
        cleanup();
        resolve(result);
      };

      const failShare = (error: BusinessError): void => {
        const shareError = TimelapseVideoDeliveryService.wrapError(
          'SHARE_FAILED', '无法打开或完成系统分享', error
        );
        finish(TimelapseVideoDeliveryService.failureResult('系统分享', sourceUri, shareError));
      };
      try {
        controller.on('shareCompleted', completedCallback);
        controller.on('dismiss', dismissCallback);
        controller.show(context, {
          selectionMode: systemShare.SelectionMode.SINGLE,
          previewMode: systemShare.SharePreviewMode.DETAIL
        }).catch(failShare);
      } catch (error) {
        failShare(error as BusinessError);
      }
    });
  }

  private static validateSource(sourceUri: string): ValidatedVideoSource {
    if (sourceUri.trim() === '') {
      throw new TimelapseVideoDeliveryError('INVALID_SOURCE', '没有可保存或分享的视频');
    }
    let source: fileIo.File | undefined = undefined;
    try {
      source = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
    } catch (error) {
      throw TimelapseVideoDeliveryService.wrapError(
        'SOURCE_NOT_FOUND', '视频不存在或已失去访问权限', error as BusinessError
      );
    }
    try {
      const stat = fileIo.statSync(source.fd);
      if (stat.size <= 0) {
        throw new TimelapseVideoDeliveryError('EMPTY_SOURCE', '视频文件为空，不能保存或分享');
      }
      const header = new ArrayBuffer(12);
      const length = fileIo.readSync(source.fd, header);
      if (!isMp4FtypHeader(new Uint8Array(header), length)) {
        throw new TimelapseVideoDeliveryError('NOT_MP4', '视频内容不是有效的 MPEG-4 文件');
      }
      return { sizeBytes: stat.size };
    } catch (error) {
      if (error instanceof TimelapseVideoDeliveryError) {
        throw error;
      }
      throw TimelapseVideoDeliveryService.wrapError(
        'SOURCE_NOT_FOUND', '无法读取视频内容', error as BusinessError
      );
    } finally {
      try {
        fileIo.closeSync(source);
      } catch (_error) {
      }
    }
  }

  private static async copyAndValidate(
    sourceUri: string,
    destinationUri: string,
    expectedSize: number
  ): Promise<number> {
    let source: fileIo.File | undefined = undefined;
    let destination: fileIo.File | undefined = undefined;
    let failure: TimelapseVideoDeliveryError | undefined = undefined;
    let targetTruncated = false;
    try {
      source = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      destination = TimelapseVideoDeliveryService.openWritableDestination(destinationUri);
      fileIo.truncateSync(destination.fd, 0);
      targetTruncated = true;
      await fileIo.copyFile(source.fd, destination.fd, 0);
      fileIo.fsyncSync(destination.fd);

      const destinationStat = fileIo.statSync(destination.fd);
      if (destinationStat.size <= 0 || destinationStat.size !== expectedSize) {
        throw new TimelapseVideoDeliveryError(
          'DESTINATION_VALIDATION_FAILED',
          `目标视频字节数校验失败（应为 ${expectedSize}，实为 ${destinationStat.size}）`
        );
      }
      fileIo.lseek(destination.fd, 0, fileIo.WhenceType.SEEK_SET);
      const header = new ArrayBuffer(12);
      const length = fileIo.readSync(destination.fd, header);
      if (!isMp4FtypHeader(new Uint8Array(header), length)) {
        throw new TimelapseVideoDeliveryError('DESTINATION_VALIDATION_FAILED', '目标文件缺少 MP4 ftyp 文件类型盒');
      }
      return destinationStat.size;
    } catch (error) {
      failure = error instanceof TimelapseVideoDeliveryError ? error :
        TimelapseVideoDeliveryService.wrapError(
          'COPY_FAILED', '无法将视频写入选定位置', error as BusinessError
        );
      if (destination !== undefined) {
        try {
          fileIo.truncateSync(destination.fd, 0);
          fileIo.fsyncSync(destination.fd);
          targetTruncated = true;
        } catch (_cleanupError) {
          targetTruncated = false;
        }
      }
    } finally {
      if (source !== undefined) {
        try {
          fileIo.closeSync(source);
        } catch (_error) {
        }
      }
      if (destination !== undefined) {
        try {
          fileIo.closeSync(destination);
        } catch (_error) {
        }
      }
    }

    if (failure === undefined) {
      throw new TimelapseVideoCopyFailure(
        '无法清理', new TimelapseVideoDeliveryError('COPY_FAILED', '视频复制未完成')
      );
    }
    let cleanupStatus: TimelapseVideoDeliveryCleanupStatus = targetTruncated ? '已清空' : '无法清理';
    try {
      fileIo.unlinkSync(destinationUri);
      cleanupStatus = '已删除';
    } catch (_cleanupError) {
    }
    throw new TimelapseVideoCopyFailure(cleanupStatus, failure);
  }

  private static openWritableDestination(destinationUri: string): fileIo.File {
    try {
      return fileIo.openSync(destinationUri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    } catch (_truncationModeError) {
      let destination: fileIo.File;
      try {
        destination = fileIo.openSync(destinationUri, fileIo.OpenMode.READ_WRITE);
      } catch (error) {
        throw TimelapseVideoDeliveryService.wrapError(
          'DESTINATION_OPEN_FAILED', '无法打开选定的保存位置', error as BusinessError
        );
      }
      try {
        fileIo.truncateSync(destination.fd, 0);
        return destination;
      } catch (error) {
        try {
          fileIo.closeSync(destination);
        } catch (_closeError) {
        }
        throw TimelapseVideoDeliveryService.wrapError(
          'DESTINATION_OPEN_FAILED', '选定的保存位置不可写', error as BusinessError
        );
      }
    }
  }

  private static toTransferableUri(sourceUri: string): string {
    return sourceUri.indexOf('://') >= 0 ? sourceUri : fileUri.getUriFromPath(sourceUri);
  }

  private static safeTitle(title: string | undefined): string {
    if (title === undefined || title.trim() === '') {
      return 'Lumen 延时视频';
    }
    return title.trim().replace(/[\\/:*?"<>|]/g, '-').substring(0, 96);
  }

  private static wrapError(
    code: TimelapseVideoDeliveryErrorCode,
    prefix: string,
    error: BusinessError
  ): TimelapseVideoDeliveryError {
    const businessError = error as BusinessError;
    const systemErrorCode = businessError.code === undefined ? undefined : businessError.code;
    const detail = error.message === undefined || error.message.trim() === '' ? '' : `：${error.message}`;
    return new TimelapseVideoDeliveryError(code, `${prefix}${detail}`, systemErrorCode);
  }

  private static failureResult(
    action: TimelapseVideoDeliveryAction,
    sourceUri: string,
    deliveryError: TimelapseVideoDeliveryError,
    destinationUri?: string
  ): TimelapseVideoDeliveryResult {
    if (deliveryError.systemErrorCode !== undefined &&
      PERMISSION_ERROR_CODES.indexOf(deliveryError.systemErrorCode) >= 0) {
      return {
        action,
        status: '权限被拒绝',
        sourceUri,
        destinationUri,
        message: `${action}未完成：系统未授予所需访问权限`,
        errorCode: deliveryError.code,
        systemErrorCode: deliveryError.systemErrorCode
      };
    }
    return {
      action,
      status: '失败',
      sourceUri,
      destinationUri,
      message: deliveryError.message,
      errorCode: deliveryError.code,
      systemErrorCode: deliveryError.systemErrorCode
    };
  }
}
