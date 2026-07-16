import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';

const BLANK_LAYER_WIDTH = 900;
const BLANK_LAYER_HEIGHT = 600;

// 空白层不是 UI 占位：创建时立即生成一张透明 PNG，项目恢复与导出都引用这份真实像素资产。
export class BlankLayerService {
  static async createTransparentAsset(context: common.Context): Promise<string> {
    const path = `${context.filesDir}/lumen-blank-${Date.now()}.png`;
    const buffer = new ArrayBuffer(BLANK_LAYER_WIDTH * BLANK_LAYER_HEIGHT * 4);
    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let targetFile: fileIo.File | undefined = undefined;
    try {
      pixelMap = await image.createPixelMap(buffer, {
        size: { width: BLANK_LAYER_WIDTH, height: BLANK_LAYER_HEIGHT },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true,
        alphaType: image.AlphaType.UNPREMUL
      });
      targetFile = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, targetFile.fd, { format: 'image/png', quality: 100 });
      return path;
    } catch (error) {
      const message = (error as Error).message;
      throw new Error(message === '' ? '无法创建透明图层' : `无法创建透明图层：${message}`);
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
    }
  }
}
