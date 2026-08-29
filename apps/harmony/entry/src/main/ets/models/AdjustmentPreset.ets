import { LayerAdjustments } from './EditorSession';

export const LUMEN_PRESET_KIND: string = 'lumen.adjustment-preset';
export const LUMEN_PRESET_SCHEMA_VERSION: number = 1;

export interface AdjustmentPreset {
  kind: string;
  schemaVersion: number;
  id: string;
  name: string;
  createdAt: string;
  updatedAt: string;
  adjustments: LayerAdjustments;
  /** 内置滤镜只读，可应用和导出，但不会写入用户预设仓储。 */
  builtIn?: boolean;
}

export interface AdjustmentPresetStore {
  schemaVersion: number;
  presets: AdjustmentPreset[];
}
