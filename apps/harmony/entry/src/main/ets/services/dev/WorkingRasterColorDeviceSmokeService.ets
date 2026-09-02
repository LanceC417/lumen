import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  createRec2020LinearTiffFixture,
  verifyRec2020LinearToSrgbFixture,
  WorkingRasterColorDeviceEvidence
} from './WorkingRasterColorDeviceFixtureMath';
import { WorkflowExecutionRuntimeService } from '../workflow/WorkflowExecutionRuntimeService';
import {
  WorkingRasterDecodeOptions,
  WorkingRasterDecodeResult,
  WorkingRasterImageService
} from '../render/WorkingRasterImageService';

/** Debug 真机证据：用生产 sRGB 解码边界区分真实像素转换与只换标签。 */
export class WorkingRasterColorDeviceSmokeService {
  static async run(directory: string): Promise<WorkingRasterColorDeviceEvidence> {
    const path = `${directory}/rec2020-linear-libraw-fixture.tif`;
    const fixtureBytes = createRec2020LinearTiffFixture();
    let opened: fileIo.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    let converted: WorkingRasterDecodeResult | undefined = undefined;
    let primaryError: Error | undefined = undefined;
    try {
      WorkingRasterColorDeviceSmokeService.writeFixture(path, fixtureBytes);
      opened = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      source = image.createImageSource(opened.fd);
      if (source === undefined) throw new Error('设备无法打开 Rec.2020 线性 TIFF 夹具');
      const options = new WorkingRasterDecodeOptions();
      options.editable = false;
      converted = await WorkingRasterImageService.decodeSrgbRgba8888(source, options);
      const buffer = new ArrayBuffer(converted.width * converted.height * 4);
      await converted.pixelMap.readPixelsToBuffer(buffer);
      const storedBytes = WorkflowExecutionRuntimeService.readExactBytes(path, 0, fixtureBytes.length);
      return verifyRec2020LinearToSrgbFixture(
        new Uint8Array(buffer), converted.width, converted.height,
        WorkingRasterColorDeviceSmokeService.equalBytes(fixtureBytes, storedBytes)
      );
    } catch (error) {
      primaryError = error as Error;
      throw primaryError;
    } finally {
      if (converted !== undefined) {
        try {
          await converted.pixelMap.release();
        } catch (_error) {
        }
      }
      if (source !== undefined) {
        try {
          await source.release();
        } catch (_error) {
        }
      }
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_error) {
        }
      }
      try {
        if (fileIo.accessSync(path)) fileIo.unlinkSync(path);
      } catch (cleanupError) {
        if (primaryError === undefined) throw cleanupError as Error;
      }
    }
  }

  /** 供设备烟测复用同一确定性 TIFF 写入边界，调用方仍负责删除自己的文件。 */
  static writeFixture(path: string, bytes: Uint8Array): void {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      WorkflowExecutionRuntimeService.writeAllBytes(file.fd, bytes);
      fileIo.fsyncSync(file.fd);
    } catch (error) {
      throw error as Error;
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_error) {
        }
      }
    }
  }

  private static equalBytes(left: Uint8Array, right: Uint8Array): boolean {
    if (left.length !== right.length) return false;
    for (let index = 0; index < left.length; index += 1) {
      if (left[index] !== right[index]) return false;
    }
    return true;
  }
}
