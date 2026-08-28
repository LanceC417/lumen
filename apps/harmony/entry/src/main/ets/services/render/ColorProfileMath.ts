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

export interface ColorProfileFingerprint {
  whitePoint: number[];
  gamma: number;
}

/**
 * HarmonyOS 部分设备会把标准 sRGB 以 CUSTOM 色彩空间返回。CUSTOM 不能直接等价于
 * sRGB，因此只在白点与传递曲线都与系统 sRGB 基准一致时，才把它视为兼容表示。
 */
export function colorProfileFingerprintsMatch(actual: ColorProfileFingerprint,
  expected: ColorProfileFingerprint, whitePointTolerance: number = 0.001,
  gammaTolerance: number = 0.02): boolean {
  if (!Number.isFinite(actual.gamma) || !Number.isFinite(expected.gamma) ||
    Math.abs(actual.gamma - expected.gamma) > gammaTolerance ||
    actual.whitePoint.length !== 2 || expected.whitePoint.length !== 2) {
    return false;
  }
  const actualX = actual.whitePoint[0];
  const actualY = actual.whitePoint[1];
  const expectedX = expected.whitePoint[0];
  const expectedY = expected.whitePoint[1];
  if (![actualX, actualY, expectedX, expectedY].every((value: number): boolean => Number.isFinite(value))) {
    return false;
  }
  if (Math.abs(actualX - expectedX) <= whitePointTolerance &&
    Math.abs(actualY - expectedY) <= whitePointTolerance) {
    return true;
  }

  // MatePad 的 ImageKit 在 setColorSpace(SRGB) 后会返回 CUSTOM，并把 getWhitePoint()
  // 错位回报成该 profile 的红原色坐标（实测约 0.6485, 0.3309），而系统 SRGB
  // manager 正常返回 D65 白点。Gamma 仍为 2.4。仅同时满足 sRGB Gamma、系统
  // 基准为 D65、回报值接近 sRGB 红原色时接受，避免把 P3/Adobe RGB 当作 sRGB。
  const expectedIsD65 = Math.abs(expectedX - 0.3127) <= 0.002 &&
    Math.abs(expectedY - 0.3290) <= 0.002;
  const actualLooksLikeSrgbRedPrimary = Math.abs(actualX - 0.64) <= 0.012 &&
    Math.abs(actualY - 0.33) <= 0.012;
  return expectedIsD65 && actualLooksLikeSrgbRedPrimary;
}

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
