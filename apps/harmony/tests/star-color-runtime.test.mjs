import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import { sampleStarBackgroundLinearRgb, starLinearChannel, starEncodeLinear }
  from '../entry/src/main/ets/services/workflow/StarColorMath.ts';

const source = readFileSync(new URL('../entry/src/main/ets/services/workflow/StarReductionWorkflowService.ets', import.meta.url), 'utf8');
const runtime = stripTypeScriptTypes(source.slice(source.indexOf('export class ')).replace('export class ', 'class ') +
  '\nStarReductionWorkflowService;');
const subject = runInNewContext(runtime, { Uint8Array, Float32Array, ROWS_PER_YIELD: 16, MAX_STAR_COUNT: 120_000,
  sampleStarBackgroundLinearRgb, starLinearChannel, starEncodeLinear,
  WorkflowExecutionError: Error, WorkflowExecutionRuntimeService: { async cooperate() {} } });

function scene(background) {
  const pixels = new Uint8Array(25 * 25 * 4);
  for (let y = 0; y < 25; ++y) for (let x = 0; x < 25; ++x) {
    const star = 0.65 * Math.exp(-((x - 12) ** 2 + (y - 12) ** 2) / 1.2);
    for (let channel = 0; channel < 3; ++channel) {
      pixels[(y * 25 + x) * 4 + channel] = star === 0 ? background[channel] :
        starEncodeLinear(starLinearChannel(background[channel]) + star);
    }
    pixels[(y * 25 + x) * 4 + 3] = 255;
  }
  return pixels;
}

describe('缩星实际执行器的彩色背景与星点残差', () => {
  test('蓝色/暖色天区恢复自身 RGB 背景，三个通道按同一线性权重缩减星点', async () => {
    for (const background of [[18, 45, 85], [90, 50, 25]]) {
      const pixels = scene(background);
      const stars = await subject.detectStars({}, 'synthetic', pixels, 25, 25, 2, '/synthetic');
      assert.equal(stars.length, 1);
      const result = await subject.reduceStars({}, 'synthetic', pixels, 25, 25, stars, 2, 0.8, '/synthetic');
      const center = (12 * 25 + 12) * 4;
      assert.ok(result.pixels[center] < pixels[center]);
      const residual = [0, 1, 2].map((channel) => starLinearChannel(result.pixels[center + channel]) -
        starLinearChannel(background[channel]));
      assert.ok(Math.max(...residual) - Math.min(...residual) < 0.008,
        `neutral star residual must remain neutral over ${background}: ${residual}`);
      const final = await subject.reconstructBackground({}, 'synthetic', pixels, result.pixels,
        result.mask, 25, 25, '/synthetic');
      assert.deepEqual(Array.from(final.slice(0, 4)), Array.from(pixels.slice(0, 4)));
      for (let offset = 3; offset < pixels.length; offset += 4) assert.equal(final[offset], pixels[offset]);
    }
  });
  test('透明隐藏 RGB 不影响背景估计，无可靠外环时不凭空填灰', async () => {
    const pixels = scene([20, 40, 90]);
    const target = new Float32Array(3);
    assert.equal(sampleStarBackgroundLinearRgb(pixels, 25, 25, 12, 12, 4, 0.6, target), true);
    const expected = Array.from(target);
    for (let offset = 0; offset < pixels.length; offset += 4) {
      if ((offset / 4) % 3 === 0) pixels.set([255, 0, 255, 0], offset);
    }
    assert.equal(sampleStarBackgroundLinearRgb(pixels, 25, 25, 12, 12, 4, 0.6, target), true);
    target.forEach((value, index) => assert.ok(Math.abs(value - expected[index]) < 0.0001));
    pixels.fill(0);
    const result = await subject.reduceStars({}, 'synthetic', pixels, 25, 25,
      [{ x: 12, y: 12, background: 0.1, peak: 0.8 }], 2, 0.8, '/synthetic');
    assert.deepEqual(result.pixels, pixels);
    assert.equal(result.mask.some((value) => value !== 0), false);
  });
});
