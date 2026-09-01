import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  CubeLutDescriptor,
  CubeLutDocument,
  CubeLutImportResult,
  LayerLutSettings,
  LUMEN_CUBE_LUT_KIND,
  LUMEN_CUBE_LUT_SCHEMA_VERSION
} from '../../models/CubeLut';
import {
  assertValidCubeLutData,
  cubeLutFingerprint,
  CubeLutMathData,
  parseCubeLut
} from '../render/CubeLutMath';

const LUT_DIRECTORY_NAME: string = 'lumen-luts';
const LUT_FILE_SUFFIX: string = '.lumen-lut.json';
const MAX_CUBE_SOURCE_BYTES: number = 32 * 1024 * 1024;
const MAX_NORMALIZED_BYTES: number = 64 * 1024 * 1024;

interface BuiltInCubeLutSpec {
  id: string;
  name: string;
  style: string;
}

const BUILT_IN_CUBE_LUTS: BuiltInCubeLutSpec[] = [
  { id: 'builtin-landscape-natural-v1', name: 'Lumen · 自然风光', style: 'natural' },
  { id: 'builtin-golden-hour-v1', name: 'Lumen · 金色时刻', style: 'golden-hour' },
  { id: 'builtin-blue-hour-v1', name: 'Lumen · 蓝调时刻', style: 'blue-hour' }
];

/** 真实 .cube 导入与本地库：源文件只读，校验后写入不可变的规范化 LUT 文档。 */
export class CubeLutRepositoryService {
  static importFromUri(
    context: common.Context,
    sourceUri: string,
    sourceFileName: string,
    name: string,
    declaredColorSpace: string = 'sRGB'
  ): CubeLutImportResult {
    if (sourceUri.trim() === '') {
      throw new Error('没有选择 LUT 文件');
    }
    const normalizedFileName = CubeLutRepositoryService.normalizeSourceFileName(sourceFileName, sourceUri);
    if (!normalizedFileName.toLowerCase().endsWith('.cube')) {
      throw new Error('仅支持 .cube 格式的 3D LUT');
    }
    CubeLutRepositoryService.assertSupportedColorSpace(declaredColorSpace);
    const text = CubeLutRepositoryService.readSourceText(sourceUri);
    const parsed = parseCubeLut(text);
    if (parsed.colorSpaceHint !== '') {
      CubeLutRepositoryService.assertSupportedColorSpace(parsed.colorSpaceHint);
    }
    const fingerprint = cubeLutFingerprint(parsed);
    const existing = CubeLutRepositoryService.findByFingerprint(context, fingerprint);
    if (existing !== undefined) {
      return {
        descriptor: existing,
        layerSettings: CubeLutRepositoryService.toLayerSettings(existing, 1),
        reusedExisting: true
      };
    }

    const now = new Date().toISOString();
    const id = CubeLutRepositoryService.createAvailableId(context);
    const path = CubeLutRepositoryService.pathForId(context, id);
    const document: CubeLutDocument = {
      kind: LUMEN_CUBE_LUT_KIND,
      schemaVersion: LUMEN_CUBE_LUT_SCHEMA_VERSION,
      id,
      name: CubeLutRepositoryService.normalizeName(name, parsed.title, normalizedFileName),
      title: parsed.title,
      sourceFileName: normalizedFileName,
      createdAt: now,
      updatedAt: now,
      size: parsed.size,
      domainMinimum: parsed.domainMinimum.slice(),
      domainMaximum: parsed.domainMaximum.slice(),
      data: parsed.data.slice(),
      inputColorSpace: 'sRGB',
      fingerprint
    };
    CubeLutRepositoryService.atomicWrite(path, JSON.stringify(document));
    const verified = CubeLutRepositoryService.loadDocument(path);
    const descriptor = CubeLutRepositoryService.toDescriptor(verified, path);
    return {
      descriptor,
      layerSettings: CubeLutRepositoryService.toLayerSettings(descriptor, 1),
      reusedExisting: false
    };
  }

  static list(context: common.Context): CubeLutDescriptor[] {
    CubeLutRepositoryService.ensureDirectory(context);
    CubeLutRepositoryService.ensureBuiltInLuts(context);
    const directory = CubeLutRepositoryService.directory(context);
    const names = fileIo.listFileSync(directory);
    const result: CubeLutDescriptor[] = [];
    for (let index = 0; index < names.length; index += 1) {
      if (!names[index].endsWith(LUT_FILE_SUFFIX)) {
        continue;
      }
      const path = `${directory}/${names[index]}`;
      try {
        result.push(CubeLutRepositoryService.toDescriptor(CubeLutRepositoryService.loadDocument(path), path));
      } catch (_error) {
        CubeLutRepositoryService.quarantine(path);
      }
    }
    result.sort((left: CubeLutDescriptor, right: CubeLutDescriptor): number => {
      return Date.parse(right.updatedAt) - Date.parse(left.updatedAt);
    });
    return result;
  }

  static rename(context: common.Context, lutId: string, name: string): CubeLutDescriptor {
    const path = CubeLutRepositoryService.pathForId(context, CubeLutRepositoryService.assertSafeId(lutId));
    const document = CubeLutRepositoryService.loadDocument(path);
    document.name = CubeLutRepositoryService.normalizeExplicitName(name);
    document.updatedAt = new Date().toISOString();
    CubeLutRepositoryService.atomicWrite(path, JSON.stringify(document));
    return CubeLutRepositoryService.toDescriptor(CubeLutRepositoryService.loadDocument(path), path);
  }

  static delete(context: common.Context, lutId: string): boolean {
    const path = CubeLutRepositoryService.pathForId(context, CubeLutRepositoryService.assertSafeId(lutId));
    if (!fileIo.accessSync(path)) {
      return false;
    }
    if (CubeLutRepositoryService.loadDocument(path).builtIn === true) {
      throw new Error('Lumen 内置 LUT 不能删除');
    }
    fileIo.unlinkSync(path);
    return !fileIo.accessSync(path);
  }

  static loadForRender(settings: LayerLutSettings): CubeLutDocument {
    if (!CubeLutRepositoryService.isValidLayerSettings(settings)) {
      throw new Error('图层 LUT 引用无效');
    }
    const document = CubeLutRepositoryService.loadDocument(settings.lutUri);
    if (document.id !== settings.lutId || document.fingerprint !== settings.fingerprint ||
      document.size !== settings.size || document.inputColorSpace !== settings.inputColorSpace) {
      throw new Error('图层 LUT 引用与本地文档不一致，请重新选择 LUT');
    }
    return document;
  }

  static toLayerSettings(descriptor: CubeLutDescriptor, strength: number): LayerLutSettings {
    return {
      lutId: descriptor.id,
      lutUri: descriptor.lutUri,
      name: descriptor.name,
      size: descriptor.size,
      inputColorSpace: descriptor.inputColorSpace,
      fingerprint: descriptor.fingerprint,
      strength: CubeLutRepositoryService.normalizeStrength(strength)
    };
  }

  static copyLayerSettings(settings: LayerLutSettings): LayerLutSettings {
    return {
      lutId: settings.lutId,
      lutUri: settings.lutUri,
      name: settings.name,
      size: settings.size,
      inputColorSpace: settings.inputColorSpace,
      fingerprint: settings.fingerprint,
      strength: CubeLutRepositoryService.normalizeStrength(settings.strength)
    };
  }

  static isValidLayerSettings(settings?: LayerLutSettings): boolean {
    return settings !== undefined && settings !== null && typeof settings.lutId === 'string' &&
      settings.lutId.trim() !== '' && typeof settings.lutUri === 'string' && settings.lutUri.trim() !== '' &&
      typeof settings.name === 'string' && settings.name.trim() !== '' && Number.isInteger(settings.size) &&
      settings.size >= 2 && settings.size <= 65 && settings.inputColorSpace === 'sRGB' &&
      typeof settings.fingerprint === 'string' && settings.fingerprint.startsWith('fnv1a32-') &&
      Number.isFinite(settings.strength) && settings.strength >= 0 && settings.strength <= 1;
  }

  private static readSourceText(sourceUri: string): string {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      const stat = fileIo.statSync(file.fd);
      if (stat.size <= 0 || stat.size > MAX_CUBE_SOURCE_BYTES) {
        throw new Error('LUT 文件为空或超过 32 MiB');
      }
      return fileIo.readTextSync(sourceUri);
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_error) {
        }
      }
    }
  }

  private static loadDocument(path: string): CubeLutDocument {
    if (!fileIo.accessSync(path)) {
      throw new Error('LUT 文档已丢失');
    }
    const stat = fileIo.statSync(path);
    if (stat.size <= 0 || stat.size > MAX_NORMALIZED_BYTES) {
      throw new Error('LUT 文档尺寸无效');
    }
    const document = JSON.parse(fileIo.readTextSync(path)) as CubeLutDocument;
    if (document === undefined || document === null || document.kind !== LUMEN_CUBE_LUT_KIND ||
      document.schemaVersion !== LUMEN_CUBE_LUT_SCHEMA_VERSION ||
      CubeLutRepositoryService.assertSafeId(document.id) !== document.id ||
      typeof document.name !== 'string' || document.name.trim() === '' || document.name.length > 60 ||
      typeof document.title !== 'string' || typeof document.sourceFileName !== 'string' ||
      !Number.isFinite(Date.parse(document.createdAt)) || !Number.isFinite(Date.parse(document.updatedAt)) ||
      document.inputColorSpace !== 'sRGB' || typeof document.fingerprint !== 'string') {
      throw new Error('LUT 文档结构无效');
    }
    const mathData: CubeLutMathData = {
      title: document.title,
      size: document.size,
      domainMinimum: document.domainMinimum,
      domainMaximum: document.domainMaximum,
      data: document.data,
      colorSpaceHint: document.inputColorSpace
    };
    assertValidCubeLutData(mathData);
    if (cubeLutFingerprint(mathData) !== document.fingerprint) {
      throw new Error('LUT 数据完整性校验失败');
    }
    return document;
  }

  private static findByFingerprint(context: common.Context, fingerprint: string): CubeLutDescriptor | undefined {
    const items = CubeLutRepositoryService.list(context);
    return items.find((item: CubeLutDescriptor): boolean => item.fingerprint === fingerprint);
  }

  private static toDescriptor(document: CubeLutDocument, path: string): CubeLutDescriptor {
    return {
      id: document.id,
      name: document.name,
      title: document.title,
      sourceFileName: document.sourceFileName,
      size: document.size,
      inputColorSpace: document.inputColorSpace,
      fingerprint: document.fingerprint,
      lutUri: path,
      createdAt: document.createdAt,
      updatedAt: document.updatedAt,
      builtIn: document.builtIn === true
    };
  }

  /**
   * 首次打开 LUT 库时生成随应用交付的原创 sRGB LUT。内置项和外部 .cube 共用校验、
   * 指纹与三线性渲染链路，避免界面出现没有实际文件的“预设占位”。
   */
  private static ensureBuiltInLuts(context: common.Context): void {
    for (let index = 0; index < BUILT_IN_CUBE_LUTS.length; index += 1) {
      const spec = BUILT_IN_CUBE_LUTS[index];
      const path = CubeLutRepositoryService.pathForId(context, spec.id);
      try {
        const existing = CubeLutRepositoryService.loadDocument(path);
        if (existing.id === spec.id && existing.builtIn === true) {
          continue;
        }
      } catch (_error) {
        // 首次安装尚无内置文档，或旧文件已损坏；下方用受校验的确定性数据重建。
      }
      const mathData: CubeLutMathData = {
        title: spec.name,
        size: 17,
        domainMinimum: [0, 0, 0],
        domainMaximum: [1, 1, 1],
        data: CubeLutRepositoryService.createBuiltInData(spec.style, 17),
        colorSpaceHint: 'sRGB'
      };
      assertValidCubeLutData(mathData);
      const timestamp = '2026-09-01T00:00:00.000Z';
      const document: CubeLutDocument = {
        kind: LUMEN_CUBE_LUT_KIND,
        schemaVersion: LUMEN_CUBE_LUT_SCHEMA_VERSION,
        id: spec.id,
        name: spec.name,
        title: spec.name,
        sourceFileName: `${spec.id}.cube`,
        createdAt: timestamp,
        updatedAt: timestamp,
        size: mathData.size,
        domainMinimum: mathData.domainMinimum,
        domainMaximum: mathData.domainMaximum,
        data: mathData.data,
        inputColorSpace: 'sRGB',
        fingerprint: cubeLutFingerprint(mathData),
        builtIn: true
      };
      CubeLutRepositoryService.atomicWrite(path, JSON.stringify(document));
    }
  }

  /** .cube 约定 R 最快、G 次之、B 最慢；这里只生成 LUT 能完整表达的全局 RGB 映射。 */
  private static createBuiltInData(style: string, size: number): number[] {
    const data: number[] = [];
    for (let blueIndex = 0; blueIndex < size; blueIndex += 1) {
      for (let greenIndex = 0; greenIndex < size; greenIndex += 1) {
        for (let redIndex = 0; redIndex < size; redIndex += 1) {
          const red = redIndex / (size - 1);
          const green = greenIndex / (size - 1);
          const blue = blueIndex / (size - 1);
          const luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722;
          let saturation = 1.05;
          let redOffset = 0;
          let greenOffset = 0;
          let blueOffset = 0;
          if (style === 'golden-hour') {
            saturation = 1.07;
            redOffset = 0.032 * (0.35 + luminance);
            greenOffset = 0.010 * luminance;
            blueOffset = -0.038 * luminance;
          } else if (style === 'blue-hour') {
            saturation = 1.04;
            redOffset = -0.018 * (1 - luminance);
            greenOffset = 0.004 * (1 - luminance);
            blueOffset = 0.034 * (1 - luminance);
          }
          data.push(
            CubeLutRepositoryService.clamp01(luminance + (red - luminance) * saturation + redOffset),
            CubeLutRepositoryService.clamp01(luminance + (green - luminance) * saturation + greenOffset),
            CubeLutRepositoryService.clamp01(luminance + (blue - luminance) * saturation + blueOffset)
          );
        }
      }
    }
    return data;
  }

  private static clamp01(value: number): number {
    return Math.max(0, Math.min(1, value));
  }

  private static normalizeSourceFileName(fileName: string, uri: string): string {
    const trimmed = fileName.trim();
    if (trimmed !== '') {
      return trimmed;
    }
    const slash = Math.max(uri.lastIndexOf('/'), uri.lastIndexOf('\\'));
    return slash >= 0 ? uri.substring(slash + 1) : uri;
  }

  private static normalizeName(name: string, title: string, fileName: string): string {
    if (name.trim() !== '') {
      return CubeLutRepositoryService.normalizeExplicitName(name);
    }
    if (title.trim() !== '') {
      return CubeLutRepositoryService.normalizeExplicitName(title);
    }
    const withoutExtension = fileName.toLowerCase().endsWith('.cube')
      ? fileName.substring(0, fileName.length - 5)
      : fileName;
    return CubeLutRepositoryService.normalizeExplicitName(withoutExtension);
  }

  private static normalizeExplicitName(name: string): string {
    const normalized = name.trim();
    if (normalized.length < 1 || normalized.length > 60) {
      throw new Error('LUT 名称应为 1–60 个字符');
    }
    return normalized;
  }

  private static assertSupportedColorSpace(value: string): void {
    if (value.trim().toLowerCase() !== 'srgb') {
      throw new Error(`当前 LUT 管线仅支持 sRGB，不支持“${value.trim() === '' ? '未声明' : value}”`);
    }
  }

  private static normalizeStrength(value: number): number {
    return Math.max(0, Math.min(1, Number.isFinite(value) ? value : 0));
  }

  private static ensureDirectory(context: common.Context): void {
    const directory = CubeLutRepositoryService.directory(context);
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
  }

  private static directory(context: common.Context): string {
    return `${context.filesDir}/${LUT_DIRECTORY_NAME}`;
  }

  private static pathForId(context: common.Context, id: string): string {
    CubeLutRepositoryService.ensureDirectory(context);
    return `${CubeLutRepositoryService.directory(context)}/${id}${LUT_FILE_SUFFIX}`;
  }

  private static createAvailableId(context: common.Context): string {
    const base = `lut-${Date.now()}`;
    let candidate = base;
    let suffix = 1;
    while (fileIo.accessSync(CubeLutRepositoryService.pathForId(context, candidate))) {
      candidate = `${base}-${suffix}`;
      suffix += 1;
    }
    return candidate;
  }

  private static assertSafeId(id: string): string {
    // 用户导入项以 lut- 开头；随包内置项使用固定 builtin- ID。
    // 两类均只允许安全字符，避免通过 ID 越过本地 LUT 目录。
    if (!/^(?:lut|builtin)-[A-Za-z0-9._-]{1,120}$/.test(id)) {
      throw new Error('LUT ID 无效');
    }
    return id;
  }

  private static atomicWrite(path: string, content: string): void {
    const temporary = `${path}.tmp-${Date.now()}`;
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(temporary, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      const written = fileIo.writeSync(file.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error('LUT 文档未完整写入');
      }
      fileIo.fsyncSync(file.fd);
      fileIo.closeSync(file);
      file = undefined;
      fileIo.moveFileSync(temporary, path, 0);
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_error) {
        }
      }
      try {
        fileIo.unlinkSync(temporary);
      } catch (_error) {
      }
    }
  }

  private static quarantine(path: string): void {
    try {
      fileIo.moveFileSync(path, `${path}.${Date.now()}.corrupt`, 0);
    } catch (_error) {
    }
  }
}
