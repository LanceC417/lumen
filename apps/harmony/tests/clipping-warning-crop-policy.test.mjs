import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';

const histogram = readFileSync(new URL(
  '../entry/src/main/ets/services/render/EditorHistogramService.ets', import.meta.url
), 'utf8');
const canvas = readFileSync(new URL(
  '../entry/src/main/ets/components/LumenEditorCanvasLayer.ets', import.meta.url
), 'utf8');

describe('裁切后的直方图与溢出警告', () => {
  test('统计与警告图必须先应用几何裁切，再应用调色', () => {
    const geometry = histogram.indexOf('GeometryPipelineService.transformRgba');
    const adjustment = histogram.indexOf('AdjustmentPipelineService.applyToPixels');
    const histogramCreate = histogram.indexOf('createLuminanceHistogram(pixels)');
    assert.ok(geometry >= 0);
    assert.ok(geometry < adjustment);
    assert.ok(adjustment < histogramCreate);
    assert.match(histogram, /writeWarningOverlay\(\s*shadowWarningUri, pixels, width, height, false/);
    assert.match(histogram, /writeWarningOverlay\(\s*highlightWarningUri, pixels, width, height, true/);
  });

  test('警告图和边框只覆盖有效输出画面，不再铺满逻辑画布', () => {
    assert.match(canvas, /documentFrameWidth/);
    assert.match(canvas, /documentFrameHeight/);
    assert.match(canvas, /documentFrameX/);
    assert.match(canvas, /documentFrameY/);
    assert.doesNotMatch(canvas, /shadowClippingWarningUri\)\.width\(900\)\.height\(600\)/);
    assert.doesNotMatch(canvas, /highlightClippingWarningUri\)\.width\(900\)\.height\(600\)/);
  });
});
