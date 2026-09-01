import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import {
  applyCubeLutToRgba,
  cubeLutFingerprint,
  parseCubeLut,
  sampleCubeLut
} from '../entry/src/main/ets/services/render/CubeLutMath.ts';
import test, { describe } from 'node:test';

describe('cube lut math', () => {
test('cube lut math 模块行为保持稳定', () => {
  const identityText = `
  # LUMEN_COLOR_SPACE: sRGB
  TITLE "Identity 2"
  LUT_3D_SIZE 2
  DOMAIN_MIN 0 0 0
  DOMAIN_MAX 1 1 1
  0 0 0
  1 0 0
  0 1 0
  1 1 0
  0 0 1
  1 0 1
  0 1 1
  1 1 1
  `;

  const identity = parseCubeLut(identityText);
  assert.equal(identity.title, 'Identity 2');
  assert.equal(identity.size, 2);
  assert.equal(identity.colorSpaceHint, 'sRGB');
  assert.deepEqual(identity.domainMinimum, [0, 0, 0]);
  assert.deepEqual(identity.domainMaximum, [1, 1, 1]);
  const interpolated = sampleCubeLut(identity, 0.25, 0.5, 0.75);
  assert.ok(Math.abs(interpolated[0] - 0.25) < 1e-12);
  assert.ok(Math.abs(interpolated[1] - 0.5) < 1e-12);
  assert.ok(Math.abs(interpolated[2] - 0.75) < 1e-12);

  // DOMAIN 会先把输入映射到立方体坐标，超出范围的值钳制到边界。
  const remapped = parseCubeLut(identityText.replace('DOMAIN_MIN 0 0 0', 'DOMAIN_MIN -1 -1 -1'));
  assert.deepEqual(sampleCubeLut(remapped, -1, 0, 1), [0, 0.5, 1]);
  assert.deepEqual(sampleCubeLut(remapped, -5, 5, 1), [0, 1, 1]);

  // strength=0 必须在任何校验、文件读取或取整之前旁路，逐字节完全不变。
  const zeroPixels = new Uint8Array([1, 2, 3, 4, 254, 128, 0, 77]);
  const zeroSnapshot = new Uint8Array(zeroPixels);
  applyCubeLutToRgba(zeroPixels, undefined, 0);
  assert.deepEqual(zeroPixels, zeroSnapshot);

  const inverseText = `
  LUT_3D_SIZE 2
  1 1 1
  0 1 1
  1 0 1
  0 0 1
  1 1 0
  0 1 0
  1 0 0
  0 0 0
  `;
  const inverse = parseCubeLut(inverseText);
  const halfPixels = new Uint8Array([51, 102, 153, 37]);
  applyCubeLutToRgba(halfPixels, inverse, 0.5);
  assert.deepEqual(Array.from(halfPixels), [128, 128, 128, 37]);
  const fullPixels = new Uint8Array([0, 64, 255, 19]);
  applyCubeLutToRgba(fullPixels, inverse, 1);
  assert.deepEqual(Array.from(fullPixels), [255, 191, 0, 19]);

  assert.match(cubeLutFingerprint(identity), /^fnv1a32-[0-9a-f]{8}$/);
  assert.equal(cubeLutFingerprint(identity), cubeLutFingerprint(parseCubeLut(identityText)));
  assert.notEqual(cubeLutFingerprint(identity), cubeLutFingerprint(inverse));

  assert.throws(() => parseCubeLut(''), /文件为空/);
  assert.throws(() => parseCubeLut('LUT_1D_SIZE 2\n0 0 0\n1 1 1'), /不支持 1D LUT/);
  assert.throws(() => parseCubeLut('LUT_3D_SIZE 1\n0 0 0'), /维度必须/);
  assert.throws(() => parseCubeLut('LUT_3D_SIZE 66\n0 0 0'), /维度必须/);
  assert.throws(() => parseCubeLut('LUT_3D_SIZE 2\n0 0 0'), /数据量不匹配/);
  assert.throws(() => parseCubeLut('LUT_3D_SIZE 2\nFOO 1 2'), /非法数值/);
  assert.throws(() => parseCubeLut(identityText.replace('DOMAIN_MAX 1 1 1', 'DOMAIN_MAX 0 1 1')), /必须大于/);
  assert.throws(() => parseCubeLut(identityText.replace('1 1 1\n', 'NaN 1 1\n')), /非法数值/);
  assert.throws(() => parseCubeLut(identityText.replace('# LUMEN_COLOR_SPACE: sRGB',
    '# LUMEN_COLOR_SPACE: sRGB\n# COLOR_SPACE DisplayP3')), /冲突的色彩空间/);
});

test('Lumen 内置风格是真实 17³ 数据并与外部 3D cube 共用数学合同', () => {
  const code = readFileSync(new URL(
    '../entry/src/main/ets/services/editor/CubeLutRepositoryService.ets', import.meta.url
  ), 'utf8');
  const body = code.slice(code.indexOf('export class CubeLutRepositoryService')).replace('export class', 'class');
  const Repository = new Function(`${stripTypeScriptTypes(body)}; return CubeLutRepositoryService;`)();
  for (const style of ['natural', 'golden-hour', 'blue-hour']) {
    const data = Repository.createBuiltInData(style, 17);
    assert.equal(data.length, 17 ** 3 * 3);
    assert.ok(data.every(value => Number.isFinite(value) && value >= 0 && value <= 1));
    assert.deepEqual(data, Repository.createBuiltInData(style, 17), '内置配方必须可重复生成');
  }
  assert.match(code, /builtIn: true/);
  assert.match(code, /assertValidCubeLutData\(mathData\)/);
  assert.match(code, /Lumen 内置 LUT 不能删除/);
});
});
