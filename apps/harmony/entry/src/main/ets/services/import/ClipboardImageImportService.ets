import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  ClipboardImageAvailability,
  ClipboardImageImportError,
  ClipboardImageImportErrorCode
} from '../../models/ClipboardImageImportContracts';
import { ImportedAsset } from '../../models/ImportedAsset';
import { ImportService } from './ImportService';
import { CLIPBOARD_RENDERED_IMAGE_EXTENSIONS } from './ClipboardImageFormatPolicy';
import { isRawCandidateExtension, RAW_DNG_MIME_TYPES, rawReleaseReady } from '../raw/RawFormatPolicy';

const READ_PASTEBOARD_PERMISSION: Permissions = 'ohos.permission.READ_PASTEBOARD';
const ASSET_DIRECTORY_NAME: string = 'lumen-assets';
const URI_MIME_TYPES: string[] = [pasteboard.MIMETYPE_TEXT_URI];

interface ClipboardEncodedImageProbe {
  width: number;
  height: number;
  mimeType: string;
}

/**
 * 将系统剪贴板中的第一张本地图片持久化为 Lumen 素材。
 *
 * PixelMap 会编码为真实 PNG；URI 图片会先用 ImageKit 验证，再把原始编码字节复制
 * 到应用沙箱。两条路径都会重新打开落盘文件并检查尺寸及非空 stat 后才返回素材。
 */
export class ClipboardImageImportService {
  /**
   * 只检查是否存在可候选的本地图片类型，不读取负载，也不会触发授权弹窗。
   */
  static async inspect(): Promise<ClipboardImageAvailability> {
    const systemPasteboard = pasteboard.getSystemPasteboard();
    try {
      const hasData = await systemPasteboard.hasData();
      if (!hasData) {
        return { state: 'EMPTY', hasPixelMap: false, hasImageUri: false };
      }
      const hasPixelMap = systemPasteboard.hasDataType(pasteboard.MIMETYPE_PIXELMAP);
      const hasImageUri = ClipboardImageImportService.hasAnyUriType(systemPasteboard);
      if (systemPasteboard.hasRemoteData()) {
        return { state: 'REMOTE_DATA', hasPixelMap, hasImageUri };
      }
      return {
        state: hasPixelMap || hasImageUri ? 'LOCAL_IMAGE' : 'NOT_IMAGE',
        hasPixelMap,
        hasImageUri
      };
    } catch (error) {
      throw ClipboardImageImportService.wrapError(
        'READ_FAILED',
        '无法检查系统剪贴板',
        error as Error
      );
    }
  }

  /**
   * 从一次明确的用户粘贴操作中导入第一张图片。
   *
   * 调用方应传 UIAbilityContext，以便系统在确有图片时展示剪贴板读取授权。
   */
  static async importFirstImage(context: common.UIAbilityContext): Promise<ImportedAsset> {
    return ClipboardImageImportService.importAuthorizedImage(context, false);
  }

  /**
   * 由 ArkUI PasteButton 点击成功后调用。安全组件已经为本次剪贴板内容授予临时访问，
   * 此路径不得再次弹出长期 READ_PASTEBOARD 授权，避免一次粘贴出现两次权限交互。
   */
  static async importFirstImageWithTemporaryAuthorization(
    context: common.UIAbilityContext
  ): Promise<ImportedAsset> {
    return ClipboardImageImportService.importAuthorizedImage(context, true);
  }

  private static async importAuthorizedImage(context: common.UIAbilityContext,
    temporarilyAuthorized: boolean): Promise<ImportedAsset> {
    const availability = await ClipboardImageImportService.inspect();
    if (availability.state === 'EMPTY') {
      throw new ClipboardImageImportError('EMPTY_CLIPBOARD', '剪贴板为空');
    }
    if (availability.state === 'REMOTE_DATA') {
      throw new ClipboardImageImportError('REMOTE_DATA', '暂不支持直接读取其他设备的剪贴板图片，请先保存到本机');
    }
    if (availability.state === 'NOT_IMAGE') {
      throw new ClipboardImageImportError('NO_IMAGE', '剪贴板中没有可导入的图片');
    }

    if (!temporarilyAuthorized) {
      await ClipboardImageImportService.ensureReadPermission(context);
    }
    const systemPasteboard = pasteboard.getSystemPasteboard();
    try {
      if (systemPasteboard.hasRemoteData()) {
        throw new ClipboardImageImportError(
          'REMOTE_DATA',
          '暂不支持直接读取其他设备的剪贴板图片，请先保存到本机'
        );
      }
      const data = await systemPasteboard.getData();
      if (data.getRecordCount() <= 0) {
        throw new ClipboardImageImportError('EMPTY_CLIPBOARD', '剪贴板内容已变化，请重新复制图片');
      }

      const pixelMap = await ClipboardImageImportService.findFirstPixelMap(data);
      if (pixelMap !== undefined) {
        try {
          return await ClipboardImageImportService.persistPixelMap(context, pixelMap);
        } finally {
          try {
            await pixelMap.release();
          } catch (_error) {
          }
        }
      }

      const uri = await ClipboardImageImportService.findFirstImageUri(data);
      if (uri !== undefined) {
        return await ClipboardImageImportService.persistUriImage(context, uri);
      }
      throw new ClipboardImageImportError('NO_IMAGE', '剪贴板中没有可读取的图片记录');
    } catch (error) {
      if (error instanceof ClipboardImageImportError) {
        throw error;
      }
      const systemCode = ClipboardImageImportService.readSystemCode(error as Error);
      if (systemCode === 201) {
        throw new ClipboardImageImportError('PERMISSION_DENIED', '没有系统剪贴板读取权限', systemCode);
      }
      throw ClipboardImageImportService.wrapError('READ_FAILED', '读取剪贴板图片失败', error as Error);
    }
  }

  private static hasAnyUriType(systemPasteboard: pasteboard.SystemPasteboard): boolean {
    for (let index = 0; index < URI_MIME_TYPES.length; index += 1) {
      if (systemPasteboard.hasDataType(URI_MIME_TYPES[index])) {
        return true;
      }
    }
    return false;
  }

  private static async ensureReadPermission(context: common.UIAbilityContext): Promise<void> {
    try {
      const result = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(
        context,
        [READ_PASTEBOARD_PERMISSION]
      );
      if (result.authResults.length === 0 || result.authResults[0] !== 0) {
        throw new ClipboardImageImportError('PERMISSION_DENIED', '已取消或拒绝读取系统剪贴板');
      }
    } catch (error) {
      if (error instanceof ClipboardImageImportError) {
        throw error;
      }
      const systemCode = ClipboardImageImportService.readSystemCode(error as Error);
      throw new ClipboardImageImportError(
        'PERMISSION_DENIED',
        '无法取得系统剪贴板读取权限，请在系统设置中允许后重试',
        systemCode
      );
    }
  }

  private static async findFirstPixelMap(data: pasteboard.PasteData): Promise<image.PixelMap | undefined> {
    for (let index = 0; index < data.getRecordCount(); index += 1) {
      const record = data.getRecord(index);
      const validTypes = record.getValidTypes([pasteboard.MIMETYPE_PIXELMAP]);
      if (validTypes.indexOf(pasteboard.MIMETYPE_PIXELMAP) < 0) {
        continue;
      }
      const value = await record.getData(pasteboard.MIMETYPE_PIXELMAP);
      return value as image.PixelMap;
    }
    return undefined;
  }

  private static async findFirstImageUri(data: pasteboard.PasteData): Promise<string | undefined> {
    for (let index = 0; index < data.getRecordCount(); index += 1) {
      const record = data.getRecord(index);
      const validTypes = record.getValidTypes(URI_MIME_TYPES);
      if (validTypes.length === 0) {
        continue;
      }
      const value = await record.getData(validTypes[0]);
      if (typeof value !== 'string' || value.trim() === '') {
        continue;
      }
      return value.trim();
    }
    return undefined;
  }

  private static async persistPixelMap(context: common.Context, pixelMap: image.PixelMap): Promise<ImportedAsset> {
    let info: image.ImageInfo;
    try {
      info = await pixelMap.getImageInfo();
    } catch (error) {
      throw ClipboardImageImportService.wrapError('INVALID_IMAGE', '剪贴板像素图无效', error as Error);
    }
    if (info.size.width <= 0 || info.size.height <= 0) {
      throw new ClipboardImageImportError('INVALID_IMAGE', '剪贴板像素图尺寸无效');
    }

    const directory = ClipboardImageImportService.ensureAssetDirectory(context);
    const path = ClipboardImageImportService.createAvailablePath(directory, 'clipboard', 'png');
    let target: fileIo.File | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    try {
      target = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, target.fd, { format: 'image/png', quality: 100 });
      fileIo.fsyncSync(target.fd);
    } catch (error) {
      ClipboardImageImportService.removeIfExists(path);
      throw ClipboardImageImportService.wrapError('PERSIST_FAILED', '无法保存剪贴板像素图', error as Error);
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
    }

    try {
      const verified = await ClipboardImageImportService.verifyPersistedImage(path);
      return ClipboardImageImportService.toImportedAsset(
        path,
        ClipboardImageImportService.createDisplayName('png'),
        'png',
        verified,
        undefined
      );
    } catch (error) {
      ClipboardImageImportService.removeIfExists(path);
      if (error instanceof ClipboardImageImportError) {
        throw error;
      }
      throw ClipboardImageImportService.wrapError('PERSIST_FAILED', '保存后的剪贴板图片校验失败', error as Error);
    }
  }

  private static async persistUriImage(context: common.Context, uri: string): Promise<ImportedAsset> {
    if (ClipboardImageImportService.isRemoteUri(uri)) {
      throw new ClipboardImageImportError('REMOTE_DATA', '剪贴板图片指向网络地址，请先保存到本机');
    }

    let sourceFile: fileIo.File | undefined = undefined;
    let originalProbe: ClipboardEncodedImageProbe;
    try {
      sourceFile = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const sourceStat = fileIo.statSync(sourceFile.fd);
      if (sourceStat.size <= 0) {
        throw new ClipboardImageImportError('INVALID_IMAGE', '剪贴板图片文件为空');
      }
      originalProbe = await ClipboardImageImportService.probeEncodedImage(sourceFile.fd);
    } catch (error) {
      if (error instanceof ClipboardImageImportError) {
        throw error;
      }
      throw ClipboardImageImportService.wrapError('READ_FAILED', '无法读取剪贴板图片文件', error as Error);
    } finally {
      if (sourceFile !== undefined) {
        try {
          fileIo.closeSync(sourceFile);
        } catch (_error) {
        }
      }
    }

    const originalName = ClipboardImageImportService.parseFileName(uri);
    const originalExtension = ClipboardImageImportService.parseExtension(originalName);
    const extension = ClipboardImageImportService.resolveExtension(originalExtension, originalProbe.mimeType);
    const directory = ClipboardImageImportService.ensureAssetDirectory(context);
    const path = ClipboardImageImportService.createAvailablePath(directory, 'clipboard', extension);
    let copySource: fileIo.File | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      copySource = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      target = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      await fileIo.copyFile(copySource.fd, target.fd, 0);
      fileIo.fsyncSync(target.fd);
    } catch (error) {
      ClipboardImageImportService.removeIfExists(path);
      throw ClipboardImageImportService.wrapError('PERSIST_FAILED', '无法把剪贴板图片保存到素材库', error as Error);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
      if (copySource !== undefined) {
        try {
          fileIo.closeSync(copySource);
        } catch (_error) {
        }
      }
    }

    try {
      const verified = await ClipboardImageImportService.verifyPersistedImage(path);
      if (verified.width !== originalProbe.width || verified.height !== originalProbe.height) {
        throw new ClipboardImageImportError('PERSIST_FAILED', '保存后的剪贴板图片尺寸校验不一致');
      }
      const displayName = originalName === '' || originalName === '未命名图片'
        ? ClipboardImageImportService.createDisplayName(extension)
        : originalName;
      const asset = ClipboardImageImportService.toImportedAsset(path, displayName, extension, verified, uri);
      if (!asset.isRawCandidate) {
        asset.displayUri = await ImportService.createOrientedDisplayProxy(context, path);
      }
      return asset;
    } catch (error) {
      ClipboardImageImportService.removeIfExists(path);
      if (error instanceof ClipboardImageImportError) {
        throw error;
      }
      throw ClipboardImageImportService.wrapError('PERSIST_FAILED', '保存后的剪贴板图片校验失败', error as Error);
    }
  }

  private static async verifyPersistedImage(path: string): Promise<ClipboardEncodedImageProbe> {
    const stat = fileIo.statSync(path);
    if (stat.size <= 0) {
      throw new ClipboardImageImportError('PERSIST_FAILED', '保存后的剪贴板图片为空');
    }
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      return await ClipboardImageImportService.probeEncodedImage(file.fd);
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_error) {
        }
      }
    }
  }

  private static async probeEncodedImage(fd: number): Promise<ClipboardEncodedImageProbe> {
    let source: image.ImageSource | undefined = undefined;
    try {
      source = image.createImageSource(fd);
      const info = await source.getImageInfo(0);
      const orientation = await ClipboardImageImportService.readOrientation(source);
      const swapsAxes = orientation >= 5 && orientation <= 8;
      const width = swapsAxes ? info.size.height : info.size.width;
      const height = swapsAxes ? info.size.width : info.size.height;
      if (width <= 0 || height <= 0) {
        throw new ClipboardImageImportError('INVALID_IMAGE', '图片尺寸无效');
      }
      return { width, height, mimeType: info.mimeType === undefined ? '' : info.mimeType.toLowerCase() };
    } catch (error) {
      if (error instanceof ClipboardImageImportError) {
        throw error;
      }
      throw ClipboardImageImportService.wrapError('INVALID_IMAGE', '剪贴板 URI 不是可解码的图片', error as Error);
    } finally {
      if (source !== undefined) {
        try {
          await source.release();
        } catch (_error) {
        }
      }
    }
  }

  private static async readOrientation(source: image.ImageSource): Promise<number> {
    try {
      const value = (await source.getImageProperty(image.PropertyKey.ORIENTATION)).trim().toLowerCase();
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

  private static toImportedAsset(path: string, fileName: string, extension: string,
    probe: ClipboardEncodedImageProbe, originalUri?: string): ImportedAsset {
    const stat = fileIo.statSync(path);
    if (stat.size <= 0) {
      throw new ClipboardImageImportError('PERSIST_FAILED', '剪贴板图片没有完整写入素材库');
    }
    return {
      source: '文件',
      originalUri,
      uri: path,
      fileName,
      extension,
      isRawCandidate: isRawCandidateExtension(extension),
      sizeText: ClipboardImageImportService.formatSize(stat.size),
      sizeBytes: stat.size,
      modifiedTimeText: ClipboardImageImportService.formatModifiedTime(stat.mtime),
      isOriginalPhoto: false,
      pixelWidth: probe.width,
      pixelHeight: probe.height
    };
  }

  private static ensureAssetDirectory(context: common.Context): string {
    const directory = `${context.filesDir}/${ASSET_DIRECTORY_NAME}`;
    try {
      if (!fileIo.accessSync(directory)) {
        fileIo.mkdirSync(directory);
      }
      return directory;
    } catch (error) {
      throw ClipboardImageImportService.wrapError('PERSIST_FAILED', '无法创建 Lumen 素材目录', error as Error);
    }
  }

  private static createAvailablePath(directory: string, prefix: string, extension: string): string {
    const base = `${directory}/${prefix}-${Date.now()}`;
    let path = `${base}.${extension}`;
    let suffix = 1;
    while (fileIo.accessSync(path)) {
      path = `${base}-${suffix}.${extension}`;
      suffix += 1;
    }
    return path;
  }

  private static resolveExtension(extension: string, mimeType: string): string {
    const normalized = extension.toLowerCase();
    const mapped = ClipboardImageImportService.extensionForMime(mimeType.trim().toLowerCase());
    // MIME 可能比文件名更可靠：无后缀或误命名为 jpg 的 DNG 也必须在复制前失败关闭。
    if (isRawCandidateExtension(normalized) || isRawCandidateExtension(mapped)) {
      if (!rawReleaseReady()) {
        throw new ClipboardImageImportError(
          'INVALID_IMAGE',
          '此版本不支持 RAW 原片，请先显影为 JPEG 或 PNG 后打开。'
        );
      }
      return isRawCandidateExtension(normalized) ? normalized : mapped;
    }
    if (ClipboardImageImportService.isSafeExtension(normalized) &&
      CLIPBOARD_RENDERED_IMAGE_EXTENSIONS.indexOf(normalized) >= 0) {
      return normalized === 'jpeg' ? 'jpg' : normalized;
    }
    return mapped === '' ? 'img' : mapped;
  }

  private static extensionForMime(mimeType: string): string {
    if (mimeType === 'image/jpeg' || mimeType === 'image/jpg') {
      return 'jpg';
    }
    if (mimeType === 'image/png') {
      return 'png';
    }
    if (mimeType === 'image/heif' || mimeType === 'image/heic') {
      return 'heif';
    }
    if (mimeType === 'image/tiff' || mimeType === 'image/tif') {
      return 'tif';
    }
    if (mimeType === 'image/webp') {
      return 'webp';
    }
    if (mimeType === 'image/gif') {
      return 'gif';
    }
    if (mimeType === 'image/bmp') {
      return 'bmp';
    }
    if (RAW_DNG_MIME_TYPES.indexOf(mimeType) >= 0) {
      return 'dng';
    }
    return '';
  }

  private static isSafeExtension(extension: string): boolean {
    if (extension === '' || extension.length > 10) {
      return false;
    }
    for (let index = 0; index < extension.length; index += 1) {
      const code = extension.charCodeAt(index);
      const isDigit = code >= 48 && code <= 57;
      const isLowercase = code >= 97 && code <= 122;
      if (!isDigit && !isLowercase) {
        return false;
      }
    }
    return true;
  }

  private static parseFileName(uri: string): string {
    const cleanUri = uri.split('#')[0].split('?')[0];
    let decoded = cleanUri;
    try {
      decoded = decodeURIComponent(cleanUri);
    } catch (_error) {
    }
    const segments = decoded.split('/');
    const candidate = segments[segments.length - 1].trim();
    return candidate === '' ? '未命名图片' : candidate;
  }

  private static parseExtension(fileName: string): string {
    const dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot === fileName.length - 1) {
      return '';
    }
    return fileName.substring(dot + 1).toLowerCase();
  }

  private static createDisplayName(extension: string): string {
    const now = new Date();
    const date = `${now.getFullYear()}${ClipboardImageImportService.pad2(now.getMonth() + 1)}` +
      `${ClipboardImageImportService.pad2(now.getDate())}`;
    const time = `${ClipboardImageImportService.pad2(now.getHours())}${ClipboardImageImportService.pad2(now.getMinutes())}` +
      `${ClipboardImageImportService.pad2(now.getSeconds())}`;
    return `剪贴板图片-${date}-${time}.${extension}`;
  }

  private static pad2(value: number): string {
    return value < 10 ? `0${value}` : `${value}`;
  }

  private static isRemoteUri(uri: string): boolean {
    const lower = uri.trim().toLowerCase();
    return lower.startsWith('http://') || lower.startsWith('https://') || lower.startsWith('ftp://') ||
      lower.startsWith('smb://');
  }

  private static formatSize(sizeBytes: number): string {
    if (sizeBytes < 1024) {
      return `${sizeBytes} B`;
    }
    if (sizeBytes < 1024 * 1024) {
      return `${(sizeBytes / 1024).toFixed(1)} KB`;
    }
    return `${(sizeBytes / 1024 / 1024).toFixed(1)} MB`;
  }

  private static formatModifiedTime(modifiedTimeSeconds: number): string {
    if (modifiedTimeSeconds <= 0) {
      return '刚刚';
    }
    return new Date(modifiedTimeSeconds * 1000).toLocaleString();
  }

  private static removeIfExists(path: string): void {
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (_error) {
    }
  }

  private static readSystemCode(error: Error): number | undefined {
    const businessError = error as BusinessError;
    return businessError.code;
  }

  private static wrapError(code: ClipboardImageImportErrorCode, message: string,
    error: Error): ClipboardImageImportError {
    const systemCode = ClipboardImageImportService.readSystemCode(error);
    return new ClipboardImageImportError(code, message, systemCode);
  }
}
