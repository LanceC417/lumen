import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  planF16LayerCanvasTile,
  resampleF16LayerCanvasTile,
  resampleF16LayerMaskCanvasTile
} from '../entry/src/main/ets/services/render/F16CanvasLayoutMath.ts';
import {
  planF16CanvasMaskTile,
  resampleF16CanvasMaskTile
} from '../entry/src/main/ets/services/render/F16CanvasMaskMath.ts';
import { renderF16LayerTreeTileReference } from
  '../entry/src/main/ets/services/render/F16CanvasStructureMath.ts';
import { floatToHalf, halfToFloat } from
  '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';

function raster(width, height) {
  const pixels = new Uint16Array(width * height * 4);
  for (let y = 0; y < height; y += 1) for (let x = 0; x < width; x += 1) {
    const offset = (y * width + x) * 4;
    pixels[offset] = floatToHalf((x + 1) / width);
    pixels[offset + 1] = floatToHalf((y + 1) / height);
    pixels[offset + 2] = floatToHalf((x + y + 1) / (width + height));
    pixels[offset + 3] = floatToHalf((x + y) % 5 === 0 ? 0.35 : 1);
  }
  return pixels;
}

function extractRgba(source, width, rect) {
  const result = new Uint16Array(rect.width * rect.height * 4);
  for (let y = 0; y < rect.height; y += 1) {
    const from = ((rect.y + y) * width + rect.x) * 4;
    result.set(source.subarray(from, from + rect.width * 4), y * rect.width * 4);
  }
  return result;
}

function extractCoverage(source, width, rect) {
  const result = new Uint8Array(rect.width * rect.height);
  for (let y = 0; y < rect.height; y += 1) {
    const from = (rect.y + y) * width + rect.x;
    result.set(source.subarray(from, from + rect.width), y * rect.width);
  }
  return result;
}

function stitchRgba(target, width, rect, tile) {
  for (let y = 0; y < rect.height; y += 1) {
    target.set(tile.subarray(y * rect.width * 4, (y + 1) * rect.width * 4),
      ((rect.y + y) * width + rect.x) * 4);
  }
}

describe('M3B complete canvas layout and structure', () => {
  test('rotated/scaled layer pixels and masks are bit-identical across canvas tile boundaries', () => {
    const rasterWidth = 19;
    const rasterHeight = 13;
    const source = raster(rasterWidth, rasterHeight);
    const mask = new Uint8Array(rasterWidth * rasterHeight);
    for (let index = 0; index < mask.length; index += 1) mask[index] = (index * 37) % 256;
    const layer = { x: 74, y: 53, width: 620, height: 410, rotation: 17,
      scaleX: 1.13, scaleY: 0.82 };
    const width = 37;
    const height = 29;
    const fullRect = { x: 0, y: 0, width, height };
    const fullPlan = planF16LayerCanvasTile(width, height, 6000, 4000,
      layer, rasterWidth, rasterHeight, fullRect);
    const fullPixels = resampleF16LayerCanvasTile(extractRgba(source, rasterWidth, fullPlan.sample), fullPlan);
    const fullMask = resampleF16LayerMaskCanvasTile(extractCoverage(mask, rasterWidth, fullPlan.sample), fullPlan);
    const tiledPixels = new Uint16Array(fullPixels.length);
    const tiledMask = new Uint8Array(fullMask.length);
    for (let y = 0; y < height; y += 7) for (let x = 0; x < width; x += 9) {
      const rect = { x, y, width: Math.min(9, width - x), height: Math.min(7, height - y) };
      const plan = planF16LayerCanvasTile(width, height, 6000, 4000,
        layer, rasterWidth, rasterHeight, rect);
      const pixels = resampleF16LayerCanvasTile(extractRgba(source, rasterWidth, plan.sample), plan);
      const coverage = resampleF16LayerMaskCanvasTile(extractCoverage(mask, rasterWidth, plan.sample), plan);
      stitchRgba(tiledPixels, width, rect, pixels);
      for (let row = 0; row < rect.height; row += 1) {
        tiledMask.set(coverage.subarray(row * rect.width, (row + 1) * rect.width),
          (rect.y + row) * width + rect.x);
      }
    }
    assert.deepEqual(tiledPixels, fullPixels);
    assert.deepEqual(tiledMask, fullMask);
  });

  test('full-canvas group/adjustment masks use a deterministic global coordinate mapping', () => {
    const maskWidth = 11;
    const maskHeight = 7;
    const source = new Uint8Array(maskWidth * maskHeight);
    for (let index = 0; index < source.length; index += 1) source[index] = index * 3;
    const outputWidth = 41;
    const outputHeight = 23;
    const fullPlan = planF16CanvasMaskTile(outputWidth, outputHeight, maskWidth, maskHeight,
      { x: 0, y: 0, width: outputWidth, height: outputHeight });
    const full = resampleF16CanvasMaskTile(extractCoverage(source, maskWidth, fullPlan.source), fullPlan);
    const tiled = new Uint8Array(full.length);
    for (let y = 0; y < outputHeight; y += 8) for (let x = 0; x < outputWidth; x += 10) {
      const rect = { x, y, width: Math.min(10, outputWidth - x), height: Math.min(8, outputHeight - y) };
      const plan = planF16CanvasMaskTile(outputWidth, outputHeight, maskWidth, maskHeight, rect);
      const tile = resampleF16CanvasMaskTile(extractCoverage(source, maskWidth, plan.source), plan);
      for (let row = 0; row < rect.height; row += 1) tiled.set(
        tile.subarray(row * rect.width, (row + 1) * rect.width),
        (rect.y + row) * outputWidth + rect.x
      );
    }
    assert.deepEqual(tiled, full);
  });

  test('group isolation, clip-to-below and adjustment layers stay Float32 and tile-equivalent', () => {
    const width = 12;
    const height = 5;
    const base = raster(width, height);
    const clipped = raster(width, height);
    const groupMask = new Uint8Array(width * height);
    for (let index = 0; index < groupMask.length; index += 1) groupMask[index] = 80 + index * 2;
    const layers = [
      { id: 'group', type: '图层组', visible: true, opacity: 0.8, blendMode: 'normal', maskDensity: 0.7 },
      { id: 'base', type: '图片', visible: true, parentGroupId: 'group', opacity: 0.75,
        blendMode: 'normal' },
      { id: 'clip', type: '图片', visible: true, parentGroupId: 'group', opacity: 0.6,
        blendMode: 'screen', clipToBelow: true },
      { id: 'adjust', type: '调整图层', visible: true, opacity: 0.5, blendMode: 'color' }
    ];
    const adjustments = [{ layerId: 'adjust', nodes: [
      { kind: 'EXPOSURE', exposureEv: 0.35 },
      { kind: 'VIGNETTE', amount: -18, midpoint: 50, roundness: 0 }
    ] }];
    const full = renderF16LayerTreeTileReference(layers, width, height,
      [{ layerId: 'base', pixels: base }, { layerId: 'clip', pixels: clipped }],
      [{ layerId: 'group', coverage: groupMask }], adjustments,
      { originX: 0, originY: 0, frameWidth: width, frameHeight: height });
    const tiled = new Float32Array(full.length);
    for (let x = 0; x < width; x += 4) {
      const rect = { x, y: 0, width: Math.min(4, width - x), height };
      const tile = renderF16LayerTreeTileReference(layers, rect.width, rect.height,
        [{ layerId: 'base', pixels: extractRgba(base, width, rect) },
          { layerId: 'clip', pixels: extractRgba(clipped, width, rect) }],
        [{ layerId: 'group', coverage: extractCoverage(groupMask, width, rect) }], adjustments,
        { originX: x, originY: 0, frameWidth: width, frameHeight: height });
      for (let row = 0; row < height; row += 1) tiled.set(
        tile.subarray(row * rect.width * 4, (row + 1) * rect.width * 4),
        (row * width + x) * 4
      );
    }
    assert.deepEqual(tiled, full);
    assert.ok(full.some(value => value !== 0));
  });

  test('background keeps the legacy optional-# and AARRGGBB alpha contract', () => {
    const layers = [{ id: 'background', type: '背景', visible: true, opacity: 1,
      blendMode: 'normal', color: '80402010' }];
    const result = renderF16LayerTreeTileReference(layers, 1, 1, [], [], [],
      { originX: 0, originY: 0, frameWidth: 1, frameHeight: 1 });
    assert.equal(result[3], halfToFloat(floatToHalf(128 / 255)),
      '8-digit legacy colors store alpha first, not last');
  });
});
