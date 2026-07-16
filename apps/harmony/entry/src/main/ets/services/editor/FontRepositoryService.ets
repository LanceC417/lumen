import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { drawing } from '@kit.ArkGraphics2D';
import {
  fontFileExtension,
  isSupportedFontExtension,
  isSupportedFontHeader,
  normalizeFontFamily,
  safeFontFileStem
} from './FontImportMath';

const FONT_DIRECTORY_NAME: string = 'lumen-fonts';
const MAX_FONT_BYTES: number = 64 * 1024 * 1024;

export type FontChoiceSource = 'default' | 'system' | 'imported';

export interface FontChoice {
  id: string;
  label: string;
  family: string;
  uri: string;
  source: FontChoiceSource;
}

export class FontRepositoryService {
  static defaultChoice(): FontChoice {
    return {
      id: 'default:harmonyos-sans',
      label: '系统默认',
      family: 'HarmonyOS Sans',
      uri: '',
      source: 'default'
    };
  }

  static systemChoice(name: string, family: string, uri: string): FontChoice | undefined {
    const normalizedUri = uri.trim();
    const normalizedName = name.trim();
    if (normalizedUri === '' || normalizedName === '') {
      return undefined;
    }
    let normalizedFamily = '';
    try {
      normalizedFamily = normalizeFontFamily(family === '' ? normalizedName : family);
    } catch (_error) {
      return undefined;
    }
    return {
      id: `system:${normalizedName}:${normalizedUri}`,
      label: normalizedFamily,
      family: normalizedFamily,
      uri: normalizedUri,
      source: 'system'
    };
  }

  static async importFont(context: common.Context, sourceUri: string): Promise<FontChoice> {
    const extension = fontFileExtension(sourceUri);
    if (!isSupportedFontExtension(extension)) {
      throw new Error('请选择 TTF 或 OTF 字体文件');
    }
    const directory = `${context.filesDir}/${FONT_DIRECTORY_NAME}`;
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
    const destination = FontRepositoryService.availablePath(
      directory,
      safeFontFileStem(sourceUri),
      extension
    );
    let source: fileIo.File | undefined = undefined;
    let target: fileIo.File | undefined = undefined;
    try {
      source = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      const sourceStat = fileIo.statSync(source.fd);
      if (sourceStat.size < 4) {
        throw new Error('字体文件为空或不完整');
      }
      if (sourceStat.size > MAX_FONT_BYTES) {
        throw new Error('字体文件不能超过 64 MB');
      }
      const headerBuffer = new ArrayBuffer(4);
      if (fileIo.readSync(source.fd, headerBuffer, { offset: 0, length: 4 }) !== 4 ||
        !isSupportedFontHeader(new Uint8Array(headerBuffer))) {
        throw new Error('文件内容不是受支持的 TrueType / OpenType 字体');
      }
      // copyFileSync 接收文件描述符时从当前偏移读取；重新打开以保证从字节 0 开始复制。
      fileIo.closeSync(source);
      source = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      target = fileIo.openSync(
        destination,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      fileIo.copyFileSync(source.fd, target.fd);
      fileIo.fsyncSync(target.fd);
      const copiedStat = fileIo.statSync(target.fd);
      if (copiedStat.size !== sourceStat.size) {
        throw new Error('字体文件没有完整复制到本机');
      }
      fileIo.closeSync(target);
      target = undefined;
      const typeface = drawing.Typeface.makeFromFile(destination);
      const family = normalizeFontFamily(typeface.getFamilyName());
      return {
        id: `imported:${destination}`,
        label: family,
        family,
        uri: destination,
        source: 'imported'
      };
    } catch (error) {
      if (fileIo.accessSync(destination)) {
        try {
          fileIo.unlinkSync(destination);
        } catch (_cleanupError) {
        }
      }
      const message = (error as Error).message;
      throw new Error(message === '' ? '无法导入字体' : `无法导入字体：${message}`);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
      if (source !== undefined) {
        try {
          fileIo.closeSync(source);
        } catch (_error) {
        }
      }
    }
  }

  static validateFontReference(uri: string): string {
    const normalizedUri = uri.trim();
    if (normalizedUri === '' || !fileIo.accessSync(normalizedUri)) {
      throw new Error('所选字体已不可用，请重新选择或导入字体');
    }
    try {
      return normalizeFontFamily(drawing.Typeface.makeFromFile(normalizedUri).getFamilyName());
    } catch (_error) {
      throw new Error('所选字体无法加载，请重新选择 TTF / OTF 字体');
    }
  }

  private static availablePath(directory: string, stem: string, extension: string): string {
    const base = `${directory}/${stem}-${Date.now()}`;
    let candidate = `${base}.${extension}`;
    let suffix = 1;
    while (fileIo.accessSync(candidate)) {
      candidate = `${base}-${suffix}.${extension}`;
      suffix += 1;
    }
    return candidate;
  }
}
