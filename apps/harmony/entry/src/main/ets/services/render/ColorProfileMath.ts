import type {
  ColorManagedOutputKind,
  OutputColorProfile,
  SystemColorSpaceKey
} from '../../models/ColorProfile';

// 保留原导入路径的类型转发，避免现有调用方在同一轮重构中发生无意义的大面积改动。
export type {
  ColorManagedOutputKind,
  OutputColorProfile,
  SystemColorSpaceKey
} from '../../models/ColorProfile';

export const DEFAULT_OUTPUT_COLOR_PROFILE: OutputColorProfile = 'sRGB';

/**
 * 对外只接受三个明确的 RGB 成片空间。未知字符串不会被静默当作 sRGB，避免出现
 * “UI 改了标签、像素与文件 profile 没变”的假色彩管理。
 */
export function normalizeOutputColorProfile(value: string | undefined): OutputColorProfile | undefined {
  if (value === 'sRGB') {
    return 'sRGB';
  }
  if (value === 'Display P3') {
    return 'Display P3';
  }
  if (value === 'Adobe RGB (1998)') {
    return 'Adobe RGB (1998)';
  }
  return undefined;
}

export function systemColorSpaceKey(profile: OutputColorProfile): SystemColorSpaceKey {
  if (profile === 'Display P3') {
    return 'DISPLAY_P3';
  }
  if (profile === 'Adobe RGB (1998)') {
    return 'ADOBE_RGB_1998';
  }
  return 'SRGB';
}

/**
 * JPEG/PNG 交给 ImageKit 写入并在落盘后复检 profile。当前自研 TIFF 编码器只内嵌
 * 已验证的 sRGB ICC；H.264/MP4 管线也只声明并交付 sRGB。其余组合必须显式拒绝。
 */
export function supportsOutputColorProfile(kind: ColorManagedOutputKind,
  profile: OutputColorProfile): boolean {
  if (kind === 'JPEG' || kind === 'PNG') {
    return true;
  }
  return profile === 'sRGB';
}

export function outputColorProfileFailure(kind: ColorManagedOutputKind,
  profile: OutputColorProfile): string {
  if (supportsOutputColorProfile(kind, profile)) {
    return '';
  }
  if (kind === 'TIFF') {
    return `当前 16-bit TIFF 编码器只支持内嵌 sRGB ICC，不能安全写入 ${profile}`;
  }
  return `当前 H.264 MP4 编码器只交付 sRGB，不能安全写入 ${profile}`;
}

export function colorProfileDisplayLabel(profile: OutputColorProfile): string {
  return profile === 'Adobe RGB (1998)' ? 'Adobe RGB' : profile;
}
