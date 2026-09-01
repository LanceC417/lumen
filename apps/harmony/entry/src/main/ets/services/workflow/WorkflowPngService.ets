import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { ImageColorProfileService, WORKFLOW_WIDE_GAMUT_MAX_PIXELS } from '../render/ImageColorProfileService';
import { WorkflowExecutionError, WorkflowExecutionRuntimeService } from './WorkflowExecutionRuntimeService';
import { hasCompleteWorkflowPngEnvelope } from './WorkflowPngIntegrityMath';

/**
 * 工作流整帧 PNG 编码边界：先完整编码到临时文件，校验封套与色彩后原子提交。
 * 失败只清理本次临时产物；恢复路径检查完整封套，绝不凭非空文件跳过渲染。
 */
export class WorkflowPngService {
  static async writePng(path: string, pixels: Uint8Array, width: number, height: number,
    requestedProfile: string): Promise<void> {
    if (pixels.byteLength !== width * height * 4) {
      throw new WorkflowExecutionError('OUTPUT_PIXEL_SIZE_INVALID', '输出像素缓冲区尺寸与画布不一致', false);
    }
    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    const temporaryPath = `${path}.packing-${util.generateRandomUUID()}.part`;
    try {
      const outputProfile = ImageColorProfileService.requireProfile(requestedProfile);
      if (outputProfile !== 'sRGB' && width * height > WORKFLOW_WIDE_GAMUT_MAX_PIXELS) {
        throw new Error(
          `${outputProfile} 工作流 PNG 需要整图色彩转换；当前安全上限为 1200 万像素，` +
          `本次输出为 ${width} × ${height}。请选择 sRGB 或降低输出尺寸。`
        );
      }
      pixelMap = await image.createPixelMap(pixels.buffer, {
        size: { width, height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true,
        alphaType: image.AlphaType.UNPREMUL
      });
      await ImageColorProfileService.convertWorkingSrgbPixelMap(pixelMap, outputProfile);
      target = fileIo.openSync(
        temporaryPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, target.fd, { format: 'image/png', quality: 100 });
      fileIo.fsyncSync(target.fd);
      const stat = fileIo.statSync(target.fd);
      if (stat.size <= 0) {
        throw new Error('编码器写出了空文件');
      }
      fileIo.closeSync(target);
      target = undefined;
      if (!WorkflowPngService.canReuseCompletedPng(temporaryPath, width, height)) {
        throw new Error('PNG 文件未完整写入或尺寸不一致');
      }
      await ImageColorProfileService.verifyEncodedFile(temporaryPath, outputProfile);
      // 崩溃/暂停只会留下 .part；既有完成帧在完整编码与校验前保持不变。
      fileIo.moveFileSync(temporaryPath, path, 0);
    } catch (error) {
      try {
        if (fileIo.accessSync(temporaryPath)) {
          fileIo.unlinkSync(temporaryPath);
        }
      } catch (_cleanupError) {
        // 文件访问本身也可能失败；清理异常不能覆盖最初的编码错误，finally 仍须释放资源。
      }
      const message = (error as Error).message;
      throw new WorkflowExecutionError(
        'OUTPUT_ENCODE_FAILED', `无法写入 PNG 输出${message === '' ? '' : `：${message}`}`, true
      );
    } finally {
      if (packer !== undefined) {
        try {
          await packer.release();
        } catch (_error) {
        }
      }
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  static canReuseCompletedPng(path: string, width: number, height: number): boolean {
    try {
      if (!fileIo.accessSync(path)) return false;
      const size = fileIo.statSync(path).size;
      if (size < 57) return false;
      return hasCompleteWorkflowPngEnvelope(
        WorkflowExecutionRuntimeService.readExactBytes(path, 0, 33),
        WorkflowExecutionRuntimeService.readExactBytes(path, size - 12, 12),
        size, width, height
      );
    } catch (_error) {
      return false;
    }
  }
}
