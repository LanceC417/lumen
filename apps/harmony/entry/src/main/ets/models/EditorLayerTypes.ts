/** 编辑器文档中具有特殊结构语义的稳定图层类型。 */
export const GROUP_LAYER_TYPE: string = '图层组';
export const ADJUSTMENT_LAYER_TYPE: string = '调整图层';

/** 栅格替换必须随新产物提交的色彩证据；缺省表示“未认证”，不得沿用旧素材认证。 */
export interface LayerRasterColorEvidence {
  precision: string;
  primaries?: string;
  transfer?: string;
  profileId?: string;
  profileVerified?: boolean;
}

/** 承载 rawWorking* 认证字段的最小结构；避免纯模型反向依赖 EditorSession。 */
export interface LayerRasterColorEvidenceTarget {
  rawWorkingPrecision?: string;
  rawWorkingPrimaries?: string;
  rawWorkingTransfer?: string;
  rawWorkingProfileId?: string;
  rawWorkingProfileVerified?: boolean;
}

/**
 * 像素被新产物替换后，旧素材的精度/原色/transfer 认证不再描述这份文件。
 * 调用方必须随新产物提交真实证据；没有证据就整体清空，宁可回到“未认证”，
 * 也不能让 8 位 PNG 沿用 RAW 线性 TIFF 的 scene-linear 准入。
 */
export function applyLayerRasterColorEvidence(target: LayerRasterColorEvidenceTarget,
  evidence?: LayerRasterColorEvidence): void {
  target.rawWorkingPrecision = evidence === undefined ? undefined : evidence.precision;
  target.rawWorkingPrimaries = evidence === undefined ? undefined : evidence.primaries;
  target.rawWorkingTransfer = evidence === undefined ? undefined : evidence.transfer;
  target.rawWorkingProfileId = evidence === undefined ? undefined : evidence.profileId;
  target.rawWorkingProfileVerified = evidence === undefined ? undefined : evidence.profileVerified;
}
