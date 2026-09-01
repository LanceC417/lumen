export const LUMEN_CUBE_LUT_KIND: string = 'lumen.cube-lut';
export const LUMEN_CUBE_LUT_SCHEMA_VERSION: number = 1;

// 当前 8-bit 编码 RGB 管线只能保证 sRGB LUT 的预览/导出一致性。
export type CubeLutColorSpace = 'sRGB';

export interface CubeLutDocument {
  kind: string;
  schemaVersion: number;
  id: string;
  name: string;
  title: string;
  sourceFileName: string;
  createdAt: string;
  updatedAt: string;
  size: number;
  domainMinimum: number[];
  domainMaximum: number[];
  data: number[];
  inputColorSpace: CubeLutColorSpace;
  fingerprint: string;
  builtIn?: boolean;
}

export interface CubeLutDescriptor {
  id: string;
  name: string;
  title: string;
  sourceFileName: string;
  size: number;
  inputColorSpace: CubeLutColorSpace;
  fingerprint: string;
  lutUri: string;
  createdAt: string;
  updatedAt: string;
  builtIn?: boolean;
}

/** 图层只保存不可变 LUT 文档引用与强度，不改写图层像素。 */
export interface LayerLutSettings {
  lutId: string;
  lutUri: string;
  name: string;
  size: number;
  inputColorSpace: CubeLutColorSpace;
  fingerprint: string;
  /** 0...1；0 必须像素级回归未套用 LUT 的结果。 */
  strength: number;
}

export interface CubeLutImportResult {
  descriptor: CubeLutDescriptor;
  layerSettings: LayerLutSettings;
  reusedExisting: boolean;
}
