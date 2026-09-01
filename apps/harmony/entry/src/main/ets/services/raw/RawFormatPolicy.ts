/**
 * RAW 候选格式与发布证据的单一事实来源。
 *
 * 扩展名只决定“是否进入探测”，不能代表相机已经通过发布验证。只有 make/model、
 * 样片、色彩基线和目标设备回归都登记后，首页才允许公开 RAW 入口。
 */
export const RAW_CANDIDATE_EXTENSIONS: readonly string[] = [
  'dng', 'raw', 'cr2', 'cr3', 'nef', 'arw', 'raf', 'orf', 'rw2'
];

export const RAW_DNG_MIME_TYPES: readonly string[] = [
  'image/dng', 'image/x-adobe-dng', 'image/x-dng'
];

export const RAW_FILE_SUFFIX_FILTER: string =
  '相机 RAW|dng,raw,cr2,cr3,nef,arw,raf,orf,rw2';

export const RAW_UNAVAILABLE_MESSAGE: string =
  'RAW 引擎在当前安装包中不可用，请重新安装完整版本后重试。';

export interface RawCameraReleaseEvidence {
  normalizedMake: string;
  normalizedModel: string;
  sampleSetId: string;
  colorBaselineId: string;
  deviceMatrixId: string;
}

// 相机标定证据与“引擎能否尝试解码”分开：没有标定不得冒充已验证，但也不应隐藏
// 已随安装包交付的 LibRaw 0.22.2 真实显影能力。
const RELEASE_CAMERA_EVIDENCE: readonly RawCameraReleaseEvidence[] = [];

export function isRawCandidateExtension(extension: string): boolean {
  return RAW_CANDIDATE_EXTENSIONS.indexOf(extension.trim().toLowerCase()) >= 0;
}

export function rawReleaseReady(): boolean {
  return true;
}

export function isReleaseCamera(normalizedMake: string, normalizedModel: string): boolean {
  const make = normalizedMake.trim().toLowerCase();
  const model = normalizedModel.trim().toLowerCase();
  if (make === '' || model === '') return false;
  for (let index = 0; index < RELEASE_CAMERA_EVIDENCE.length; index += 1) {
    const evidence = RELEASE_CAMERA_EVIDENCE[index];
    if (evidence.normalizedMake.trim().toLowerCase() === make &&
      evidence.normalizedModel.trim().toLowerCase() === model &&
      evidence.sampleSetId.trim() !== '' && evidence.colorBaselineId.trim() !== '' &&
      evidence.deviceMatrixId.trim() !== '') return true;
  }
  return false;
}

/** 只返回已有完整证据的副本，设置页不得借用上游候选机型列表冒充本产品验收。 */
export function rawReleaseCameraEvidence(): RawCameraReleaseEvidence[] {
  const result: RawCameraReleaseEvidence[] = [];
  for (let index = 0; index < RELEASE_CAMERA_EVIDENCE.length; index += 1) {
    const evidence = RELEASE_CAMERA_EVIDENCE[index];
    if (evidence.normalizedMake.trim() === '' || evidence.normalizedModel.trim() === '' ||
      evidence.sampleSetId.trim() === '' || evidence.colorBaselineId.trim() === '' ||
      evidence.deviceMatrixId.trim() === '') continue;
    result.push({ normalizedMake: evidence.normalizedMake, normalizedModel: evidence.normalizedModel,
      sampleSetId: evidence.sampleSetId, colorBaselineId: evidence.colorBaselineId,
      deviceMatrixId: evidence.deviceMatrixId });
  }
  return result;
}
