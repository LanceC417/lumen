import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { CanvasExportFormat } from '../../models/CanvasExportContracts';
import { ImportedAsset, ImportSource } from '../../models/ImportedAsset';
import { toUserFacingErrorMessage } from '../UserFacingErrorMath';
import { isSupportedExternalShareUri } from './ExternalImportMath';

const IMAGE_FILE_SUFFIX_FILTER = '图片与 RAW|jpg,jpeg,png,tif,tiff,heif,heic,dng,raw,cr2,cr3,nef,arw,raf,orf,rw2';
const RAW_FILE_SUFFIX_FILTER = '相机 RAW|dng,raw,cr2,cr3,nef,arw,raf,orf,rw2';
const RAW_EXTENSIONS: string[] = ['dng', 'raw', 'cr2', 'cr3', 'nef', 'arw', 'raf', 'orf', 'rw2'];

interface ImportFileStat {
  sizeBytes: number;
  modifiedTimeSeconds: number;
}

interface ImportImageSize {
  width: number;
  height: number;
}

interface ImportImageInfo {
  size: ImportImageSize;
}

interface ImportImageDimensions {
  width: number;
  height: number;
  orientation: number;
}

export class ImportService {
  static async pickFromPhotoLibrary(context: common.Context): Promise<ImportedAsset | undefined> {
    const selectOptions = new photoAccessHelper.PhotoSelectOptions();
    // 图库入口优先普通图片；RAW 与相机 RAW 格式在文件入口处理。
    selectOptions.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    selectOptions.maxSelectNumber = 1;
    selectOptions.maxPhotoSelectNumber = 1;
    selectOptions.isOriginalSupported = true;
    selectOptions.isDestroyedWithNavigation = true;

    try {
      const result: photoAccessHelper.PhotoSelectResult = await new photoAccessHelper.PhotoViewPicker().select(selectOptions);
      if (result.photoUris.length === 0) {
        return undefined;
      }

      return ImportService.createAsset(context, '图库', result.photoUris[0], result.isOriginalPhoto);
    } catch (error) {
      throw new Error(ImportService.formatImportError(error as Error));
    }
  }

  static async pickFromFile(context: common.Context): Promise<ImportedAsset | undefined> {
    const selectOptions = new picker.DocumentSelectOptions();
    // 文件入口是专业 RAW 工作流的入口，先用后缀过滤降低误选概率。
    selectOptions.fileSuffixFilters = [IMAGE_FILE_SUFFIX_FILTER];
    selectOptions.maxSelectNumber = 1;

    const result: Array<string> = await new picker.DocumentViewPicker(context).select(selectOptions);
    if (result.length === 0) {
      return undefined;
    }

    return ImportService.createAsset(context, '文件', result[0], false);
  }

  /** 单张 RAW 专项入口：过滤器与导入后校验同时生效，普通 JPEG/PNG 不会静默降级成另一条流程。 */
  static async pickRawFromFile(context: common.Context): Promise<ImportedAsset | undefined> {
    const selectOptions = new picker.DocumentSelectOptions();
    selectOptions.fileSuffixFilters = [RAW_FILE_SUFFIX_FILTER];
    selectOptions.maxSelectNumber = 1;
    const result: Array<string> = await new picker.DocumentViewPicker(context).select(selectOptions);
    if (result.length === 0) {
      return undefined;
    }
    const fileName = ImportService.parseFileName(result[0]);
    const extension = ImportService.parseExtension(fileName);
    if (!ImportService.isRawExtension(extension)) {
      throw new Error('单张风光 RAW 只接受 DNG、CR2、CR3、NEF、ARW、RAF、ORF、RW2 或 RAW 文件');
    }
    return ImportService.createAsset(context, '文件', result[0], false);
  }

  /**
   * 导入系统分享 Want 已授权的单个 URI。先校验风光图片/RAW 后缀，
   * 再复用与文件 Picker 相同的真实沙箱复制和图片探测链路。
   */
  static async importExternalUri(context: common.Context, uri: string): Promise<ImportedAsset> {
    if (!isSupportedExternalShareUri(uri)) {
      throw new Error('分享内容不是 Lumen 支持的图片或 RAW 文件');
    }
    return ImportService.createAsset(context, '文件', uri, false);
  }

  /**
   * 将已经由 Lumen 写入沙箱的真实输出登记为可编辑素材，不再次复制大文件。
   * 调用方必须传入持久化本地路径；空文件或无法读取尺寸的非图像不会被伪装成成功导入。
   */
  static async createManagedAsset(uri: string, displayName?: string): Promise<ImportedAsset> {
    const statInfo = await ImportService.readStat(uri);
    if (statInfo.sizeBytes <= 0) {
      throw new Error('处理结果不存在或文件为空');
    }
    const fileName = displayName === undefined || displayName.trim() === ''
      ? ImportService.parseFileName(uri)
      : displayName.trim();
    const extension = ImportService.parseExtension(fileName);
    const dimensions = await ImportService.readDimensions(uri);
    if (dimensions.width <= 0 || dimensions.height <= 0) {
      throw new Error('处理结果不是可打开的图像');
    }
    return {
      source: '文件',
      originalUri: uri,
      uri,
      fileName,
      extension: extension === '' ? '未知' : extension,
      isRawCandidate: false,
      sizeText: ImportService.formatSize(statInfo.sizeBytes),
      sizeBytes: statInfo.sizeBytes,
      modifiedTimeText: ImportService.formatModifiedTime(statInfo.modifiedTimeSeconds),
      isOriginalPhoto: false,
      pixelWidth: dimensions.width,
      pixelHeight: dimensions.height
    };
  }

  static async pickJpegExportDestination(context: common.Context, projectName: string): Promise<string | undefined> {
    return ImportService.pickExportDestination(context, projectName, 'JPEG');
  }

  static async pickExportDestination(
    context: common.Context,
    projectName: string,
    format: CanvasExportFormat
  ): Promise<string | undefined> {
    const safeProjectName = projectName.trim().replace(/[\\/:*?"<>|]/g, '-').substring(0, 48) || 'Lumen-照片';
    const timestamp = new Date().toISOString().replace(/[.:]/g, '-').substring(0, 19);
    const saveOptions = new picker.DocumentSaveOptions();
    let extension = 'jpg';
    let suffixChoice = 'JPEG 图片|jpg,jpeg';
    if (format === 'PNG') {
      extension = 'png';
      suffixChoice = 'PNG 图片|png';
    } else if (format === 'TIFF') {
      extension = 'tif';
      suffixChoice = '16-bit TIFF 图片|tif,tiff';
    }
    saveOptions.newFileNames = [`${safeProjectName}-${timestamp}.${extension}`];
    saveOptions.fileSuffixChoices = [suffixChoice];
    const result = await new picker.DocumentViewPicker(context).save(saveOptions);
    return result.length === 0 ? undefined : result[0];
  }

  static async pickBatchExportDestinations(
    context: common.Context,
    requestedNames: string[],
    format: CanvasExportFormat
  ): Promise<string[] | undefined> {
    if (requestedNames.length === 0 || requestedNames.length > 100) {
      throw new Error('批量导出必须选择 1 到 100 个项目');
    }
    const options = new picker.DocumentSaveOptions();
    const extension = format === 'PNG' ? 'png' : format === 'TIFF' ? 'tif' : 'jpg';
    const suffixChoice = format === 'PNG'
      ? 'PNG 图片|png'
      : format === 'TIFF' ? '16-bit TIFF 图片|tif,tiff' : 'JPEG 图片|jpg,jpeg';
    const names: string[] = [];
    for (let index = 0; index < requestedNames.length; index += 1) {
      const safe = requestedNames[index].trim().replace(/[\\/:*?"<>|]/g, '-').substring(0, 48) || 'Lumen-照片';
      names.push(`${safe}-${index + 1}.${extension}`);
    }
    options.newFileNames = names;
    options.fileSuffixChoices = [suffixChoice];
    const result = await new picker.DocumentViewPicker(context).save(options);
    return result.length === 0 ? undefined : result;
  }

  static async pickAdjustmentPresetSource(context: common.Context): Promise<string | undefined> {
    const options = new picker.DocumentSelectOptions();
    options.fileSuffixFilters = ['Lumen 精调预设|lumenpreset,json'];
    options.maxSelectNumber = 1;
    const result = await new picker.DocumentViewPicker(context).select(options);
    return result.length === 0 ? undefined : result[0];
  }

  static async pickAdjustmentPresetDestination(context: common.Context, presetName: string): Promise<string | undefined> {
    const safeName = presetName.trim().replace(/[\\/:*?"<>|]/g, '-').substring(0, 48) || 'Lumen-预设';
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [`${safeName}.lumenpreset`];
    options.fileSuffixChoices = ['Lumen 精调预设|lumenpreset'];
    const result = await new picker.DocumentViewPicker(context).save(options);
    return result.length === 0 ? undefined : result[0];
  }

  static formatImportError(error: BusinessError | Error): string {
    const businessError = error as BusinessError;
    if (businessError.code !== undefined) {
      return '导入失败：无法读取所选文件，请重新选择并确认文件访问权限';
    }
    return `导入失败：${toUserFacingErrorMessage(error.message, '请检查文件是否完整并重试')}`;
  }

  private static async createAsset(context: common.Context, source: ImportSource, uri: string,
    isOriginalPhoto: boolean): Promise<ImportedAsset> {
    const fileName = ImportService.parseFileName(uri);
    const extension = ImportService.parseExtension(fileName);
    const statInfo = await ImportService.readStat(uri);
    const dimensions = await ImportService.readDimensions(uri);
    const localUri = await ImportService.copyIntoLibrary(context, uri, extension);
    const isRawCandidate = ImportService.isRawExtension(extension);
    const displayUri = isRawCandidate
      ? undefined
      : await ImportService.createOrientedDisplayProxy(context, localUri, dimensions);

    return {
      source,
      originalUri: uri,
      uri: localUri,
      displayUri,
      fileName,
      extension: extension === '' ? '未知' : extension,
      isRawCandidate,
      sizeText: ImportService.formatSize(statInfo.sizeBytes),
      sizeBytes: statInfo.sizeBytes,
      modifiedTimeText: ImportService.formatModifiedTime(statInfo.modifiedTimeSeconds),
      isOriginalPhoto,
      pixelWidth: dimensions.width,
      pixelHeight: dimensions.height
    };
  }

  /**
   * 所有普通图片先生成最长边 2048px 的持久化 PNG 再交给 ArkUI Image。这样首帧
   * 不会先异步解码原片/显示传感器方向，随后才切成 EXIF 方向；原片仍完整保留在
   * asset.uri 中用于导出。需要旋转的图片若代理生成失败，导入应明确失败，不能再
   * 静默回退到方向错误的原文件。
   */
  static async createOrientedDisplayProxy(
    context: common.Context,
    uri: string,
    knownDimensions?: ImportImageDimensions
  ): Promise<string | undefined> {
    const descriptor = knownDimensions === undefined ? await ImportService.readDimensions(uri) : knownDimensions;
    if (descriptor.width <= 0 || descriptor.height <= 0) {
      return undefined;
    }
    const longest = Math.max(descriptor.width, descriptor.height);
    const scale = Math.min(1, 2048 / longest);
    const targetWidth = Math.max(1, Math.round(descriptor.width * scale));
    const targetHeight = Math.max(1, Math.round(descriptor.height * scale));
    const swapsAxes = descriptor.orientation >= 5 && descriptor.orientation <= 8;
    const rawTargetWidth = swapsAxes ? targetHeight : targetWidth;
    const rawTargetHeight = swapsAxes ? targetWidth : targetHeight;
    const directory = `${context.filesDir}/lumen-assets`;
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    const path = `${directory}/display-${Date.now()}-${Math.floor(Math.random() * 100000)}.png`;
    let openedFile: fileIo.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    let pixelMap: image.PixelMap | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      openedFile = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      source = image.createImageSource(openedFile.fd);
      pixelMap = await source.createPixelMap({
        desiredSize: { width: rawTargetWidth, height: rawTargetHeight },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true
      });
      await ImportService.applyImageOrientation(pixelMap, descriptor.orientation);
      const info = await pixelMap.getImageInfo();
      if (info.size.width !== targetWidth || info.size.height !== targetHeight) {
        throw new Error('方向复位后的预览尺寸不一致');
      }
      target = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, target.fd, { format: 'image/png', quality: 100 });
      fileIo.fsyncSync(target.fd);
      if (fileIo.statSync(path).size <= 0) {
        throw new Error('方向预览文件为空');
      }
      return path;
    } catch (error) {
      if (fileIo.accessSync(path)) {
        try {
          fileIo.unlinkSync(path);
        } catch (_cleanupError) {
        }
      }
      throw new Error(`无法生成方向正确的 Pad 预览：${(error as Error).message}`);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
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
      if (openedFile !== undefined) {
        try {
          fileIo.closeSync(openedFile);
        } catch (_error) {
        }
      }
    }
  }

  /** 把缓存中的 RAW 中性预览复制进项目素材目录，避免缓存清理后项目封面/编辑画面失效。 */
  static async persistDisplayPreview(context: common.Context, sourceUri: string): Promise<string> {
    const path = await ImportService.copyIntoLibrary(context, sourceUri, 'png');
    const stat = await ImportService.readStat(path);
    if (stat.sizeBytes <= 0) {
      throw new Error('RAW 显示预览保存失败');
    }
    return path;
  }

  private static async copyIntoLibrary(context: common.Context, sourceUri: string, extension: string): Promise<string> {
    const directory = `${context.filesDir}/lumen-assets`;
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    const safeExtension = extension === '' ? 'bin' : extension;
    let destination = `${directory}/asset-${Date.now()}.${safeExtension}`;
    let suffix = 1;
    while (fileIo.accessSync(destination)) {
      destination = `${directory}/asset-${Date.now()}-${suffix}.${safeExtension}`;
      suffix += 1;
    }

    let openedFile: fileIo.File | undefined = undefined;
    try {
      openedFile = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      await fileIo.copyFile(openedFile.fd, destination, 0);
      const copiedStat = await fileIo.stat(destination);
      if (copiedStat.size <= 0) {
        throw new Error('复制后的素材为空');
      }
      return destination;
    } catch (error) {
      if (fileIo.accessSync(destination)) {
        try {
          fileIo.unlinkSync(destination);
        } catch (_cleanupError) {
        }
      }
      const message = (error as Error).message;
      throw new Error(message === '' ? '无法保存所选素材' : `无法保存所选素材：${message}`);
    } finally {
      if (openedFile !== undefined) {
        try {
          fileIo.closeSync(openedFile);
        } catch (_error) {
        }
      }
    }
  }

  private static async readDimensions(uri: string): Promise<ImportImageDimensions> {
    let openedFile: fileIo.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    try {
      try {
        openedFile = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
        source = image.createImageSource(openedFile.fd);
      } catch (_error) {
        source = image.createImageSource(uri);
      }
      if (source === undefined) {
        return { width: 0, height: 0, orientation: 1 };
      }
      const info = await source.getImageInfo(0) as ImportImageInfo;
      const orientation = await ImportService.readImageOrientation(source);
      const swapsAxes = orientation >= 5 && orientation <= 8;
      return {
        width: Math.max(0, swapsAxes ? info.size.height : info.size.width),
        height: Math.max(0, swapsAxes ? info.size.width : info.size.height),
        orientation
      };
    } catch (_error) {
      return { width: 0, height: 0, orientation: 1 };
    } finally {
      if (source !== undefined) {
        try {
          await source.release();
        } catch (_error) {
        }
      }
      if (openedFile !== undefined) {
        try {
          fileIo.closeSync(openedFile);
        } catch (_error) {
        }
      }
    }
  }

  private static async readImageOrientation(source: image.ImageSource): Promise<number> {
    try {
      const value = (await source.getImageProperty(image.PropertyKey.ORIENTATION)).trim().toLowerCase();
      if (value === '2' || value.indexOf('top-right') >= 0) {
        return 2;
      }
      if (value === '3' || value.indexOf('bottom-right') >= 0) {
        return 3;
      }
      if (value === '4' || value.indexOf('bottom-left') >= 0) {
        return 4;
      }
      if (value === '5' || value.indexOf('left-top') >= 0) {
        return 5;
      }
      if (value === '6' || value.indexOf('right-top') >= 0) {
        return 6;
      }
      if (value === '7' || value.indexOf('right-bottom') >= 0) {
        return 7;
      }
      if (value === '8' || value.indexOf('left-bottom') >= 0) {
        return 8;
      }
      return 1;
    } catch (_error) {
      return 1;
    }
  }

  private static async applyImageOrientation(pixelMap: image.PixelMap, orientation: number): Promise<void> {
    if (orientation === 2) {
      await pixelMap.flip(true, false);
    } else if (orientation === 3) {
      await pixelMap.rotate(180);
    } else if (orientation === 4) {
      await pixelMap.flip(false, true);
    } else if (orientation === 5) {
      await pixelMap.flip(true, false);
      await pixelMap.rotate(270);
    } else if (orientation === 6) {
      await pixelMap.rotate(90);
    } else if (orientation === 7) {
      await pixelMap.flip(true, false);
      await pixelMap.rotate(90);
    } else if (orientation === 8) {
      await pixelMap.rotate(270);
    }
  }

  private static async readStat(uri: string): Promise<ImportFileStat> {
    try {
      const stat = await fileIo.stat(uri);
      return {
        sizeBytes: stat.size,
        modifiedTimeSeconds: stat.mtime
      };
    } catch (error) {
      // Picker 返回的 URI 在部分运行环境只能临时访问；失败时仍保留 URI 供后续恢复尝试。
      return {
        sizeBytes: 0,
        modifiedTimeSeconds: 0
      };
    }
  }

  private static parseFileName(uri: string): string {
    const normalizedUri = ImportService.decodeUri(uri);
    const segments = normalizedUri.split('/');
    const fileName = segments[segments.length - 1];
    return fileName === '' ? '未命名文件' : fileName;
  }

  private static decodeUri(uri: string): string {
    try {
      return decodeURIComponent(uri);
    } catch (error) {
      // 部分系统 URI 可能包含非标准转义，解析失败时保留原始 URI，避免中断导入流程。
      return uri;
    }
  }

  private static parseExtension(fileName: string): string {
    const lastDotIndex = fileName.lastIndexOf('.');
    if (lastDotIndex < 0 || lastDotIndex === fileName.length - 1) {
      return '';
    }
    return fileName.substring(lastDotIndex + 1).toLowerCase();
  }

  private static isRawExtension(extension: string): boolean {
    return RAW_EXTENSIONS.indexOf(extension.toLowerCase()) >= 0;
  }

  private static formatSize(sizeBytes: number): string {
    if (sizeBytes <= 0) {
      return '暂未读取';
    }
    if (sizeBytes < 1024 * 1024) {
      return `${(sizeBytes / 1024).toFixed(1)} KB`;
    }
    return `${(sizeBytes / 1024 / 1024).toFixed(1)} MB`;
  }

  private static formatModifiedTime(modifiedTimeSeconds: number): string {
    if (modifiedTimeSeconds <= 0) {
      return '暂未读取';
    }
    return new Date(modifiedTimeSeconds * 1000).toLocaleString();
  }
}
