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
export type DocumentColorInputReference = 'DISPLAY_REFERRED' | 'SCENE_REFERRED';

export interface DocumentColorPipeline {
  version: number;
  mode: DocumentColorPipelineMode;
  primaries: WorkingColorPrimaries;
  transfer: WorkingColorTransfer;
  sampleType: WorkingColorSampleType;
  alphaType: WorkingAlphaType;
  inputReference?: DocumentColorInputReference;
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

/** M3B 之后的新合同必须明确来源语义；v1 仅保留给已存在的 M0 工程快照。 */
export const LINEAR_REC2020_F16_DISPLAY_PIPELINE: DocumentColorPipeline = {
  version: 2,
  mode: 'LINEAR_REC2020_F16',
  primaries: 'REC2020',
  transfer: 'SCENE_LINEAR',
  sampleType: 'F16',
  alphaType: 'UNPREMULTIPLIED',
  inputReference: 'DISPLAY_REFERRED'
};

export const LINEAR_REC2020_F16_SCENE_PIPELINE: DocumentColorPipeline = {
  version: 2,
  mode: 'LINEAR_REC2020_F16',
  primaries: 'REC2020',
  transfer: 'SCENE_LINEAR',
  sampleType: 'F16',
  alphaType: 'UNPREMULTIPLIED',
  inputReference: 'SCENE_REFERRED'
};

export function isValidDocumentColorPipeline(value?: DocumentColorPipeline): boolean {
  if (value === undefined) return true;
  if ((value.version !== 1 && value.version !== 2) || value.alphaType !== 'UNPREMULTIPLIED') return false;
  if (value.version === 1 && value.inputReference !== undefined) return false;
  if (value.version === 2 && value.mode !== 'LINEAR_REC2020_F16') return false;
  if (value.version === 2 && value.inputReference !== 'DISPLAY_REFERRED' &&
    value.inputReference !== 'SCENE_REFERRED') return false;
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
  const copied: DocumentColorPipeline = {
    version: value.version,
    mode: value.mode,
    primaries: value.primaries,
    transfer: value.transfer,
    sampleType: value.sampleType,
    alphaType: value.alphaType
  };
  if (value.inputReference !== undefined) copied.inputReference = value.inputReference;
  return copied;
}

/** scene-referred 是文档级合同；没有可信线性证据的新像素必须在写入前拒绝。 */
export function assertScenePixelLayerAdditionAllowed(currentPipeline: DocumentColorPipeline | undefined,
  sceneLinearVerified: boolean): void {
  if (!isValidDocumentColorPipeline(currentPipeline)) throw new Error('项目工作域合同无效');
  if (currentPipeline !== undefined && currentPipeline.mode === 'LINEAR_REC2020_F16' &&
    currentPipeline.version === 2 && currentPipeline.inputReference === 'SCENE_REFERRED' &&
    !sceneLinearVerified) {
    throw new Error('scene-referred 项目不能直接加入普通显示编码素材；请先转换为已验证的 scene-linear Rec.2020 图层');
  }
}

/**
 * 旧版/缺失工作域明确是 display-referred；v1 F16 没有足够证据，禁止猜测。
 * 只有 v2 F16 合同可进入 M3A/M3B 输出映射。
 */
export function resolveDocumentInputReference(value?: DocumentColorPipeline): DocumentColorInputReference {
  const resolved = resolveDocumentColorPipeline(value);
  if (resolved.mode === 'LEGACY_SRGB_UNORM8') return 'DISPLAY_REFERRED';
  if (resolved.version === 2 && resolved.inputReference !== undefined) return resolved.inputReference;
  throw new Error('F16 项目未声明 display-referred / scene-referred 来源语义');
}
