export const RELEASE_PHOTO_FILE_SUFFIX_FILTER: string =
  '照片|jpg,jpeg,png,tif,tiff,heif,heic,webp,bmp,gif';

const RELEASE_PHOTO_EXTENSIONS: readonly string[] = [
  'jpg', 'jpeg', 'png', 'tif', 'tiff', 'heif', 'heic', 'webp', 'bmp', 'gif'
];

/** 后缀只进入候选集合，最终是否可用仍以文件签名和当前设备 ImageKit 解码结果为准。 */
export function isReleasePhotoExtension(extension: string): boolean {
  return RELEASE_PHOTO_EXTENSIONS.indexOf(extension.trim().toLowerCase()) >= 0;
}

/** 后缀只用于选择器过滤，真正创建项目之前还必须校验文件签名。 */
export function matchesReleasePhotoSignature(extension: string, bytes: Uint8Array, length: number): boolean {
  const normalized = extension.trim().toLowerCase();
  if (normalized === 'jpg' || normalized === 'jpeg') {
    return length >= 3 && bytes[0] === 0xFF && bytes[1] === 0xD8 && bytes[2] === 0xFF;
  }
  const png: number[] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (normalized === 'png') {
    if (length < png.length) return false;
    for (let index = 0; index < png.length; index += 1) {
      if (bytes[index] !== png[index]) return false;
    }
    return true;
  }
  if (normalized === 'tif' || normalized === 'tiff') {
    return length >= 4 && ((bytes[0] === 0x49 && bytes[1] === 0x49 && bytes[2] === 0x2A && bytes[3] === 0) ||
      (bytes[0] === 0x4D && bytes[1] === 0x4D && bytes[2] === 0 && bytes[3] === 0x2A));
  }
  if (normalized === 'webp') {
    return length >= 12 && PhotoImportPolicyMath.ascii(bytes, 0, 4) === 'RIFF' &&
      PhotoImportPolicyMath.ascii(bytes, 8, 4) === 'WEBP';
  }
  if (normalized === 'bmp') return length >= 2 && bytes[0] === 0x42 && bytes[1] === 0x4D;
  if (normalized === 'gif') {
    const signature = length >= 6 ? PhotoImportPolicyMath.ascii(bytes, 0, 6) : '';
    return signature === 'GIF87a' || signature === 'GIF89a';
  }
  if (normalized === 'heif' || normalized === 'heic') {
    if (length < 12 || PhotoImportPolicyMath.ascii(bytes, 4, 4) !== 'ftyp') return false;
    const brand = PhotoImportPolicyMath.ascii(bytes, 8, 4).toLowerCase();
    return ['heic', 'heix', 'hevc', 'hevx', 'heim', 'heis', 'mif1', 'msf1'].indexOf(brand) >= 0;
  }
  return false;
}

class PhotoImportPolicyMath {
  static ascii(bytes: Uint8Array, offset: number, length: number): string {
    let result = '';
    for (let index = 0; index < length; index += 1) result += String.fromCharCode(bytes[offset + index]);
    return result;
  }
}
