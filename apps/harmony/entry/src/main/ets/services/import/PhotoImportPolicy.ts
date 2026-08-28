export const RELEASE_PHOTO_FILE_SUFFIX_FILTER: string = '照片|jpg,jpeg,png';

/** S0 公开导入只承诺已经过端到端验收的 JPEG 与 PNG。 */
export function isReleasePhotoExtension(extension: string): boolean {
  const normalized = extension.trim().toLowerCase();
  return normalized === 'jpg' || normalized === 'jpeg' || normalized === 'png';
}

/** 后缀只用于选择器过滤，真正创建项目之前还必须校验文件签名。 */
export function matchesReleasePhotoSignature(extension: string, bytes: Uint8Array, length: number): boolean {
  const normalized = extension.trim().toLowerCase();
  if (normalized === 'jpg' || normalized === 'jpeg') {
    return length >= 3 && bytes[0] === 0xFF && bytes[1] === 0xD8 && bytes[2] === 0xFF;
  }
  const png: number[] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (normalized !== 'png' || length < png.length) return false;
  for (let index = 0; index < png.length; index += 1) {
    if (bytes[index] !== png[index]) return false;
  }
  return true;
}
