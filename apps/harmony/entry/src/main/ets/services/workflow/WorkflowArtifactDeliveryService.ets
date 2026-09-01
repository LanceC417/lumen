import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import {
  inspectWorkflowPngHeader,
  isWorkflowPngIendTail,
  normalizeWorkflowPngFileName,
  WorkflowPngHeaderEvidence
} from './WorkflowArtifactDeliveryMath';

export type WorkflowArtifactDeliveryErrorCode =
  'INVALID_SOURCE' |
  'SOURCE_NOT_FOUND' |
  'SOURCE_SIZE_CHANGED' |
  'NOT_PNG' |
  'PNG_LENGTH_INVALID' |
  'PICKER_FAILED' |
  'INVALID_DESTINATION' |
  'DESTINATION_OPEN_FAILED' |
  'COPY_FAILED' |
  'DESTINATION_VALIDATION_FAILED';

export interface WorkflowArtifactDeliveryResult {
  status: '完成' | '已取消' | '失败';
  message: string;
  destinationUri?: string;
  bytesWritten?: number;
  errorCode?: WorkflowArtifactDeliveryErrorCode;
  systemErrorCode?: number;
}

const PFM_SUFFIX_CHOICE: string = 'Portable FloatMap 32F|pfm';
const PNG_SUFFIX_CHOICE: string = 'PNG 图像|png';
const PNG_HEADER_BYTES: number = 29;
const PNG_END_BYTES: number = 12;

class WorkflowArtifactDeliveryError extends Error {
  readonly code: WorkflowArtifactDeliveryErrorCode;
  readonly systemErrorCode?: number;

  constructor(code: WorkflowArtifactDeliveryErrorCode, message: string, systemErrorCode?: number) {
    super(message);
    this.name = 'WorkflowArtifactDeliveryError';
    this.code = code;
    this.systemErrorCode = systemErrorCode;
  }
}

/** 交付不能进入图库的专业中间产物；当前只接受经过头部和长度验证的 RGB Float32 PFM。 */
export class WorkflowArtifactDeliveryService {
  /**
   * 将工作流已经生成的原始 PNG 成片直接交付给用户。
   * 这条路径不经画布重新合成或编码，不会触发画布导出的像素上限。
   */
  static async pickAndSavePng(context: common.UIAbilityContext, sourceUri: string,
    suggestedName: string, recordedSizeBytes?: number): Promise<WorkflowArtifactDeliveryResult> {
    let sourceBytes: number;
    try {
      sourceBytes = WorkflowArtifactDeliveryService.validatePng(sourceUri, recordedSizeBytes);
    } catch (error) {
      return WorkflowArtifactDeliveryService.pngFailure(error as WorkflowArtifactDeliveryError);
    }

    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [normalizeWorkflowPngFileName(suggestedName)];
    options.fileSuffixChoices = [PNG_SUFFIX_CHOICE];
    let destinations: string[];
    try {
      destinations = await new picker.DocumentViewPicker(context).save(options);
    } catch (error) {
      const businessError = error as BusinessError;
      return WorkflowArtifactDeliveryService.pngFailure(new WorkflowArtifactDeliveryError(
        'PICKER_FAILED', '无法打开或完成系统保存选择器', businessError.code
      ));
    }
    if (destinations.length === 0) {
      return { status: '已取消', message: '已取消保存，原尺寸 PNG 成片仍保留在任务中' };
    }
    const destination = destinations[0].trim();
    if (destination === '') {
      return WorkflowArtifactDeliveryService.pngFailure(new WorkflowArtifactDeliveryError(
        'INVALID_DESTINATION', '系统保存选择器未返回有效位置'
      ));
    }
    if (destination === sourceUri) {
      return WorkflowArtifactDeliveryService.pngFailure(new WorkflowArtifactDeliveryError(
        'INVALID_DESTINATION', '保存位置不能覆盖任务中的 PNG 原成片'
      ));
    }
    try {
      await WorkflowArtifactDeliveryService.copyExactPng(sourceUri, destination, sourceBytes);
      return {
        status: '完成',
        message: '原尺寸 PNG 成片已保存并通过完整性复检',
        destinationUri: destination,
        bytesWritten: sourceBytes
      };
    } catch (error) {
      return WorkflowArtifactDeliveryService.pngFailure(error as WorkflowArtifactDeliveryError);
    }
  }

  static async pickAndSavePfm(context: common.UIAbilityContext, sourceUri: string,
    suggestedName: string): Promise<WorkflowArtifactDeliveryResult> {
    try {
      const sourceBytes = WorkflowArtifactDeliveryService.validatePfm(sourceUri);
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [WorkflowArtifactDeliveryService.pfmName(suggestedName)];
      options.fileSuffixChoices = [PFM_SUFFIX_CHOICE];
      const destinations = await new picker.DocumentViewPicker(context).save(options);
      if (destinations.length === 0 || destinations[0].trim() === '') {
        return { status: '已取消', message: '已取消保存，32F HDR 文件仍保留在任务中' };
      }
      const destination = destinations[0].trim();
      if (destination === sourceUri) {
        return { status: '失败', message: '保存位置不能覆盖任务中的 32F HDR 源文件' };
      }
      await WorkflowArtifactDeliveryService.copyExact(sourceUri, destination, sourceBytes);
      return {
        status: '完成',
        message: '32F HDR 合成缓存已保存到选定位置',
        destinationUri: destination,
        bytesWritten: sourceBytes
      };
    } catch (error) {
      const message = (error as Error).message;
      return { status: '失败', message: message === '' ? '32F HDR 保存失败' : message };
    }
  }

  private static validatePng(path: string, expectedBytes?: number): number {
    if (path.trim() === '') {
      throw new WorkflowArtifactDeliveryError('INVALID_SOURCE', 'PNG 成片没有有效的文件位置');
    }
    let source: fileIo.File | undefined = undefined;
    try {
      try {
        source = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      } catch (error) {
        const businessError = error as BusinessError;
        throw new WorkflowArtifactDeliveryError(
          'SOURCE_NOT_FOUND', 'PNG 成片不存在或已失去访问权限', businessError.code
        );
      }
      const stat = fileIo.statSync(source.fd);
      if (stat.size < PNG_HEADER_BYTES + PNG_END_BYTES) {
        throw new WorkflowArtifactDeliveryError('PNG_LENGTH_INVALID', 'PNG 成片文件长度无效');
      }
      if (expectedBytes !== undefined && (expectedBytes <= 0 || stat.size !== expectedBytes)) {
        throw new WorkflowArtifactDeliveryError(
          'SOURCE_SIZE_CHANGED', `PNG 成片字节数已变化（应为 ${expectedBytes}，当前 ${stat.size}）`
        );
      }
      const headerBuffer = new ArrayBuffer(PNG_HEADER_BYTES);
      const headerRead = fileIo.readSync(source.fd, headerBuffer, { offset: 0, length: PNG_HEADER_BYTES });
      const evidence: WorkflowPngHeaderEvidence = inspectWorkflowPngHeader(
        new Uint8Array(headerBuffer), headerRead
      );
      if (!evidence.valid) {
        throw new WorkflowArtifactDeliveryError('NOT_PNG', evidence.reason);
      }
      const tailBuffer = new ArrayBuffer(PNG_END_BYTES);
      const tailRead = fileIo.readSync(source.fd, tailBuffer, {
        offset: stat.size - PNG_END_BYTES,
        length: PNG_END_BYTES
      });
      if (!isWorkflowPngIendTail(new Uint8Array(tailBuffer), tailRead)) {
        throw new WorkflowArtifactDeliveryError('PNG_LENGTH_INVALID', 'PNG 成片未以完整 IEND 块结束');
      }
      return stat.size;
    } catch (error) {
      if (error instanceof WorkflowArtifactDeliveryError) {
        throw error;
      }
      const businessError = error as BusinessError;
      throw new WorkflowArtifactDeliveryError(
        'SOURCE_NOT_FOUND', '无法读取 PNG 成片内容', businessError.code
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

  private static async copyExactPng(sourceUri: string, destinationUri: string,
    expectedBytes: number): Promise<void> {
    let source: fileIo.File | undefined = undefined;
    let destination: fileIo.File | undefined = undefined;
    let ownsEmptyDestination = false;
    try {
      source = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      try {
        destination = fileIo.openSync(destinationUri, fileIo.OpenMode.READ_WRITE);
      } catch (error) {
        const businessError = error as BusinessError;
        throw new WorkflowArtifactDeliveryError(
          'DESTINATION_OPEN_FAILED', '选定的保存位置不可写', businessError.code
        );
      }
      // 先读元信息再取得本次写入所有权；禁止使用 TRUNC 打开用户目标。
      if (fileIo.statSync(destination.fd).size !== 0) {
        throw new WorkflowArtifactDeliveryError('INVALID_DESTINATION',
          '保存目标已有内容，为保护现有文件未写入；请选择新文件名');
      }
      ownsEmptyDestination = true;
      await fileIo.copyFile(source.fd, destination.fd, 0);
      fileIo.fsyncSync(destination.fd);
      const destinationSize = fileIo.statSync(destination.fd).size;
      if (destinationSize !== expectedBytes) {
        throw new WorkflowArtifactDeliveryError(
          'DESTINATION_VALIDATION_FAILED',
          `PNG 复制后字节数不一致（应为 ${expectedBytes}，实为 ${destinationSize}）`
        );
      }
      WorkflowArtifactDeliveryService.validatePng(destinationUri, expectedBytes);
    } catch (error) {
      if (ownsEmptyDestination && destination !== undefined) {
        WorkflowArtifactDeliveryService.clearPartialDestination(destination);
      }
      if (error instanceof WorkflowArtifactDeliveryError) {
        throw error;
      }
      const businessError = error as BusinessError;
      throw new WorkflowArtifactDeliveryError(
        'COPY_FAILED', '无法将 PNG 原成片写入选定位置', businessError.code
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
  }

  private static pngFailure(error: WorkflowArtifactDeliveryError): WorkflowArtifactDeliveryResult {
    return {
      status: '失败',
      message: `PNG 成片保存失败：${error.message}`,
      errorCode: error.code,
      systemErrorCode: error.systemErrorCode
    };
  }

  private static validatePfm(path: string, expectedBytes?: number): number {
    if (path.trim() === '' || !fileIo.accessSync(path)) {
      throw new Error('32F HDR 文件不存在或已失去访问权限');
    }
    let source: fileIo.File | undefined = undefined;
    try {
      source = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const stat = fileIo.statSync(source.fd);
      if (stat.size <= 16 || (expectedBytes !== undefined && stat.size !== expectedBytes)) {
        throw new Error('32F HDR 文件长度校验失败');
      }
      const headerBuffer = new ArrayBuffer(Math.min(128, stat.size));
      const read = fileIo.readSync(source.fd, headerBuffer);
      const header = WorkflowArtifactDeliveryService.asciiHeader(new Uint8Array(headerBuffer, 0, read));
      const lines = header.split('\n');
      if (lines.length < 3 || lines[0] !== 'PF' || lines[2].trim() !== '-1.0') {
        throw new Error('文件不是受支持的小端 RGB Float32 PFM');
      }
      const dimensions = lines[1].trim().split(/\s+/);
      if (dimensions.length !== 2) {
        throw new Error('32F HDR 尺寸头无效');
      }
      const width = Number(dimensions[0]);
      const height = Number(dimensions[1]);
      if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0) {
        throw new Error('32F HDR 尺寸无效');
      }
      const headerBytes = lines[0].length + lines[1].length + lines[2].length + 3;
      if (headerBytes + width * height * 3 * 4 !== stat.size) {
        throw new Error('32F HDR 像素数据不完整');
      }
      return stat.size;
    } finally {
      if (source !== undefined) {
        try {
          fileIo.closeSync(source);
        } catch (_error) {
        }
      }
    }
  }

  private static async copyExact(sourceUri: string, destinationUri: string, expectedBytes: number): Promise<void> {
    let source: fileIo.File | undefined = undefined;
    let destination: fileIo.File | undefined = undefined;
    let ownsEmptyDestination = false;
    try {
      source = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      destination = fileIo.openSync(destinationUri, fileIo.OpenMode.READ_WRITE);
      if (fileIo.statSync(destination.fd).size !== 0) {
        throw new Error('保存目标已有内容，为保护现有文件未写入；请选择新文件名');
      }
      ownsEmptyDestination = true;
      await fileIo.copyFile(source.fd, destination.fd, 0);
      fileIo.fsyncSync(destination.fd);
      if (fileIo.statSync(destination.fd).size !== expectedBytes) {
        throw new Error('32F HDR 复制后字节数不一致');
      }
      WorkflowArtifactDeliveryService.validatePfm(destinationUri, expectedBytes);
    } catch (error) {
      if (ownsEmptyDestination && destination !== undefined) {
        WorkflowArtifactDeliveryService.clearPartialDestination(destination);
      }
      throw error as Error;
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
  }

  private static clearPartialDestination(destination: fileIo.File): void {
    try {
      // 只操作已经确认为空且由本次写入的 FD，不能按 URI 重新打开另一个文件清理。
      fileIo.truncateSync(destination.fd, 0);
      fileIo.fsyncSync(destination.fd);
    } catch (_error) {
    }
  }

  private static pfmName(input: string): string {
    const safe = input.trim().replace(/[\\/:*?"<>|]/g, '-').substring(0, 96);
    const base = safe === '' ? 'Lumen-HDR-32F' : safe;
    return base.toLowerCase().endsWith('.pfm') ? base : `${base}.pfm`;
  }

  private static asciiHeader(bytes: Uint8Array): string {
    let result = '';
    for (let index = 0; index < bytes.length; index += 1) {
      const value = bytes[index];
      if (value === 0) {
        break;
      }
      result += String.fromCharCode(value);
      if (result.split('\n').length >= 4) {
        break;
      }
    }
    return result;
  }
}
