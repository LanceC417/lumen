import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { f16LayerRecipeIdentity } from
  '../entry/src/main/ets/services/render/F16LayerRecipeMath.ts';
import { applyLayerRasterColorEvidence } from '../entry/src/main/ets/models/EditorLayerTypes.ts';
import { production, memoryTextDisk } from './helpers/data-safety-production.mjs';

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
