export type F16MaskCoverageChannel = 'ALPHA' | 'GRAY';

export const F16_MASK_TILE_DECODER_VERSION: string = 'GRAY_ALPHA_REGION_V1';

/** 验证局部 PNG 解码仍是灰度 RGB，并报告该块是否含非不透明 Alpha。 */
export function inspectF16MaskRgbaTile(rgba: Uint8Array): boolean {
  if (rgba.length === 0 || rgba.length % 4 !== 0) {
    throw new Error('F16 蒙版 RGBA tile 缓冲区尺寸无效');
  }
  let hasNonOpaqueAlpha = false;
  for (let offset = 0; offset < rgba.length; offset += 4) {
    if (rgba[offset] !== rgba[offset + 1] || rgba[offset + 1] !== rgba[offset + 2]) {
      throw new Error(`F16 蒙版第 ${offset / 4 + 1} 个局部像素不是灰度像素`);
    }
    if (rgba[offset + 3] !== 255) hasNonOpaqueAlpha = true;
  }
  return hasNonOpaqueAlpha;
}

/**
 * 与 RasterMaskService 的全图语义一致：全图任一像素带透明度时以 Alpha 为权威，
 * 否则兼容 opaque 灰度 PNG。channel 必须由分块预检整张图后冻结，不能逐 tile 猜测。
 */
export function f16MaskCoverageFromRgbaTile(rgba: Uint8Array,
  channel: F16MaskCoverageChannel): Uint8Array {
  inspectF16MaskRgbaTile(rgba);
  const coverage = new Uint8Array(rgba.length / 4);
  const component = channel === 'ALPHA' ? 3 : 0;
  for (let index = 0; index < coverage.length; index += 1) {
    coverage[index] = rgba[index * 4 + component];
  }
  return coverage;
}
