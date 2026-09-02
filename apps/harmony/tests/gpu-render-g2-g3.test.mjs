import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { F16AdjustmentGraphMath as Graph } from
  '../entry/src/main/ets/services/render/F16AdjustmentGraphMath.ts';
import { createF16TilePlan } from
  '../entry/src/main/ets/services/render/F16TilePipelineMath.ts';
import {
  assertGpuPixelDiff,
  compareGpuPixels,
  executeGpuGlobalNode,
  executeGpuSpatialTile
} from '../entry/src/main/ets/services/render/GpuRenderBackendMath.ts';

function rgbaPattern(width, height) {
  const pixels = new Float32Array(width * height * 4);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const offset = (y * width + x) * 4;
      pixels[offset] = -0.1 + x * 0.08;
      pixels[offset + 1] = 0.04 + y * 0.11;
      pixels[offset + 2] = 0.12 + (x + y) * 0.03;
      pixels[offset + 3] = (x === 0 && y === 0) ? 0 : (x % 3 === 0 ? 0.5 : 1);
    }
  }
  return pixels;
}

function crop(source, width, rect) {
  const pixels = new Float32Array(rect.width * rect.height * 4);
  for (let y = 0; y < rect.height; y += 1) {
    const sourceOffset = ((rect.y + y) * width + rect.x) * 4;
    pixels.set(source.subarray(sourceOffset, sourceOffset + rect.width * 4), y * rect.width * 4);
  }
  return pixels;
}

describe('G2/G3 GPU execution contracts', () => {
  test('G2 global exposure keeps alpha/transparent pixels and matches the CPU oracle', () => {
    const source = rgbaPattern(4, 3);
    const before = source.slice();
    const node = { kind: 'EXPOSURE', exposureEv: 1 };
    const result = executeGpuGlobalNode(source, 4, 3, node, ({ source: input }) => {
      const output = new Float32Array(input);
      const gain = 2;
      for (let offset = 0; offset < output.length; offset += 4) {
        if (output[offset + 3] <= 0) continue;
        output[offset] *= gain;
        output[offset + 1] *= gain;
        output[offset + 2] *= gain;
      }
      return output;
    });
    assert.equal(result.diff.maximumAbsoluteError, 0);
    assert.deepEqual(source, before);
    assert.equal(result.pixels[3], 0);
  });

  test('G2 rejects wrong pixels and alpha drift before publication', () => {
    const source = rgbaPattern(2, 2);
    const node = { kind: 'EXPOSURE', exposureEv: 0.5 };
    assert.throws(() => executeGpuGlobalNode(source, 2, 2, node,
      ({ source: input }) => {
        const output = Graph.renderFloat32Source(input, 2, 2, [node]);
        output[0] += 0.01;
        output[3] = 0.25;
        return output;
      }), /CPU\/GPU 像素差超过门禁/);
    assert.throws(() => executeGpuGlobalNode(source, 2, 2, node,
      ({ source: input }) => {
        const output = Graph.renderFloat32Source(input, 2, 2, [node]);
        output[3] = 0.25;
        return output;
      }), /CPU\/GPU 像素差超过门禁/);
  });

  test('G3 spatial executor receives summed halo and returns only the core', () => {
    const width = 131, height = 97;
    const source = rgbaPattern(width, height);
    const node = { kind: 'SPATIAL_DETAIL', texture: 31, clarity: 22, sharpening: 44, noiseReduction: 18 };
    const plan = createF16TilePlan(width, height, [node], 64);
    const tile = plan.tiles[3];
    assert.equal(tile.haloPixels, 2);
    const sourceTile = crop(source, width, tile.source);
    const result = executeGpuSpatialTile(sourceTile, tile, node, ({ source: input, tile: item, context }) => {
      const rendered = Graph.renderFloat32Source(input, item.source.width, item.source.height, [node], context);
      return crop(rendered, item.source.width, {
        x: item.coreOffsetX, y: item.coreOffsetY, width: item.core.width, height: item.core.height
      });
    });
    assert.equal(result.pixels.length, tile.core.width * tile.core.height * 4);
    assert.equal(result.diff.maximumAbsoluteError, 0);
  });

  test('G3 rejects input mutation, cancellation and timeout rather than publishing partial tiles', () => {
    const node = { kind: 'SPATIAL_DETAIL', texture: 20, clarity: 0, sharpening: 0, noiseReduction: 0 };
    const plan = createF16TilePlan(128, 128, [node], 64);
    const tile = plan.tiles[0];
    const source = rgbaPattern(tile.source.width, tile.source.height);
    const guard = { isCancelled: () => true, startedAtMs: 0, timeoutMs: 10, nowMs: () => 1 };
    assert.throws(() => executeGpuSpatialTile(source, tile, node, () => source, undefined, guard), /已取消/);
    const timeout = { isCancelled: () => false, startedAtMs: 0, timeoutMs: 1, nowMs: () => 2 };
    assert.throws(() => executeGpuSpatialTile(source, tile, node, () => source, undefined, timeout), /超时/);
    const unchanged = source.slice();
    assert.throws(() => executeGpuSpatialTile(source, tile, node, ({ source: input }) => {
      input[0] += 1;
      return input;
    }), /修改了输入缓冲区/);
    assert.deepEqual(source, unchanged);
  });

  test('pixel diff reports p99 and alpha separately and policy is explicit', () => {
    const expected = new Float32Array([0, 0, 0, 1, 1, 1, 1, 1]);
    const actual = new Float32Array([0, 0, 0, 1, 1.001, 1, 1, 1]);
    const diff = compareGpuPixels(actual, expected, {
      maximumAbsoluteError: 0.002, p99AbsoluteError: 0.002, alphaExact: true
    });
    assert.ok(Math.abs(diff.maximumAbsoluteError - 0.001000046730041504) < 1e-12);
    assert.equal(diff.alphaMismatches, 0);
    assert.doesNotThrow(() => assertGpuPixelDiff(diff,
      { maximumAbsoluteError: 0.002, p99AbsoluteError: 0.002, alphaExact: true }, 'fixture'));
  });
});
