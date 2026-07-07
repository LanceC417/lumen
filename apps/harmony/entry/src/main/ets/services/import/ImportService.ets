import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { ImportedAsset, ImportSource } from '../../models/ImportedAsset';

const IMAGE_FILE_SUFFIX_FILTER = '图片与 RAW|jpg,jpeg,png,heif,heic,dng,raw,cr2,cr3,nef,arw,raf,orf,rw2';
const RAW_EXTENSIONS: string[] = ['dng', 'raw', 'cr2', 'cr3', 'nef', 'arw', 'raf', 'orf', 'rw2'];

interface ImportFileStat {
  sizeBytes: number;
  modifiedTimeSeconds: number;
}

export class ImportService {
  static async pickFromPhotoLibrary(): Promise<ImportedAsset | undefined> {
    const selectOptions = new photoAccessHelper.PhotoSelectOptions();
    // 图库入口只验证图片路径；RAW 和相机专业格式保留给文件选择器入口。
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

      return ImportService.createAsset('图库', result.photoUris[0], result.isOriginalPhoto);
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

    return ImportService.createAsset('文件', result[0], false);
  }

  static formatImportError(error: BusinessError | Error): string {
    const businessError = error as BusinessError;
    if (businessError.code !== undefined) {
      return `导入失败：${businessError.code} ${businessError.message}`;
    }
    return `导入失败：${error.message}`;
  }

  private static async createAsset(source: ImportSource, uri: string, isOriginalPhoto: boolean): Promise<ImportedAsset> {
    const fileName = ImportService.parseFileName(uri);
    const extension = ImportService.parseExtension(fileName);
    const statInfo = await ImportService.readStat(uri);

    return {
      source,
      uri,
      fileName,
      extension: extension === '' ? '未知' : extension,
      isRawCandidate: ImportService.isRawExtension(extension),
      sizeText: ImportService.formatSize(statInfo.sizeBytes),
      sizeBytes: statInfo.sizeBytes,
      modifiedTimeText: ImportService.formatModifiedTime(statInfo.modifiedTimeSeconds),
      isOriginalPhoto
    };
  }

  private static async readStat(uri: string): Promise<ImportFileStat> {
    try {
      const stat = await fileIo.stat(uri);
      return {
        sizeBytes: stat.size,
        modifiedTimeSeconds: stat.mtime
      };
    } catch (error) {
      // Picker 返回的 URI 在部分模拟器上可能只能临时访问；失败时仍保留 URI 供门禁验证。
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
      // 部分系统 URI 可能包含非标准转义，解析失败时保留原始 URI，不能中断导入门禁。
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
