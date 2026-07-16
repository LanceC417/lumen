import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  AdjustmentPreset,
  AdjustmentPresetStore,
  LUMEN_PRESET_KIND,
  LUMEN_PRESET_SCHEMA_VERSION
} from '../../models/AdjustmentPreset';
import { LayerAdjustments } from '../../models/EditorSession';
import { AdjustmentPipelineService } from '../render/AdjustmentPipelineService';

const PRESET_DIRECTORY_NAME: string = 'lumen-presets';
const PRESET_STORE_FILE_NAME: string = 'presets.json';
const MAX_PRESET_COUNT: number = 100;
const MAX_PRESET_FILE_BYTES: number = 128 * 1024;

/**
 * 用户精调预设的本地仓储。预设只保存与素材无关的非破坏参数，不保存源图、裁剪、蒙版或图层位置。
 */
export class AdjustmentPresetRepositoryService {
  static list(context: common.Context): AdjustmentPreset[] {
    const store = AdjustmentPresetRepositoryService.loadStore(context);
    return store.presets.sort((left: AdjustmentPreset, right: AdjustmentPreset): number => {
      return Date.parse(right.updatedAt) - Date.parse(left.updatedAt);
    });
  }

  static save(context: common.Context, name: string, adjustments: LayerAdjustments,
    existingId: string = ''): AdjustmentPreset {
    const normalizedName = AdjustmentPresetRepositoryService.normalizeName(name);
    const store = AdjustmentPresetRepositoryService.loadStore(context);
    const now = new Date().toISOString();
    let presetIndex = -1;
    if (existingId !== '') {
      presetIndex = store.presets.findIndex((item: AdjustmentPreset): boolean => item.id === existingId);
    }
    if (presetIndex < 0 && store.presets.length >= MAX_PRESET_COUNT) {
      throw new Error(`最多保存 ${MAX_PRESET_COUNT} 个预设`);
    }
    const preset: AdjustmentPreset = {
      kind: LUMEN_PRESET_KIND,
      schemaVersion: LUMEN_PRESET_SCHEMA_VERSION,
      id: presetIndex >= 0 ? store.presets[presetIndex].id : `preset-${Date.now()}-${Math.floor(Math.random() * 1_000_000)}`,
      name: normalizedName,
      createdAt: presetIndex >= 0 ? store.presets[presetIndex].createdAt : now,
      updatedAt: now,
      adjustments: AdjustmentPipelineService.normalizeAdjustments(adjustments)
    };
    if (presetIndex >= 0) {
      store.presets[presetIndex] = preset;
    } else {
      store.presets.push(preset);
    }
    AdjustmentPresetRepositoryService.writeStore(context, store);
    return AdjustmentPresetRepositoryService.copyPreset(preset);
  }

  static rename(context: common.Context, presetId: string, name: string): AdjustmentPreset {
    const store = AdjustmentPresetRepositoryService.loadStore(context);
    const index = store.presets.findIndex((item: AdjustmentPreset): boolean => item.id === presetId);
    if (index < 0) {
      throw new Error('预设不存在');
    }
    store.presets[index].name = AdjustmentPresetRepositoryService.normalizeName(name);
    store.presets[index].updatedAt = new Date().toISOString();
    AdjustmentPresetRepositoryService.writeStore(context, store);
    return AdjustmentPresetRepositoryService.copyPreset(store.presets[index]);
  }

  static delete(context: common.Context, presetId: string): boolean {
    const store = AdjustmentPresetRepositoryService.loadStore(context);
    const remaining = store.presets.filter((item: AdjustmentPreset): boolean => item.id !== presetId);
    if (remaining.length === store.presets.length) {
      return false;
    }
    store.presets = remaining;
    AdjustmentPresetRepositoryService.writeStore(context, store);
    return true;
  }

  static find(context: common.Context, presetId: string): AdjustmentPreset | undefined {
    const preset = AdjustmentPresetRepositoryService.loadStore(context).presets.find(
      (item: AdjustmentPreset): boolean => item.id === presetId
    );
    return preset === undefined ? undefined : AdjustmentPresetRepositoryService.copyPreset(preset);
  }

  static exportToUri(context: common.Context, presetId: string, destinationUri: string): void {
    const preset = AdjustmentPresetRepositoryService.find(context, presetId);
    if (preset === undefined) {
      throw new Error('预设不存在');
    }
    AdjustmentPresetRepositoryService.writeFile(destinationUri, JSON.stringify(preset));
  }

  static importFromUri(context: common.Context, sourceUri: string): AdjustmentPreset {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(sourceUri, fileIo.OpenMode.READ_ONLY);
      const stat = fileIo.statSync(file.fd);
      if (stat.size <= 0 || stat.size > MAX_PRESET_FILE_BYTES) {
        throw new Error('预设文件为空或超过 128 KiB');
      }
      const text = fileIo.readTextSync(sourceUri);
      const parsed = JSON.parse(text) as AdjustmentPreset;
      if (!AdjustmentPresetRepositoryService.isValidPreset(parsed)) {
        throw new Error('不是有效的 Lumen 精调预设');
      }
      return AdjustmentPresetRepositoryService.save(context, parsed.name, parsed.adjustments);
    } catch (error) {
      const message = (error as Error).message;
      throw new Error(message === '' ? '预设导入失败' : message);
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_error) {
        }
      }
    }
  }

  private static loadStore(context: common.Context): AdjustmentPresetStore {
    const path = AdjustmentPresetRepositoryService.storePath(context);
    if (!fileIo.accessSync(path)) {
      return { schemaVersion: LUMEN_PRESET_SCHEMA_VERSION, presets: [] };
    }
    try {
      const stat = fileIo.statSync(path);
      if (stat.size <= 0 || stat.size > MAX_PRESET_FILE_BYTES * 2) {
        throw new Error('预设仓储尺寸无效');
      }
      const parsed = JSON.parse(fileIo.readTextSync(path)) as AdjustmentPresetStore;
      if (parsed.schemaVersion !== LUMEN_PRESET_SCHEMA_VERSION || !Array.isArray(parsed.presets) ||
        parsed.presets.length > MAX_PRESET_COUNT) {
        throw new Error('预设仓储结构无效');
      }
      const valid: AdjustmentPreset[] = [];
      for (let index = 0; index < parsed.presets.length; index += 1) {
        if (!AdjustmentPresetRepositoryService.isValidPreset(parsed.presets[index])) {
          throw new Error('预设仓储包含损坏记录');
        }
        const copied = AdjustmentPresetRepositoryService.copyPreset(parsed.presets[index]);
        copied.adjustments = AdjustmentPipelineService.normalizeAdjustments(copied.adjustments);
        valid.push(copied);
      }
      return { schemaVersion: LUMEN_PRESET_SCHEMA_VERSION, presets: valid };
    } catch (_error) {
      AdjustmentPresetRepositoryService.quarantine(path);
      return { schemaVersion: LUMEN_PRESET_SCHEMA_VERSION, presets: [] };
    }
  }

  private static writeStore(context: common.Context, store: AdjustmentPresetStore): void {
    AdjustmentPresetRepositoryService.ensureDirectory(context);
    AdjustmentPresetRepositoryService.atomicWrite(
      AdjustmentPresetRepositoryService.storePath(context),
      JSON.stringify(store)
    );
  }

  private static isValidPreset(value: AdjustmentPreset): boolean {
    return value !== undefined && value !== null && value.kind === LUMEN_PRESET_KIND &&
      value.schemaVersion === LUMEN_PRESET_SCHEMA_VERSION && typeof value.id === 'string' &&
      value.id.length > 0 && value.id.length <= 128 && typeof value.name === 'string' &&
      value.name.trim().length > 0 && value.name.trim().length <= 60 &&
      typeof value.createdAt === 'string' && Number.isFinite(Date.parse(value.createdAt)) &&
      typeof value.updatedAt === 'string' && Number.isFinite(Date.parse(value.updatedAt)) &&
      value.adjustments !== undefined && value.adjustments !== null &&
      value.adjustments.hsl !== undefined && value.adjustments.hsl !== null;
  }

  private static normalizeName(name: string): string {
    const normalized = name.trim();
    if (normalized.length < 1 || normalized.length > 60) {
      throw new Error('预设名称应为 1–60 个字符');
    }
    return normalized;
  }

  private static ensureDirectory(context: common.Context): void {
    const directory = `${context.filesDir}/${PRESET_DIRECTORY_NAME}`;
    if (!fileIo.accessSync(directory)) {
      fileIo.mkdirSync(directory);
    }
  }

  private static storePath(context: common.Context): string {
    return `${context.filesDir}/${PRESET_DIRECTORY_NAME}/${PRESET_STORE_FILE_NAME}`;
  }

  private static atomicWrite(path: string, content: string): void {
    const temporaryPath = `${path}.tmp-${Date.now()}`;
    try {
      AdjustmentPresetRepositoryService.writeFile(temporaryPath, content);
      fileIo.moveFileSync(temporaryPath, path, 0);
    } catch (error) {
      if (fileIo.accessSync(temporaryPath)) {
        try {
          fileIo.unlinkSync(temporaryPath);
        } catch (_error) {
        }
      }
      const message = (error as Error).message;
      throw new Error(message === '' ? '预设仓储写入失败' : message);
    }
  }

  private static writeFile(path: string, content: string): void {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      const encoded = new util.TextEncoder('utf-8').encodeInto(content);
      const written = fileIo.writeSync(file.fd, encoded.buffer);
      if (written !== encoded.byteLength) {
        throw new Error('预设文件未完整写入');
      }
      fileIo.fsyncSync(file.fd);
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_error) {
        }
      }
    }
  }

  private static quarantine(path: string): void {
    try {
      fileIo.moveFileSync(path, `${path}.${Date.now()}.corrupt`, 0);
    } catch (_error) {
    }
  }

  private static copyPreset(preset: AdjustmentPreset): AdjustmentPreset {
    return JSON.parse(JSON.stringify(preset)) as AdjustmentPreset;
  }
}
