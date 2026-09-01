import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';

const source = readFileSync(new URL('../entry/src/main/ets/services/render/CanvasExportService.ets', import.meta.url), 'utf8');
const methods = source.slice(source.indexOf('  private static blendPixel('), source.indexOf('  private static async applyToneAdjustments('));
// 执行实际生产方法，只补无平台依赖的字节舍入；参考值按公开覆盖公式独立计算。
const Canvas = runInNewContext(stripTypeScriptTypes(`class CanvasExportService {
${methods}
static clampChannel(value: number): number { return Math.max(0, Math.min(255, Math.round(value))); }
}; CanvasExportService;`));
function blend(destination, source, mode, opacity = 1) {
  const result = new Uint8Array(destination);
  Canvas.blendPixel(result, 0, ...source, opacity, mode);
  return Array.from(result);
}
const modes = ['normal', 'multiply', 'screen', 'overlay', 'hard-light', 'soft-light', 'color', 'luminosity'];
describe('实际导出器的半透明图层覆盖组合', () => {
  test('半透明背景中的混合仅发生在共同覆盖区，不再丢失源色', () => {
    assert.deepEqual(blend([0, 0, 0, 128], [255, 0, 0, 128], 'multiply'), [85, 0, 0, 192]);
    assert.deepEqual(blend([0, 0, 0, 128], [255, 0, 0, 128], 'screen'), [170, 0, 0, 192]);
    assert.deepEqual(blend([0, 0, 0, 128], [255, 0, 0, 255], 'multiply'), [127, 0, 0, 255]);
  });
  test('八种模式遍历 alpha/opacity 与独立 source-over 方程一致', () => {
    for (const mode of modes) for (const sourceAlpha of [0, 1, 32, 128, 254, 255]) {
      for (const backdropAlpha of [0, 1, 64, 128, 254, 255]) for (const opacity of [0.2, 1]) {
        const destination = [32, 179, 221, backdropAlpha], src = [226, 75, 49, sourceAlpha];
        const actual = blend(destination, src, mode, opacity);
        const as = sourceAlpha / 255 * opacity, ab = backdropAlpha / 255;
        const ao = as + ab * (1 - as);
        if (as === 0) { assert.deepEqual(actual, destination); continue; }
        const mixed = mode === 'color' || mode === 'luminosity'
          ? Array.from(Canvas.blendNonSeparable(destination.slice(0, 3), src.slice(0, 3), mode))
          : src.slice(0, 3).map((v, i) => Canvas.blendChannel(destination[i], v, mode));
        const expected = src.slice(0, 3).map((v, i) => Math.round(((1 - as) * ab * destination[i]
          + as * (1 - ab) * v + as * ab * mixed[i]) / ao));
        expected.push(Math.round(ao * 255));
        assert.deepEqual(actual, expected, `${mode}/${sourceAlpha}/${backdropAlpha}/${opacity}`);
      }
    }
  });
  test('完全透明背景与 normal/不透明背景的既有结果不变', () => {
    for (const mode of modes) assert.deepEqual(blend([9, 254, 87, 0], [80, 120, 200, 128], mode), [80, 120, 200, 128]);
    assert.deepEqual(blend([0, 0, 0, 128], [255, 0, 0, 128], 'normal'), [170, 0, 0, 192]);
    assert.deepEqual(blend([128, 128, 128, 255], [128, 128, 128, 255], 'multiply'), [64, 64, 64, 255]);
  });
});
