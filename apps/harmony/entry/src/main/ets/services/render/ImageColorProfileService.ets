import { fileIo } from '@kit.CoreFileKit';
import { colorSpaceManager } from '@kit.ArkGraphics2D';
import { image } from '@kit.ImageKit';
import {
  colorProfileFingerprintsMatch,
  normalizeOutputColorProfile,
  OutputColorProfile,
  systemColorSpaceKey
} from './ColorProfileMath';

// 条带输出原本用于避免同时常驻整张图。宽色域转换必须由 ImageKit 创建完整 PixelMap，
// 因此对这条回退路径采用明确上限，而不是在大图上冒险触发进程退出。
export const WORKFLOW_WIDE_GAMUT_MAX_PIXELS: number = 12_000_000;
// HarmonyOS 文档中的 ColorSpace.CUSTOM。部分设备会用它包装内置 sRGB profile。
const CUSTOM_COLOR_SPACE_NAME: number = 5;

export class ImageColorProfileService {
  static requireProfile(value: string | undefined): OutputColorProfile {
    const profile = normalizeOutputColorProfile(value);
    if (profile === undefined) {
      throw new Error(`不支持的输出色彩空间：${value === undefined ? '未指定' : value}`);
    }
    return profile;
  }

  static manager(profile: OutputColorProfile): colorSpaceManager.ColorSpaceManager {
    const key = systemColorSpaceKey(profile);
    if (key === 'DISPLAY_P3') {
      return colorSpaceManager.create(colorSpaceManager.ColorSpace.DISPLAY_P3);
    }
    if (key === 'ADOBE_RGB_1998') {
      return colorSpaceManager.create(colorSpaceManager.ColorSpace.ADOBE_RGB_1998);
    }
    return colorSpaceManager.create(colorSpaceManager.ColorSpace.SRGB);
  }

  static workingSrgb(): colorSpaceManager.ColorSpaceManager {
    return ImageColorProfileService.manager('sRGB');
  }

  /** M2 唯一合法的宽色域工作 PixelMap profile：Rec.2020 / D65 / scene-linear。 */
  static workingLinearRec2020(): colorSpaceManager.ColorSpaceManager {
    try {
      return colorSpaceManager.create(colorSpaceManager.ColorSpace.LINEAR_BT2020);
    } catch (error) {
      throw new Error(`系统无法创建 LINEAR_BT2020 工作 profile：${(error as Error).message}`);
    }
  }

  static assertLinearRec2020PixelMap(pixelMap: image.PixelMap): void {
    try {
      const actual = pixelMap.getColorSpace().getColorSpaceName();
      if (actual !== colorSpaceManager.ColorSpace.LINEAR_BT2020) {
        throw new Error(`PixelMap 工作色彩空间复检失败：请求 LINEAR_BT2020，系统返回 ${actual}`);
      }
    } catch (error) {
      throw new Error(`PixelMap LINEAR_BT2020 profile 复检失败：${(error as Error).message}`);
    }
  }

  /**
   * 当前 ArkTS 合成缓冲是以 sRGB 数值空间计算的。先显式设置“源为 sRGB”，再调用
   * applyColorSpace 改写像素；setColorSpace(target) 单独使用只会换标签，因此禁止这样做。
   */
  static async convertWorkingSrgbPixelMap(pixelMap: image.PixelMap,
    target: OutputColorProfile): Promise<void> {
    pixelMap.setColorSpace(ImageColorProfileService.workingSrgb());
    if (target !== 'sRGB') {
      await pixelMap.applyColorSpace(ImageColorProfileService.manager(target));
    }
    ImageColorProfileService.assertPixelMapProfile(pixelMap, target);
  }

  static assertPixelMapProfile(pixelMap: image.PixelMap, expected: OutputColorProfile): void {
    const actualManager = pixelMap.getColorSpace();
    const actual = actualManager.getColorSpaceName();
    const expectedSpace = ImageColorProfileService.systemColorSpace(expected);
    if (actual === expectedSpace) {
      return;
    }
    const expectedManager = ImageColorProfileService.workingSrgb();
    const actualWhitePoint = actualManager.getWhitePoint();
    const actualGamma = actualManager.getGamma();
    const expectedWhitePoint = expectedManager.getWhitePoint();
    const expectedGamma = expectedManager.getGamma();
    const compatibleCustomSrgb = expected === 'sRGB' && Number(actual) === CUSTOM_COLOR_SPACE_NAME &&
      colorProfileFingerprintsMatch({
        whitePoint: actualWhitePoint,
        gamma: actualGamma
      }, {
        whitePoint: expectedWhitePoint,
        gamma: expectedGamma
      });
    if (!compatibleCustomSrgb) {
      throw new Error(`PixelMap 色彩空间复检失败：请求 ${expected}，系统返回 ${actual}（白点 ${
        actualWhitePoint.join(',')}/${expectedWhitePoint.join(',')}，Gamma ${actualGamma}/${expectedGamma}）`);
    }
  }

  static async verifyEncodedFile(path: string, expected: OutputColorProfile): Promise<void> {
    let opened: fileIo.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      opened = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      source = image.createImageSource(opened.fd);
      if (source === undefined) {
        throw new Error('系统无法识别编码后的图像');
      }
      pixelMap = await source.createPixelMap({
        desiredSize: { width: 1, height: 1 },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      ImageColorProfileService.assertPixelMapProfile(pixelMap, expected);
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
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
    }
  }

  /** 将已有、带 sRGB profile 的条带 PNG 转为宽色域 PNG，并在替换原文件前复检。 */
  static async convertWorkflowPngInPlace(path: string, target: OutputColorProfile,
    width: number, height: number): Promise<void> {
    if (target === 'sRGB') {
      ImageColorProfileService.verifyPngSrgbChunk(path);
      return;
    }
    const pixelCount = width * height;
    if (!Number.isSafeInteger(pixelCount) || pixelCount <= 0 || pixelCount > WORKFLOW_WIDE_GAMUT_MAX_PIXELS) {
      throw new Error(
        `${target} 工作流 PNG 需要整图色彩转换；当前安全上限为 1200 万像素，` +
        `本次输出为 ${width} × ${height}。请选择 sRGB 或降低输出尺寸。`
      );
    }
    const temporaryPath = `${path}.profile-part`;
    ImageColorProfileService.removeIfPresent(temporaryPath);
    let opened: fileIo.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let targetFile: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      source = image.createImageSource(opened.fd);
      if (source === undefined) {
        throw new Error('系统无法读取待转换的工作流 PNG');
      }
      pixelMap = await source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredColorSpace: ImageColorProfileService.manager(target),
        editable: false
      });
      ImageColorProfileService.assertPixelMapProfile(pixelMap, target);
      packer = image.createImagePacker();
      targetFile = fileIo.openSync(
        temporaryPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      await packer.packToFile(pixelMap, targetFile.fd, {
        format: 'image/png',
        quality: 100,
        needsPackProperties: false
      });
      fileIo.fsyncSync(targetFile.fd);
      fileIo.closeSync(targetFile);
      targetFile = undefined;
      await packer.release();
      packer = undefined;
      await pixelMap.release();
      pixelMap = undefined;
      await source.release();
      source = undefined;
      fileIo.closeSync(opened);
      opened = undefined;
      await ImageColorProfileService.verifyEncodedFile(temporaryPath, target);
      fileIo.moveFileSync(temporaryPath, path, 0);
      await ImageColorProfileService.verifyEncodedFile(path, target);
    } catch (error) {
      ImageColorProfileService.removeIfPresent(temporaryPath);
      throw error as Error;
    } finally {
      if (targetFile !== undefined) {
        try {
          fileIo.closeSync(targetFile);
        } catch (_error) {
        }
      }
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
    }
  }

  private static systemColorSpace(profile: OutputColorProfile): colorSpaceManager.ColorSpace {
    if (profile === 'Display P3') {
      return colorSpaceManager.ColorSpace.DISPLAY_P3;
    }
    if (profile === 'Adobe RGB (1998)') {
      return colorSpaceManager.ColorSpace.ADOBE_RGB_1998;
    }
    return colorSpaceManager.ColorSpace.SRGB;
  }

  /** PNG sRGB chunk 本身就是标准化 profile 声明；不依赖设备解码器是否暴露该属性。 */
  private static verifyPngSrgbChunk(path: string): void {
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const stat = fileIo.statSync(opened.fd);
      const readLength = Math.min(stat.size, 4096);
      const buffer = new ArrayBuffer(readLength);
      const read = fileIo.readSync(opened.fd, buffer, { offset: 0, length: readLength });
      const bytes = new Uint8Array(buffer, 0, read);
      if (bytes.length < 8 || bytes[0] !== 0x89 || bytes[1] !== 0x50 || bytes[2] !== 0x4E ||
        bytes[3] !== 0x47) {
        throw new Error('工作流输出不是有效 PNG');
      }
      let offset = 8;
      while (offset + 12 <= bytes.length) {
        const length = new DataView(bytes.buffer, bytes.byteOffset + offset, 4).getUint32(0, false);
        if (length > bytes.length - offset - 12) {
          break;
        }
        const type = String.fromCharCode(
          bytes[offset + 4], bytes[offset + 5], bytes[offset + 6], bytes[offset + 7]
        );
        if (type === 'sRGB') {
          if (length !== 1 || bytes[offset + 8] > 3) {
            throw new Error('PNG sRGB chunk 内容无效');
          }
          return;
        }
        if (type === 'IDAT') {
          break;
        }
        offset += 12 + length;
      }
      throw new Error('工作流 PNG 未写入 sRGB profile 声明');
    } finally {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_error) {
        }
      }
    }
  }

  private static removeIfPresent(path: string): void {
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (_error) {
    }
  }
}
