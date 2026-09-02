/**
 * 项目内部工作域合同。它与 JPEG/PNG/TIFF 的输出 profile 是两个不同概念。
 *
 * 缺失该字段的项目必须解释为旧版 8-bit sRGB，不能因应用升级而改变外观。
 * LINEAR_REC2020_F16 只有在整条渲染图都声明支持后才允许写入项目。
 */
export type DocumentColorPipelineMode = 'LEGACY_SRGB_UNORM8' | 'LINEAR_REC2020_F16';
export type WorkingColorPrimaries = 'SRGB' | 'REC2020';
export type WorkingColorTransfer = 'SRGB_ENCODED' | 'SCENE_LINEAR';
export type WorkingColorSampleType = 'UNORM8' | 'F16';
export type WorkingAlphaType = 'UNPREMULTIPLIED';

export interface DocumentColorPipeline {
  version: number;
  mode: DocumentColorPipelineMode;
  primaries: WorkingColorPrimaries;
  transfer: WorkingColorTransfer;
  sampleType: WorkingColorSampleType;
  alphaType: WorkingAlphaType;
}

export const LEGACY_SRGB_UNORM8_PIPELINE: DocumentColorPipeline = {
  version: 1,
  mode: 'LEGACY_SRGB_UNORM8',
  primaries: 'SRGB',
  transfer: 'SRGB_ENCODED',
  sampleType: 'UNORM8',
  alphaType: 'UNPREMULTIPLIED'
};

export const LINEAR_REC2020_F16_PIPELINE: DocumentColorPipeline = {
  version: 1,
  mode: 'LINEAR_REC2020_F16',
  primaries: 'REC2020',
  transfer: 'SCENE_LINEAR',
  sampleType: 'F16',
  alphaType: 'UNPREMULTIPLIED'
};

export function isValidDocumentColorPipeline(value?: DocumentColorPipeline): boolean {
  if (value === undefined) return true;
  if (value.version !== 1 || value.alphaType !== 'UNPREMULTIPLIED') return false;
  if (value.mode === 'LEGACY_SRGB_UNORM8') {
    return value.primaries === 'SRGB' && value.transfer === 'SRGB_ENCODED' && value.sampleType === 'UNORM8';
  }
  if (value.mode === 'LINEAR_REC2020_F16') {
    return value.primaries === 'REC2020' && value.transfer === 'SCENE_LINEAR' && value.sampleType === 'F16';
  }
  return false;
}

export function resolveDocumentColorPipeline(value?: DocumentColorPipeline): DocumentColorPipeline {
  if (!isValidDocumentColorPipeline(value)) {
    throw new Error('项目工作色彩空间合同无效');
  }
  return copyDocumentColorPipeline(value === undefined ? LEGACY_SRGB_UNORM8_PIPELINE : value);
}

export function copyDocumentColorPipeline(value: DocumentColorPipeline): DocumentColorPipeline {
  return {
    version: value.version,
    mode: value.mode,
    primaries: value.primaries,
    transfer: value.transfer,
    sampleType: value.sampleType,
    alphaType: value.alphaType
  };
}
