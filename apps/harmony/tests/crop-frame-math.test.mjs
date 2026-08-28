import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  cropFrameFromMargins,
  cropMarginsFromFrame,
  cropOutputSize,
  moveCropFrame,
  resizeCropFrame
} from '../entry/src/main/ets/models/CropFrameMath.ts';

describe('画布裁切框数学', () => {
  test('几何四边 margin 与可见裁切框可以无损互换', () => {
    const frame = cropFrameFromMargins({ left: 0.12, top: 0.08, right: 0.17, bottom: 0.21 });
    assert.deepEqual(frame, { left: 0.12, top: 0.08, right: 0.83, bottom: 0.79 });
    assert.deepEqual(cropMarginsFromFrame(frame), {
      left: 0.12, top: 0.08, right: 0.17000000000000004, bottom: 0.20999999999999996
    });
  });

  test('自由拖动单边不会改变另外三边且始终保留最小可见区域', () => {
    const start = { left: 0.1, top: 0.1, right: 0.9, bottom: 0.9 };
    assert.deepEqual(resizeCropFrame(start, 'left', 0.2, 0), {
      left: 0.30000000000000004, top: 0.1, right: 0.9, bottom: 0.9
    });
    const clamped = resizeCropFrame(start, 'left', 2, 0);
    assert.ok(clamped.right - clamped.left >= 0.039999);
    assert.equal(clamped.right, 0.9);
  });

  test('拖动框内只移动取景范围并阻止框离开图片', () => {
    const moved = moveCropFrame({ left: 0.2, top: 0.25, right: 0.8, bottom: 0.75 }, 0.5, -0.5);
    assert.deepEqual(moved, { left: 0.3999999999999999, top: 0, right: 1, bottom: 0.5 });
  });

  test('比例锁定以照片像素宽高比而不是归一化坐标为准', () => {
    const resized = resizeCropFrame(
      { left: 0.1, top: 0.1, right: 0.9, bottom: 0.9 },
      'bottom-right', -0.15, -0.05, 1, 1.5
    );
    const normalizedWidth = resized.right - resized.left;
    const normalizedHeight = resized.bottom - resized.top;
    assert.ok(Math.abs(normalizedWidth * 1.5 / normalizedHeight - 1) < 1e-9);
    assert.ok(Math.abs(resized.left - 0.1) < 1e-9);
    assert.ok(Math.abs(resized.top - 0.1) < 1e-9);
  });

  test('应用裁切同步改变文档像素尺寸并计入旋转后的外接范围', () => {
    assert.deepEqual(cropOutputSize(4000, 3000, {
      left: 0.1, top: 0.2, right: 0.15, bottom: 0.1
    }), { width: 3000, height: 2100 });
    assert.deepEqual(cropOutputSize(4000, 3000, {
      left: 0.1, top: 0.2, right: 0.15, bottom: 0.1
    }, 90), { width: 2100, height: 3000 });
  });
});
