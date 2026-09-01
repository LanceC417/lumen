import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';

const source = readFileSync(new URL('../entry/src/main/ets/services/render/CanvasExportService.ets', import.meta.url), 'utf8');
const methods = source.slice(source.indexOf('  private static async applyOutputSharpening('),
  source.indexOf('  private static normalizeSettings('));
// 执行生产输出锐化和行复制；只替换事件循环/进度，不使用另写的锐化实现充当被测对象。
const Canvas = new Function(`${stripTypeScriptTypes(`const ROWS_PER_YIELD = 8;
class CanvasExportService {
${methods}
static clampChannel(value: number): number { return Math.max(0, Math.min(255, Math.round(value))); }
static emitProgress() {}
static async yieldToUi() {}
static assertNotCancelled(isCancelled: () => boolean) { if (isCancelled()) throw new Error('cancel'); }
}`)}; return CanvasExportService;`)();
const image = (width, height, pixel) => Uint8Array.from(Array.from({ length: width * height }, (_, index) =>
  pixel(index % width, Math.floor(index / width))).flat());
async function sharpen(input, width, height, amount) {
  const output = new Uint8Array(input);
  await Canvas.applyOutputSharpening(output, width, height, amount);
  return output;
}
function opaqueReference(input, width, height, amount) {
  const result = new Uint8Array(input);
  for (let y = 0; y < height; y += 1) for (let x = 0; x < width; x += 1) {
    for (let channel = 0; channel < 3; channel += 1) {
      let total = 0;
      for (let dy = -1; dy <= 1; dy += 1) for (let dx = -1; dx <= 1; dx += 1) {
        const sx = Math.max(0, Math.min(width - 1, x + dx));
        const sy = Math.max(0, Math.min(height - 1, y + dy));
        total += input[(sy * width + sx) * 4 + channel] * (dx === 0 ? 2 : 1) * (dy === 0 ? 2 : 1);
      }
      const offset = (y * width + x) * 4 + channel;
      result[offset] = Math.max(0, Math.min(255, Math.round(input[offset] + (input[offset] - total / 16) * amount / 100 * 1.5)));
    }
  }
  return result;
}

describe('导出专属锐化的透明覆盖率修复', () => {
  test('不同隐藏 RGB 不污染可见边界，透明像素及 alpha 保留原值', async () => {
    const width = 13, height = 11;
    const first = image(width, height, (x, y) => x < 7 ? [80, 120, 200, y % 2 ? 128 : 255] : [255, 0, 0, 0]);
    const second = image(width, height, (x, y) => x < 7 ? [80, 120, 200, y % 2 ? 128 : 255] : [0, 255, 255, 0]);
    const a = await sharpen(first, width, height, 100), b = await sharpen(second, width, height, 100);
    assert.deepEqual(a, first, '不应从透明区域制造红色/青色边线');
    assert.deepEqual(b, second);
  });
  test('不透明照片与既有高斯 USM 逐字节一致，包括窄图和各强度', async () => {
    for (const [width, height] of [[1, 1], [1, 17], [19, 1], [19, 17]]) {
      const input = image(width, height, (x, y) => [(x * 51 + y * 73) % 256, (x * y * 9) % 256, (x * 7 + y * 13) % 256, 255]);
      for (const amount of [0, 1, 55, 100]) {
        assert.deepEqual(await sharpen(input, width, height, amount), opaqueReference(input, width, height, amount));
      }
    }
  });
  test('覆盖率渐变中的平场不变，非平场部分仍锐化，批间可取消', async () => {
    const input = image(15, 19, (x, y) => [90, 120, 150, (x * 17 + y * 29) % 256]);
    assert.deepEqual(await sharpen(input, 15, 19, 100), input);
    const detail = image(15, 19, (x, y) => [(x + y) % 2 ? 100 : 140, 120, 150, (x + y) % 3 ? 128 : 255]);
    const output = await sharpen(detail, 15, 19, 55);
    assert.notDeepEqual(output, detail);
    for (let i = 3; i < output.length; i += 4) assert.equal(output[i], detail[i]);
    const cancelled = new Uint8Array(detail);
    await assert.rejects(Canvas.applyOutputSharpening(cancelled, 15, 19, 55,
      undefined, () => true), /cancel/);
    assert.deepEqual(cancelled, detail, '进入时已经取消不能先写八行再检查');
  });
});
