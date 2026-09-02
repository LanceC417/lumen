import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  LOCAL_REPAIR_V2_ALGORITHM_VERSION,
  buildLocalRepairV2MigrationChoice,
  createLocalRepairV2BenchmarkSet,
  executeLocalRepairV2,
  evaluateLocalRepairV2Benchmark,
  planLocalRepairV2Tiles,
  repairRgba8888V2
} from '../entry/src/main/ets/services/editor/LocalRepairV2Math.ts';

function fixture(width = 24, height = 16) {
  const pixels = new Uint8Array(width * height * 4);
  const mask = new Uint8Array(width * height);
  for (let y = 0; y < height; y += 1) for (let x = 0; x < width; x += 1) {
    const offset = (y * width + x) * 4;
    pixels[offset] = (x * 9 + y * 3) % 256;
    pixels[offset + 1] = (y * 11 + 17) % 256;
    pixels[offset + 2] = (x * 5 + y * 7) % 256;
    pixels[offset + 3] = 255;
  }
  mask[8 * width + 12] = 255;
  mask[8 * width + 13] = 255;
  return { pixels, mask, width, height };
}

function input(value, seed = 42) {
  return { ...value, seed, sourceAssetVersion: 'asset-v7', targetLayerVersion: 'layer-v3',
    recipeFingerprint: 'recipe-v2', maskFingerprint: 'mask-v4', candidateCount: 128, patchRadius: 1 };
}

describe('局部修复 v2 CPU 参考与 R1-R4 合同', () => {
  test('有限补丁搜索可重放、保留已知像素且保存完整 provenance', () => {
    const value = fixture();
    const first = repairRgba8888V2(input(value));
    const second = repairRgba8888V2(input({ ...value, pixels: new Uint8Array(value.pixels) }));
    assert.equal(first.status, 'COMPLETE');
    assert.deepEqual(first.pixels, second.pixels);
    assert.equal(first.provenance.algorithmVersion, LOCAL_REPAIR_V2_ALGORITHM_VERSION);
    assert.equal(first.provenance.repairModelVersion, 2);
    assert.equal(first.provenance.seed, 42);
    assert.equal(first.provenance.maskFingerprint, 'mask-v4');
    for (let index = 0; index < value.mask.length; index += 1) if (value.mask[index] === 0) {
      assert.deepEqual(first.pixels.slice(index * 4, index * 4 + 4), value.pixels.slice(index * 4, index * 4 + 4));
    }
    assert.equal(first.repairedPixelCount, 2);
  });

  test('透明隐藏 RGB 不参与来源候选，无法找到来源时 fail closed', () => {
    const value = fixture(9, 9);
    value.pixels[(4 * 9 + 4) * 4 + 3] = 0;
    value.pixels[(4 * 9 + 4) * 4] = 255;
    value.mask[4 * 9 + 4] = 255;
    const result = repairRgba8888V2(input(value, 7));
    assert.equal(result.status, 'COMPLETE');
    assert.equal(result.pixels[(4 * 9 + 4) * 4 + 3], 0);
    const impossible = fixture(5, 5);
    impossible.mask.fill(255);
    assert.throws(() => repairRgba8888V2(input(impossible)), /没有足够的已知来源/);
  });

  test('R1 基准集记录确定性与已知区域指标，不以单一 PSNR 冒充质量', () => {
    const cases = createLocalRepairV2BenchmarkSet();
    assert.equal(cases.length, 8);
    const report = evaluateLocalRepairV2Benchmark(input(cases[0]), cases[0].expectedKnownPixelCount, cases[0].id);
    assert.equal(report.deterministic, true);
    assert.equal(report.knownPixelsPreserved, true);
    assert.ok(report.repairedPixelCount > 0);
    assert.ok(Number.isFinite(report.boundaryGradientError));
  });

  test('R3 GPU 未取得设备证据时显式回退 CPU，仍共享同一模型与 tile 身份', () => {
    const value = fixture();
    const result = executeLocalRepairV2(input(value), { backend: 'GPU', gpuAvailable: false, tileSize: 32, halo: 10 });
    assert.equal(result.backendUsed, 'CPU_REFERENCE');
    assert.equal(result.gpuFallback, true);
    assert.equal(result.tilePlan.tiles.length, 1);
    assert.equal(result.provenance.algorithmVersion, LOCAL_REPAIR_V2_ALGORITHM_VERSION);
  });

  test('R3 tile 规划身份包含尺寸、tile 与 halo，顺序稳定', () => {
    const plan = planLocalRepairV2Tiles(203, 137, 64, 10);
    assert.equal(plan.tiles.length, 12);
    assert.equal(plan.tiles[0].identity, 'repair-v2:203x137:tile=64:halo=10:0,0,64,64');
    assert.equal(plan.tiles.at(-1).identity, 'repair-v2:203x137:tile=64:halo=10:192,128,11,9');
    assert.notEqual(plan.identity, planLocalRepairV2Tiles(203, 137, 64, 11).identity);
  });

  test('R4 旧 v1 不自动迁移，用户选择必须显式确认且可撤销', () => {
    const keep = buildLocalRepairV2MigrationChoice('keep-v1');
    const apply = buildLocalRepairV2MigrationChoice('apply-v2');
    assert.equal(keep.kind, 'KEEP_V1');
    assert.equal(apply.kind, 'APPLY_V2');
    assert.equal(keep.requiresConfirmation, true);
    assert.equal(apply.requiresConfirmation, true);
    assert.match(apply.warning, /可撤销/);
  });
});
