import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { f16LayerRecipeIdentity } from
  '../entry/src/main/ets/services/render/F16LayerRecipeMath.ts';
import { applyLayerRasterColorEvidence } from '../entry/src/main/ets/models/EditorLayerTypes.ts';
import { production, memoryTextDisk } from './helpers/data-safety-production.mjs';
import { editorMath, f16Fixture, layer } from './helpers/f16-canvas-fixture.mjs';

const F16_TILE_CACHE_MAXIMUM_IDENTITY_CHARS = 16384;

function builtInSizedLut(size, mutateIndex) {
  const data = Array.from({ length: size * size * size * 3 }, (_, i) => (i % 256) / 255);
  if (mutateIndex !== undefined) data[mutateIndex] = 1 - data[mutateIndex];
  return {
    title: 'Lumen · 自然风光', size, domainMinimum: [0, 0, 0], domainMaximum: [1, 1, 1],
    colorSpaceHint: 'sRGB', data
  };
}

describe('2026-09-05 审核修复回归', () => {
  test('A01：内置 17³ LUT 的配方身份必须有界，且单个采样变化仍使缓存失效', () => {
    const identity = f16LayerRecipeIdentity(
      [{ kind: 'CUBE_LUT', data: builtInSizedLut(17), strength: 0.8 }]);
    assert.ok(identity.length <= F16_TILE_CACHE_MAXIMUM_IDENTITY_CHARS,
      `配方身份 ${identity.length} 字符超过缓存上限`);
    const mutated = f16LayerRecipeIdentity(
      [{ kind: 'CUBE_LUT', data: builtInSizedLut(17, 5000), strength: 0.8 }]);
    assert.notEqual(identity, mutated, 'LUT 内容变化必须改变身份');
    // 33³ 也必须落在上限内，防止未来更大的内置 LUT 重新触发硬失败。
    assert.ok(f16LayerRecipeIdentity(
      [{ kind: 'CUBE_LUT', data: builtInSizedLut(33), strength: 1 }]
    ).length <= F16_TILE_CACHE_MAXIMUM_IDENTITY_CHARS);
  });

  test('A01：摘要必须覆盖解析器允许的完整 -16…16 采样范围，不得截断后碰撞', () => {
    // CubeLutMath 允许 -16…16。摘要若先钳制到某个更窄区间，全 9 与全 10 这类
    // 合法且不同的 LUT 会得到同一缓存身份，从而复用彼此的预览/导出像素。
    const uniform = (value) => ({
      title: 'uniform', size: 2, domainMinimum: [0, 0, 0], domainMaximum: [1, 1, 1],
      colorSpaceHint: 'sRGB', data: Array.from({ length: 2 * 2 * 2 * 3 }, () => value)
    });
    const identities = new Set();
    for (const value of [-16, -12, -10, -9, -8, -0.5, 0, 0.5, 8, 9, 10, 12, 16]) {
      identities.add(f16LayerRecipeIdentity([{ kind: 'CUBE_LUT', data: uniform(value), strength: 1 }]));
    }
    assert.equal(identities.size, 13, '合法采样值范围内出现了缓存身份碰撞');
    // 极小差异同样必须区分，避免量化步长再次引入碰撞。
    assert.notEqual(
      f16LayerRecipeIdentity([{ kind: 'CUBE_LUT', data: uniform(9), strength: 1 }]),
      f16LayerRecipeIdentity([{ kind: 'CUBE_LUT', data: uniform(9 + 1e-9), strength: 1 }])
    );
  });

  test('A02：合成预览栅格按文档真实比例编码，不再压成固定 3:2', async () => {
    const requests = [];
    const disk = memoryTextDisk();
    const Preview = production('services/render/CanvasCompositePreviewService.ets',
      'CanvasCompositePreviewService', {
        fileIo: disk.fileIo,
        CanvasExportService: {
          async renderCanvas(_session, path, settings) {
            requests.push({ width: settings.width, height: settings.height });
            disk.write(path, 'PNG');
          }
        }
      });
    const sizes = [[4000, 4000, 1], [3000, 4000, 0.75], [6000, 4000, 1.5]];
    for (const [width, height] of sizes) {
      const token = Preview.createToken(1);
      try {
        await Preview.render({}, { document: { width, height, layers: [] } }, 320, token);
      } catch (_error) {
        // 内存替身不产生真实 PNG；本用例只断言尺寸决策，编码失败不影响判定。
      }
    }
    assert.equal(requests.length, sizes.length);
    for (let index = 0; index < sizes.length; index += 1) {
      const expected = sizes[index][2];
      const actual = requests[index].width / requests[index].height;
      assert.ok(Math.abs(actual - expected) < 0.02,
        `${sizes[index][0]}×${sizes[index][1]} 的预览比例为 ${actual}，应为 ${expected}`);
    }
  });

  test('A03：隐藏剪贴基底后上层剪贴内容必须不可见', async () => {
    const fixture = f16Fixture();
    const baseLayer = layer('hidden-base', { visible: false });
    const clip = layer('clip', { clipToBelow: true });
    fixture.raster(baseLayer.assetUri, [1, 1, 1, 1]);
    fixture.raster(clip.assetUri, [1, 0, 0, 1]);
    const layers = [baseLayer, clip];
    const visible = editorMath.collectEffectivelyVisibleLayerIndexes(layers).map((i) => layers[i]);
    assert.deepEqual(visible.map((item) => item.id), ['clip']);
    // 对照：基底仍可见但不透明度为 0 时，剪贴结果本来就应为空。
    const control = await fixture.render([{ ...baseLayer, visible: true, opacity: 0 }, clip]);
    assert.equal(control.pixels[3], 0);
    const result = await fixture.render(visible);
    assert.equal(result.pixels[3], 0, '缺失剪贴基底不能被解释成“不需要剪贴”');
  });

  test('A04：零不透明度的调整图层与其父组不得改变输出高光', async () => {
    const white = layer('white');
    const fixture = f16Fixture();
    fixture.raster(white.assetUri, [1, 1, 1, 1]);
    const baseline = await fixture.render([white]);
    assert.equal(baseline.pixels[0], 255);
    const brighten = {
      ...layer('exposure'), type: '调整图层', assetUri: '',
      adjustments: { ...white.adjustments, exposure: 2 }
    };
    const zeroOpacity = await fixture.render([white, { ...brighten, opacity: 0 }]);
    assert.equal(zeroOpacity.pixels[0], 255, '不透明度为 0 的调整层不得压暗全帧高光');
    const group = { ...layer('group'), type: '图层组', assetUri: '', opacity: 0 };
    const inGroup = await fixture.render(
      [white, group, { ...brighten, parentGroupId: group.id }]);
    assert.equal(inGroup.pixels[0], 255, '零不透明度父组内的调整层同样不得改变高光');
  });

  test('A05：栅格替换不提供证据时必须清空旧素材的线性认证', () => {
    const layer = {
      rawWorkingPrecision: 'RGBA_F16', rawWorkingPrimaries: 'REC2020_D65',
      rawWorkingTransfer: 'SCENE_LINEAR', rawWorkingProfileId: 'IMAGEKIT_LINEAR_BT2020_V1',
      rawWorkingProfileVerified: true
    };
    applyLayerRasterColorEvidence(layer, undefined);
    for (const key of Object.keys(layer)) {
      assert.equal(layer[key], undefined, `${key} 未被清空，8 位产物会继承旧认证`);
    }
    applyLayerRasterColorEvidence(layer, { precision: 'PNG_RGBA_8888', profileVerified: false });
    assert.equal(layer.rawWorkingPrecision, 'PNG_RGBA_8888');
    assert.equal(layer.rawWorkingProfileVerified, false);
    assert.equal(layer.rawWorkingTransfer, undefined);
  });
});
