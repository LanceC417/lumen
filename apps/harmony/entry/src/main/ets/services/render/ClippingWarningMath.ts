/** 为诊断叠加层生成透明 RGBA：高光使用红色，阴影使用蓝色。 */
export function createClippingWarningOverlay(sourcePixels: Uint8Array, highlight: boolean): Uint8Array {
  const overlay = new Uint8Array(sourcePixels.length);
  for (let offset = 0; offset + 3 < sourcePixels.length; offset += 4) {
    if (sourcePixels[offset + 3] === 0) continue;
    const clipped = highlight
      ? sourcePixels[offset] >= 251 || sourcePixels[offset + 1] >= 251 || sourcePixels[offset + 2] >= 251
      : sourcePixels[offset] <= 4 && sourcePixels[offset + 1] <= 4 && sourcePixels[offset + 2] <= 4;
    if (!clipped) continue;
    overlay[offset] = highlight ? 255 : 38;
    overlay[offset + 1] = highlight ? 38 : 117;
    overlay[offset + 2] = highlight ? 58 : 255;
    overlay[offset + 3] = Math.round(220 * sourcePixels[offset + 3] / 255);
  }
  return overlay;
}
