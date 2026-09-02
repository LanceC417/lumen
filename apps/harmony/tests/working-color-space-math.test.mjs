import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  decodeSrgbRgba8888ToLinearRec2020F16,
  encodeLinearRec2020F16ToSrgbRgba8888,
  linearRec2020ToLinearSrgb,
  linearSrgbToLinearRec2020
} from '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';
import {
  isValidDocumentColorPipeline,
  LEGACY_SRGB_UNORM8_PIPELINE,
  LINEAR_REC2020_F16_DISPLAY_PIPELINE,
  LINEAR_REC2020_F16_PIPELINE,
  LINEAR_REC2020_F16_SCENE_PIPELINE,
  resolveDocumentInputReference,
  resolveDocumentColorPipeline
} from '../entry/src/main/ets/models/DocumentColorPipeline.ts';
import { Editor, projectStorage, session } from './helpers/data-safety-production.mjs';

function close(actual, expected, tolerance = 0.00001) {
  assert.ok(Math.abs(actual - expected) <= tolerance, `${actual} != ${expected}`);
}

describe('版本化项目工作色彩空间合同', () => {
  test('缺失字段保持旧版 sRGB 8-bit，不能隐式迁移', () => {
    assert.deepEqual(resolveDocumentColorPipeline(undefined), LEGACY_SRGB_UNORM8_PIPELINE);
    assert.equal(isValidDocumentColorPipeline(LEGACY_SRGB_UNORM8_PIPELINE), true);
    assert.equal(isValidDocumentColorPipeline(LINEAR_REC2020_F16_PIPELINE), true);
    assert.equal(isValidDocumentColorPipeline(LINEAR_REC2020_F16_DISPLAY_PIPELINE), true);
    assert.equal(isValidDocumentColorPipeline(LINEAR_REC2020_F16_SCENE_PIPELINE), true);
    assert.equal(resolveDocumentInputReference(undefined), 'DISPLAY_REFERRED');
    assert.equal(resolveDocumentInputReference(LINEAR_REC2020_F16_DISPLAY_PIPELINE),
      'DISPLAY_REFERRED');
    assert.equal(resolveDocumentInputReference(LINEAR_REC2020_F16_SCENE_PIPELINE),
      'SCENE_REFERRED');
    assert.throws(() => resolveDocumentInputReference(LINEAR_REC2020_F16_PIPELINE),
      /来源语义/);
  });

  test('拒绝标签和真实 transfer/sample 不一致的伪合同', () => {
    assert.equal(isValidDocumentColorPipeline({
      ...LINEAR_REC2020_F16_PIPELINE,
      transfer: 'SRGB_ENCODED'
    }), false);
    assert.throws(() => resolveDocumentColorPipeline({
      ...LEGACY_SRGB_UNORM8_PIPELINE,
      primaries: 'REC2020'
    }), /合同无效/);
    assert.equal(isValidDocumentColorPipeline({
      ...LINEAR_REC2020_F16_SCENE_PIPELINE,
      inputReference: undefined
    }), false);
    assert.equal(isValidDocumentColorPipeline({
      ...LINEAR_REC2020_F16_SCENE_PIPELINE,
      inputReference: 'AUTO_FROM_IMAGE_MAXIMUM'
    }), false);
  });

  test('F16 合同深拷贝、保存和重开均保留，调用方后续修改不污染快照', () => {
    const original = session('color-pipeline');
    original.document.colorPipeline = { ...LINEAR_REC2020_F16_SCENE_PIPELINE };
    const detached = Editor.cloneSession(original);
    original.document.colorPipeline.sampleType = 'UNORM8';
    assert.deepEqual(detached.document.colorPipeline, LINEAR_REC2020_F16_SCENE_PIPELINE);

    const storage = projectStorage();
    storage.Repository.saveProject(storage.context, detached);
    const restored = storage.Repository.loadProject(storage.context, detached.document.projectId);
    assert.ok(restored !== undefined);
    assert.deepEqual(restored.document.colorPipeline, LINEAR_REC2020_F16_SCENE_PIPELINE);
    assert.notEqual(restored.document.colorPipeline, detached.document.colorPipeline);
  });
});

describe('scene-linear Rec.2020 F16 工作边界', () => {
  test('D65 中性轴不偏色，sRGB 原色按标准矩阵进入 Rec.2020', () => {
    const neutral = linearSrgbToLinearRec2020(0.18, 0.18, 0.18);
    neutral.forEach(value => close(value, 0.18));
    const red = linearSrgbToLinearRec2020(1, 0, 0);
    close(red[0], 0.627403895934699);
    close(red[1], 0.069097289358232);
    close(red[2], 0.016391438875150);
  });

  test('矩阵往返保留宽范围有限线性分量，包括负数和超白', () => {
    const source = [1.4, -0.08, 0.37];
    const rec2020 = linearSrgbToLinearRec2020(source[0], source[1], source[2]);
    const restored = linearRec2020ToLinearSrgb(rec2020[0], rec2020[1], rec2020[2]);
    restored.forEach((value, index) => close(value, source[index]));
  });

  test('RGBA8 提升后以 F16 保存，只有显示编码边界量化', () => {
    const rgba = new Uint8Array([
      255, 32, 128, 255,
      14, 210, 77, 0
    ]);
    const working = decodeSrgbRgba8888ToLinearRec2020F16(rgba, 2, 1);
    assert.equal(working.pixels.byteLength, 16);
    assert.deepEqual(encodeLinearRec2020F16ToSrgbRgba8888(working.pixels, 2, 1), rgba);
  });

  test('F16 工作图保留超白，输出到 sRGB 8-bit 时才钳制', () => {
    const working = new Uint16Array([
      0x3E00, 0x3E00, 0x3E00, 0x3C00
    ]);
    assert.deepEqual(
      encodeLinearRec2020F16ToSrgbRgba8888(working, 1, 1),
      new Uint8Array([255, 255, 255, 255])
    );
  });

  test('尺寸不匹配立即失败，不越界读取像素', () => {
    assert.throws(
      () => decodeSrgbRgba8888ToLinearRec2020F16(new Uint8Array(7), 2, 1),
      /尺寸无效/
    );
    assert.throws(
      () => encodeLinearRec2020F16ToSrgbRgba8888(new Uint16Array(4), 0, 1),
      /尺寸无效/
    );
  });
});
