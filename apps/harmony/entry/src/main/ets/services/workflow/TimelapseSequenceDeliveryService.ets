import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { WorkflowJob } from '../../models/LandscapeWorkflow';
import {
  TimelapseSequenceDeliveryCleanupStatus,
  TimelapseSequenceDeliveryError,
  TimelapseSequenceDeliveryErrorCode,
  TimelapseSequenceDeliveryExtraTargetResult,
  TimelapseSequenceDeliveryItemResult,
  TimelapseSequenceDeliveryResult,
  TimelapseSequenceDeliveryStatus
} from '../../models/TimelapseSequenceDeliveryContracts';
import {
  buildTimelapseSequencePlans,
  isPngSignature,
  TimelapseSequenceFramePlan
} from './TimelapseSequenceDeliveryMath';

export {
  TimelapseSequenceDeliveryCleanupStatus,
  TimelapseSequenceDeliveryError,
  TimelapseSequenceDeliveryErrorCode,
  TimelapseSequenceDeliveryExtraTargetResult,
  TimelapseSequenceDeliveryItemResult,
  TimelapseSequenceDeliveryItemStatus,
  TimelapseSequenceDeliveryResult,
  TimelapseSequenceDeliveryStatus
} from '../../models/TimelapseSequenceDeliveryContracts';

const PNG_SUFFIX_CHOICE: string = 'PNG 图像|png';
const MAX_SEQUENCE_FRAMES: number = 500;
const PERMISSION_ERROR_CODES: number[] = [201, 13900012];

interface ValidatedSequenceSource {
  sizeBytes: number;
}

class TimelapseSequenceCopyFailure extends Error {
  readonly cleanupStatus: TimelapseSequenceDeliveryCleanupStatus;
  readonly deliveryError: TimelapseSequenceDeliveryError;

  constructor(cleanupStatus: TimelapseSequenceDeliveryCleanupStatus,
    deliveryError: TimelapseSequenceDeliveryError) {
    super(deliveryError.message);
    this.name = 'TimelapseSequenceCopyFailure';
    this.cleanupStatus = cleanupStatus;
    this.deliveryError = deliveryError;
  }
}

/**
 * 将 WorkflowJob 中的全部 timelapse-frame-* 输出交付到用户选择的位置。
 *
 * 系统 DocumentViewPicker 一次接收所有目标文件名；只有它返回数量完全一致、
 * 非空且互不重复的 URI 后才开始写入。每帧使用 FD 到 FD 复制、fsync、字节数
 * 与 PNG 签名复核。单帧失败不会伪装成全序列成功，其半成品会删除或至少清空。
 */
export class TimelapseSequenceDeliveryService {
  static async pickAndSave(
    context: common.UIAbilityContext,
    job: WorkflowJob,
    suggestedStem?: string
  ): Promise<TimelapseSequenceDeliveryResult> {
    if (job.workflowKind !== 'timelapse' || job.status !== 'succeeded') {
      return TimelapseSequenceDeliveryService.emptyFailure(
        job.jobId, 'INVALID_JOB', '只有已完成的延时任务才能保存 PNG 序列'
      );
    }

    let plans: TimelapseSequenceFramePlan[];
    try {
      plans = buildTimelapseSequencePlans(job.outputs, suggestedStem);
    } catch (error) {
      return TimelapseSequenceDeliveryService.emptyFailure(
        job.jobId, 'DUPLICATE_FRAME_SEQUENCE', (error as Error).message
      );
    }
    if (plans.length === 0) {
      return TimelapseSequenceDeliveryService.emptyFailure(
        job.jobId, 'NO_FRAMES', '该任务没有可交付的 PNG 序列帧'
      );
    }
    if (plans.length > MAX_SEQUENCE_FRAMES) {
      return TimelapseSequenceDeliveryService.failureFromPlans(
        job.jobId, plans, 'TOO_MANY_FRAMES', `一次最多保存 ${MAX_SEQUENCE_FRAMES} 帧`
      );
    }

    const items = TimelapseSequenceDeliveryService.createPendingItems(plans);
    const validatedSources: ValidatedSequenceSource[] = [];
    let invalidSources = 0;
    for (let index = 0; index < plans.length; index += 1) {
      try {
        const source = TimelapseSequenceDeliveryService.validateSource(plans[index]);
        validatedSources.push(source);
        items[index].expectedBytes = source.sizeBytes;
      } catch (error) {
        const deliveryError = error as TimelapseSequenceDeliveryError;
        validatedSources.push({ sizeBytes: 0 });
        invalidSources += 1;
        items[index].status = '源文件无效';
        items[index].errorCode = deliveryError.code;
        items[index].systemErrorCode = deliveryError.systemErrorCode;
        items[index].message = deliveryError.message;
      }
    }
    if (invalidSources > 0) {
      for (let index = 0; index < items.length; index += 1) {
        if (items[index].status === '未写入') {
          items[index].message = '序列中存在无效帧，本帧未写入';
        }
      }
      return TimelapseSequenceDeliveryService.summarize(
        job.jobId, items, 'INVALID_SOURCE', `发现 ${invalidSources} 个无效源帧，未创建任何目标文件`
      );
    }

    const options = new picker.DocumentSaveOptions();
    options.newFileNames = plans.map((plan: TimelapseSequenceFramePlan): string => plan.targetName);
    options.fileSuffixChoices = [PNG_SUFFIX_CHOICE];
    let destinations: string[];
    try {
      destinations = await new picker.DocumentViewPicker(context).save(options);
    } catch (error) {
      const pickerError = TimelapseSequenceDeliveryService.wrapError(
        'PICKER_FAILED', '无法打开或完成系统批量保存选择器', error as BusinessError
      );
      TimelapseSequenceDeliveryService.applyTopLevelError(items, pickerError);
      return TimelapseSequenceDeliveryService.summarize(
        job.jobId, items, pickerError.code, pickerError.message, pickerError.systemErrorCode
      );
    }
    if (destinations.length === 0) {
      for (let index = 0; index < items.length; index += 1) {
        items[index].message = '已取消保存，本帧未写入';
      }
      return {
        action: '保存 PNG 序列',
        status: '已取消',
        jobId: job.jobId,
        totalFrames: items.length,
        savedFrames: 0,
        failedFrames: 0,
        cleanedFrames: 0,
        items,
        extraTargets: [],
        message: '已取消保存，未创建 PNG 序列'
      };
    }

    const destinationError = TimelapseSequenceDeliveryService.validateDestinations(plans, destinations);
    if (destinationError !== undefined) {
      const extraTargets = TimelapseSequenceDeliveryService.cleanupRejectedDestinations(
        plans, destinations, items, destinationError
      );
      return TimelapseSequenceDeliveryService.summarize(
        job.jobId, items, destinationError.code, destinationError.message,
        destinationError.systemErrorCode, extraTargets
      );
    }

    for (let index = 0; index < plans.length; index += 1) {
      const destinationUri = destinations[index].trim();
      items[index].destinationUri = destinationUri;
      try {
        const bytesWritten = await TimelapseSequenceDeliveryService.copyAndValidate(
          plans[index].sourceUri, destinationUri, validatedSources[index].sizeBytes
        );
        items[index].status = '完成';
        items[index].bytesWritten = bytesWritten;
        items[index].message = '已写入并通过 PNG 完整性校验';
      } catch (error) {
        const copyFailure = error as TimelapseSequenceCopyFailure;
        items[index].status = copyFailure.cleanupStatus === '无法清理' ? '清理失败' : '已清理';
        items[index].cleanupStatus = copyFailure.cleanupStatus;
        items[index].errorCode = copyFailure.deliveryError.code;
        items[index].systemErrorCode = copyFailure.deliveryError.systemErrorCode;
        items[index].message = copyFailure.cleanupStatus === '无法清理'
          ? `${copyFailure.deliveryError.message}；系统未允许清理目标，请在文件管理中删除该半成品`
          : `${copyFailure.deliveryError.message}；该帧半成品${copyFailure.cleanupStatus}`;
      }
    }
    return TimelapseSequenceDeliveryService.summarize(job.jobId, items);
  }

  private static validateSource(plan: TimelapseSequenceFramePlan): ValidatedSequenceSource {
    if (plan.sourceUri.trim() === '' || plan.mimeType.toLowerCase() !== 'image/png') {
      throw new TimelapseSequenceDeliveryError('INVALID_SOURCE', '工作流帧缺少有效 PNG 来源');
    }
    let source: fileIo.File | undefined = undefined;
    try {
      source = fileIo.openSync(plan.sourceUri, fileIo.OpenMode.READ_ONLY);
    } catch (error) {
      throw TimelapseSequenceDeliveryService.wrapError(
        'SOURCE_NOT_FOUND', '序列帧不存在或已失去访问权限', error as BusinessError
      );
    }
    try {
      const stat = fileIo.statSync(source.fd);
      if (stat.size <= 0) {
        throw new TimelapseSequenceDeliveryError('EMPTY_SOURCE', '序列帧文件为空');
      }
      if (plan.recordedSizeBytes <= 0 || stat.size !== plan.recordedSizeBytes) {
        throw new TimelapseSequenceDeliveryError(
          'SOURCE_SIZE_CHANGED',
          `序列帧字节数已变化（任务记录 ${plan.recordedSizeBytes}，当前 ${stat.size}）`
        );
      }
      const header = new ArrayBuffer(8);
      const length = fileIo.readSync(source.fd, header);
      if (!isPngSignature(new Uint8Array(header), length)) {
        throw new TimelapseSequenceDeliveryError('NOT_PNG', '序列帧内容不是有效 PNG 文件');
      }
      return { sizeBytes: stat.size };
    } catch (error) {
      if (error instanceof TimelapseSequenceDeliveryError) {
        throw error;
      }
      throw TimelapseSequenceDeliveryService.wrapError(
        'SOURCE_NOT_FOUND', '无法读取序列帧内容', error as BusinessError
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

  private static validateDestinations(
    plans: TimelapseSequenceFramePlan[],
    destinations: string[]
  ): TimelapseSequenceDeliveryError | undefined {
    if (destinations.length !== plans.length) {
      return new TimelapseSequenceDeliveryError(
        'DESTINATION_COUNT_MISMATCH',
        `系统创建了 ${destinations.length} 个目标，但序列需要 ${plans.length} 个；未开始复制`
      );
    }
    const destinationSet = new Set<string>();
    const sourceSet = new Set<string>();
    for (let index = 0; index < plans.length; index += 1) {
      sourceSet.add(plans[index].sourceUri);
    }
    for (let index = 0; index < destinations.length; index += 1) {
      const destination = destinations[index].trim();
      if (destination === '') {
        return new TimelapseSequenceDeliveryError('INVALID_DESTINATION', '系统返回了空的保存目标');
      }
      if (sourceSet.has(destination)) {
        return new TimelapseSequenceDeliveryError('INVALID_DESTINATION', '保存目标不能覆盖工作流源帧');
      }
      if (destinationSet.has(destination)) {
        return new TimelapseSequenceDeliveryError('DUPLICATE_DESTINATION', '系统返回了重复的保存目标');
      }
      destinationSet.add(destination);
    }
    return undefined;
  }

  private static async copyAndValidate(
    sourceUri: string,
    destinationUri: string,
    expectedSize: number
  ): Promise<number> {
    let source: fileIo.File | undefined = undefined;
    let destination: fileIo.File | undefined = undefined;
    let failure: TimelapseSequenceDeliveryError | undefined = undefined;
    try {
      source = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      destination = TimelapseSequenceDeliveryService.openWritableDestination(destinationUri);
      fileIo.truncateSync(destination.fd, 0);
      await fileIo.copyFile(source.fd, destination.fd, 0);
      fileIo.fsyncSync(destination.fd);

      const destinationStat = fileIo.statSync(destination.fd);
      if (destinationStat.size <= 0 || destinationStat.size !== expectedSize) {
        throw new TimelapseSequenceDeliveryError(
          'DESTINATION_VALIDATION_FAILED',
          `目标帧字节数校验失败（应为 ${expectedSize}，实为 ${destinationStat.size}）`
        );
      }
      fileIo.lseek(destination.fd, 0, fileIo.WhenceType.SEEK_SET);
      const header = new ArrayBuffer(8);
      const length = fileIo.readSync(destination.fd, header);
      if (!isPngSignature(new Uint8Array(header), length)) {
        throw new TimelapseSequenceDeliveryError('DESTINATION_VALIDATION_FAILED', '目标文件缺少 PNG 签名');
      }
      return destinationStat.size;
    } catch (error) {
      failure = error instanceof TimelapseSequenceDeliveryError ? error :
        TimelapseSequenceDeliveryService.wrapError(
          'COPY_FAILED', '无法将序列帧写入选定位置', error as BusinessError
        );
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
    const cleanupStatus = TimelapseSequenceDeliveryService.cleanupDestination(destinationUri);
    throw new TimelapseSequenceCopyFailure(
      cleanupStatus,
      failure === undefined
        ? new TimelapseSequenceDeliveryError('COPY_FAILED', '序列帧复制未完成')
        : failure
    );
  }

  private static openWritableDestination(destinationUri: string): fileIo.File {
    try {
      return fileIo.openSync(destinationUri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    } catch (_truncationModeError) {
      let destination: fileIo.File;
      try {
        destination = fileIo.openSync(destinationUri, fileIo.OpenMode.READ_WRITE);
      } catch (error) {
        throw TimelapseSequenceDeliveryService.wrapError(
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
        throw TimelapseSequenceDeliveryService.wrapError(
          'DESTINATION_OPEN_FAILED', '选定的保存位置不可写', error as BusinessError
        );
      }
    }
  }

  private static cleanupRejectedDestinations(
    plans: TimelapseSequenceFramePlan[],
    destinations: string[],
    items: TimelapseSequenceDeliveryItemResult[],
    error: TimelapseSequenceDeliveryError
  ): TimelapseSequenceDeliveryExtraTargetResult[] {
    const sourceUris = new Set<string>();
    const cleanupByUri = new Map<string, TimelapseSequenceDeliveryCleanupStatus>();
    const extraTargets: TimelapseSequenceDeliveryExtraTargetResult[] = [];
    for (let index = 0; index < plans.length; index += 1) {
      sourceUris.add(plans[index].sourceUri);
    }
    for (let index = 0; index < items.length; index += 1) {
      items[index].errorCode = error.code;
      items[index].systemErrorCode = error.systemErrorCode;
      items[index].message = error.message;
      if (index >= destinations.length) {
        items[index].cleanupStatus = '未创建';
        continue;
      }
      const destination = destinations[index].trim();
      items[index].destinationUri = destination;
      if (destination === '' || sourceUris.has(destination)) {
        items[index].cleanupStatus = '未创建';
        continue;
      }
      const existingCleanup = cleanupByUri.get(destination);
      if (existingCleanup !== undefined) {
        items[index].cleanupStatus = existingCleanup;
        items[index].status = existingCleanup === '无法清理' ? '清理失败' : '已清理';
        continue;
      }
      const cleanupStatus = TimelapseSequenceDeliveryService.cleanupDestination(destination);
      cleanupByUri.set(destination, cleanupStatus);
      items[index].cleanupStatus = cleanupStatus;
      items[index].status = cleanupStatus === '无法清理' ? '清理失败' : '已清理';
    }
    // 极端情况下系统可能返回多余目标；同样清理，但不虚构其对应的工作流帧。
    for (let index = items.length; index < destinations.length; index += 1) {
      const destination = destinations[index].trim();
      if (destination !== '' && !sourceUris.has(destination) && !cleanupByUri.has(destination)) {
        const cleanupStatus = TimelapseSequenceDeliveryService.cleanupDestination(destination);
        cleanupByUri.set(destination, cleanupStatus);
        extraTargets.push({
          destinationUri: destination,
          cleanupStatus,
          message: cleanupStatus === '无法清理'
            ? '系统返回了多余目标且不允许清理，请在文件管理中删除该空文件'
            : `系统返回了多余目标，${cleanupStatus}`
        });
      }
    }
    return extraTargets;
  }

  private static cleanupDestination(destinationUri: string): TimelapseSequenceDeliveryCleanupStatus {
    let opened: fileIo.File | undefined = undefined;
    let truncated = false;
    try {
      opened = fileIo.openSync(destinationUri, fileIo.OpenMode.READ_WRITE);
      fileIo.truncateSync(opened.fd, 0);
      fileIo.fsyncSync(opened.fd);
      truncated = true;
    } catch (_error) {
    } finally {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_closeError) {
        }
      }
    }
    try {
      fileIo.unlinkSync(destinationUri);
      return '已删除';
    } catch (_error) {
      return truncated ? '已清空' : '无法清理';
    }
  }

  private static createPendingItems(plans: TimelapseSequenceFramePlan[]): TimelapseSequenceDeliveryItemResult[] {
    return plans.map((plan: TimelapseSequenceFramePlan): TimelapseSequenceDeliveryItemResult => {
      return {
        artifactId: plan.artifactId,
        role: plan.role,
        sequence: plan.sequence,
        sourceUri: plan.sourceUri,
        targetName: plan.targetName,
        status: '未写入',
        expectedBytes: plan.recordedSizeBytes,
        bytesWritten: 0,
        message: '等待选择保存位置'
      };
    });
  }

  private static applyTopLevelError(
    items: TimelapseSequenceDeliveryItemResult[],
    error: TimelapseSequenceDeliveryError
  ): void {
    for (let index = 0; index < items.length; index += 1) {
      items[index].message = error.message;
      items[index].errorCode = error.code;
      items[index].systemErrorCode = error.systemErrorCode;
    }
  }

  private static summarize(
    jobId: string,
    items: TimelapseSequenceDeliveryItemResult[],
    topErrorCode?: TimelapseSequenceDeliveryErrorCode,
    explicitMessage?: string,
    topSystemErrorCode?: number,
    extraTargets: TimelapseSequenceDeliveryExtraTargetResult[] = []
  ): TimelapseSequenceDeliveryResult {
    let savedFrames = 0;
    let cleanedFrames = 0;
    let permissionFailures = 0;
    let firstErrorCode = topErrorCode;
    let firstSystemErrorCode = topSystemErrorCode;
    for (let index = 0; index < items.length; index += 1) {
      if (items[index].status === '完成') {
        savedFrames += 1;
      }
      if (items[index].status === '已清理') {
        cleanedFrames += 1;
      }
      if (items[index].systemErrorCode !== undefined &&
        PERMISSION_ERROR_CODES.indexOf(items[index].systemErrorCode as number) >= 0) {
        permissionFailures += 1;
      }
      if (firstErrorCode === undefined && items[index].errorCode !== undefined) {
        firstErrorCode = items[index].errorCode;
      }
      if (firstSystemErrorCode === undefined && items[index].systemErrorCode !== undefined) {
        firstSystemErrorCode = items[index].systemErrorCode;
      }
    }
    const failedFrames = items.length - savedFrames;
    let status: TimelapseSequenceDeliveryStatus;
    let message: string;
    if (savedFrames === items.length) {
      status = '完成';
      message = `已保存并校验全部 ${savedFrames} 帧 PNG`;
    } else if (savedFrames > 0) {
      status = '部分失败';
      message = `已保存 ${savedFrames} 帧，${failedFrames} 帧未完成；失败帧半成品已按逐项结果处理`;
    } else if (permissionFailures === items.length && items.length > 0) {
      status = '权限被拒绝';
      message = '系统未授予保存序列所需的文件访问权限';
    } else {
      status = '失败';
      message = explicitMessage === undefined || explicitMessage.trim() === ''
        ? 'PNG 序列未能保存，请查看逐帧结果' : explicitMessage;
    }
    return {
      action: '保存 PNG 序列',
      status,
      jobId,
      totalFrames: items.length,
      savedFrames,
      failedFrames,
      cleanedFrames,
      items,
      extraTargets,
      message,
      errorCode: firstErrorCode,
      systemErrorCode: firstSystemErrorCode
    };
  }

  private static failureFromPlans(
    jobId: string,
    plans: TimelapseSequenceFramePlan[],
    code: TimelapseSequenceDeliveryErrorCode,
    message: string
  ): TimelapseSequenceDeliveryResult {
    const items = TimelapseSequenceDeliveryService.createPendingItems(plans);
    const error = new TimelapseSequenceDeliveryError(code, message);
    TimelapseSequenceDeliveryService.applyTopLevelError(items, error);
    return TimelapseSequenceDeliveryService.summarize(jobId, items, code, message);
  }

  private static emptyFailure(
    jobId: string,
    code: TimelapseSequenceDeliveryErrorCode,
    message: string
  ): TimelapseSequenceDeliveryResult {
    return {
      action: '保存 PNG 序列',
      status: '失败',
      jobId,
      totalFrames: 0,
      savedFrames: 0,
      failedFrames: 0,
      cleanedFrames: 0,
      items: [],
      extraTargets: [],
      message,
      errorCode: code
    };
  }

  private static wrapError(
    code: TimelapseSequenceDeliveryErrorCode,
    prefix: string,
    error: BusinessError
  ): TimelapseSequenceDeliveryError {
    const systemErrorCode = error.code === undefined ? undefined : error.code;
    const detail = error.message === undefined || error.message.trim() === '' ? '' : `：${error.message}`;
    return new TimelapseSequenceDeliveryError(code, `${prefix}${detail}`, systemErrorCode);
  }
}
