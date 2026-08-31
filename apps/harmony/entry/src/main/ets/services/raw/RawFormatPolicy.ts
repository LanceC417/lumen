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

export interface RawCameraReleaseEvidence {
  normalizedMake: string;
  normalizedModel: string;
  sampleSetId: string;
  colorBaselineId: string;
  deviceMatrixId: string;
}

// 尚未提交可审计的真机样片证据；空表会让公开入口失败关闭，但不妨碍内部探测开发。
const RELEASE_CAMERA_EVIDENCE: readonly RawCameraReleaseEvidence[] = [];

export function isRawCandidateExtension(extension: string): boolean {
  return RAW_CANDIDATE_EXTENSIONS.indexOf(extension.trim().toLowerCase()) >= 0;
}

export function rawReleaseReady(): boolean {
  return RELEASE_CAMERA_EVIDENCE.length > 0;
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
