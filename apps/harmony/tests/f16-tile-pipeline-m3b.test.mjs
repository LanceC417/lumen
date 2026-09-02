import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';
import { F16AdjustmentGraphMath as Graph } from
  '../entry/src/main/ets/services/render/F16AdjustmentGraphMath.ts';
import {
  M3B_F16_RGBA_BYTES_PER_PIXEL,
  createF16TileCacheBaseIdentity,
  createF16TileCacheEntryIdentity,
  createF16TilePlan,
  renderF16TileReference,
  requiredF16TileHalo
} from '../entry/src/main/ets/services/render/F16TilePipelineMath.ts';
import { floatToHalf } from '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';

function encodePattern(width, height) {
  const values = new Uint16Array(width * height * 4);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const offset = (y * width + x) * 4;
      const superwhite = ((x * 17 + y * 29) % 131) === 0 ? 4 : 0;
      values[offset] = floatToHalf(-0.04 + x / Math.max(1, width - 1) * 1.05 + superwhite);
      values[offset + 1] = floatToHalf(0.03 + y / Math.max(1, height - 1) * 0.92);
      values[offset + 2] = floatToHalf(0.06 + ((x * 3 + y * 5) % 37) / 36 * 0.88);
      values[offset + 3] = floatToHalf((x + y) % 23 === 0 ? 0 : ((x + y) % 11 === 0 ? 0.5 : 1));
    }
  }
  return values;
}

function extractTile(source, frameWidth, rect) {
  const result = new Uint16Array(rect.width * rect.height * 4);
  for (let y = 0; y < rect.height; y += 1) {
    const sourceOffset = ((rect.y + y) * frameWidth + rect.x) * 4;
    result.set(source.subarray(sourceOffset, sourceOffset + rect.width * 4), y * rect.width * 4);
  }
  return result;
}

function writeCore(destination, frameWidth, tile, core) {
  for (let y = 0; y < tile.core.height; y += 1) {
    const targetOffset = ((tile.core.y + y) * frameWidth + tile.core.x) * 4;
    const sourceOffset = y * tile.core.width * 4;
    destination.set(core.subarray(sourceOffset, sourceOffset + tile.core.width * 4), targetOffset);
  }
}

const spatialNodes = [
  { kind: 'EXPOSURE', exposureEv: 0.35 },
  { kind: 'VIGNETTE', amount: -34, midpoint: 57, roundness: 18 },
  { kind: 'SPATIAL_DETAIL', texture: 35, clarity: 22, sharpening: 31, noiseReduction: 17 },
  { kind: 'GRADIENT_SMOOTHING', strength: 44 },
  { kind: 'SOFT_GLOW', strength: 38 },
  { kind: 'HIGHLIGHT_BLOOM', strength: 51 }
];

describe('M3B F16 tile/storage boundary foundation', () => {
  test('halo sums consecutive neighborhood support and 32/50MP plans stay bounded without full raster allocation', () => {
    assert.equal(requiredF16TileHalo(spatialNodes), 10);
    const plan32 = createF16TilePlan(8000, 4000, spatialNodes);
    assert.equal(plan32.fullFrameInputBytes, 32_000_000 * M3B_F16_RGBA_BYTES_PER_PIXEL);
    assert.equal(plan32.fullFrameOutputBytes, 32_000_000 * M3B_F16_RGBA_BYTES_PER_PIXEL);
    assert.equal(plan32.storageBoundary, 'F16_TILE_OR_CACHE_ONLY');
    assert.equal(plan32.computationBoundary, 'FLOAT32_FUSED_NODE_SEQUENCE');
    assert.ok(plan32.maximumTileWorkingBytes < 8 * 1024 * 1024);
    const plan50 = createF16TilePlan(10000, 5000, spatialNodes);
    assert.equal(plan50.fullFrameInputBytes, 400_000_000);
    assert.equal(plan50.fullFrameOutputBytes, 400_000_000);
    assert.ok(plan50.maximumTileWorkingBytes < 8 * 1024 * 1024);
    assert.ok(plan50.tiles.length > plan32.tiles.length);
    assert.throws(() => createF16TilePlan(10000, 5001, spatialNodes), /50MP/);
    assert.throws(() => createF16TilePlan(100, 100, spatialNodes, 32), /64\.\.\.512/);
  });

  test('halo tiles equal one full Float32-fused render bit for bit, including global vignette coordinates', () => {
    const width = 139, height = 97;
    const source = encodePattern(width, height);
    const expected = Graph.quantizeFloat32(Graph.renderFloat32(source, width, height, spatialNodes));
    const actual = new Uint16Array(source.length);
    const plan = createF16TilePlan(width, height, spatialNodes, 64);
    for (const tile of plan.tiles) {
      const sourceTile = extractTile(source, width, tile.source);
      const core = renderF16TileReference(sourceTile, tile, spatialNodes);
      writeCore(actual, width, tile, core);
    }
    assert.deepEqual(actual, expected);
  });

  test('cancellation discards a completed tile before publication and invalid global contexts are rejected', () => {
    const width = 70, height = 66;
    const source = encodePattern(width, height);
    const tile = createF16TilePlan(width, height, spatialNodes, 64).tiles[0];
    const sourceTile = extractTile(source, width, tile.source);
    const before = sourceTile.slice();
    let reads = 0;
    const cancelAfterCompute = {
      get cancelled() {
        reads += 1;
        return reads > 1;
      }
    };
    assert.throws(() => renderF16TileReference(
      sourceTile, tile, spatialNodes, cancelAfterCompute
    ), /已取消/);
    assert.deepEqual(sourceTile, before);
    assert.throws(() => Graph.renderFloat32(source, width, height, [], {
      originX: 1, originY: 0, frameWidth: width, frameHeight: height
    }), /全局坐标/);
  });

  test('implementation source freezes Float32 node fusion and a single post-core F16 storage boundary', () => {
    const source = readFileSync(new URL(
      '../entry/src/main/ets/services/render/F16TilePipelineMath.ts', import.meta.url
    ), 'utf8');
    assert.match(source, /renderFloat32/);
    assert.match(source, /quantizeFloat32\(core\)/);
    assert.doesNotMatch(source, /\.renderF16\(/);
  });

  test('persistent cache identity changes with tile, halo, gain and pixel algorithm versions', () => {
    const input = {
      sourceIdentity: 'asset|42',
      sourceReadIdentity: 'EXACT_REGION_DECODE|8000x4000',
      geometryIdentity: '{"rotationDegrees":0}',
      recipeIdentity: 'recipe|7',
      colorPipelineIdentity: 'LINEAR_REC2020_F16|2|DISPLAY_REFERRED',
      outputProfileId: 'sRGB',
      outputMappingVersion: 'OKLAB_CHROMA_SHOULDER_V3',
      geometryMappingVersion: 'GEOMETRY_EXACT_INVERSE_BOUNDS_V1',
      blendAdapterVersion: 'EXTENDED_SRGB_FINITE_GAIN_V1',
      layerCompositeVersion: 'F16_EXTENDED_SRGB_SOURCE_OVER_V2',
      tileExecutorVersion: 'F16_CANVAS_TILE_OUTPUT_V1',
      tileSize: 256,
      haloPixels: 10,
      recipePeakGain: 2,
      frameWidth: 8000,
      frameHeight: 4000
    };
    const base = createF16TileCacheBaseIdentity(input);
    for (const changed of [
      { tileSize: 128 }, { haloPixels: 9 }, { recipePeakGain: 2.1 },
      { outputMappingVersion: 'OKLAB_CHROMA_SHOULDER_V4' },
      { geometryMappingVersion: 'GEOMETRY_EXACT_INVERSE_BOUNDS_V2' },
      { blendAdapterVersion: 'EXTENDED_SRGB_FINITE_GAIN_V2' },
      { layerCompositeVersion: 'F16_EXTENDED_SRGB_SOURCE_OVER_V3' },
      { tileExecutorVersion: 'F16_CANVAS_TILE_OUTPUT_V2' },
      { sourceReadIdentity: 'RESIZED_PIXEL_MAP|8000x4000' },
      { geometryIdentity: '{"rotationDegrees":1}' },
      { frameWidth: 4000 }, { frameHeight: 2000 }
    ]) {
      assert.notEqual(createF16TileCacheBaseIdentity({ ...input, ...changed }), base);
    }
    assert.notEqual(
      createF16TileCacheEntryIdentity(base, { x: 0, y: 0, width: 256, height: 256 }),
      createF16TileCacheEntryIdentity(base, { x: 256, y: 0, width: 256, height: 256 })
    );
  });
});
