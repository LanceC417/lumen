import assert from 'node:assert/strict';
import test, { describe } from 'node:test';
import {
  clampDesktopZoom,
  fitEditorCanvasScale,
  resolveEditorCanvasFrame,
  resolveEditorDockWidth,
  resolveEditorInspectorWidth,
  resolveResponsiveModalDimension,
  resolveDesktopAxisMotion,
  zoomDesktopViewportAroundPointer
} from '../entry/src/main/ets/services/editor/DesktopInputMath.ts';

describe('desktop input math', () => {
test('desktop and Pad layout math keeps zoom, pan and responsive bounds stable', () => {
assert.equal(clampDesktopZoom(0.01), 0.25);
assert.equal(clampDesktopZoom(2), 2);
assert.equal(clampDesktopZoom(12), 4);
assert.equal(fitEditorCanvasScale(1350, 900), 1.5);
assert.equal(fitEditorCanvasScale(900, 500), 5 / 6);
assert.deepEqual(resolveEditorCanvasFrame(1400, 920, 340, true), {
  fitScale: 1024 / 900,
  centerOffsetX: -176,
  centerOffsetY: -6
});
assert.deepEqual(resolveEditorCanvasFrame(1400, 920, 340, false), {
  fitScale: 764 / 600,
  centerOffsetX: 0,
  centerOffsetY: -6
});
assert.equal(resolveEditorInspectorWidth(1350), 330.75);
assert.equal(resolveEditorInspectorWidth(800), 288);
assert.equal(resolveEditorDockWidth(900, false), 480);
assert.equal(resolveEditorDockWidth(900, true), 760);
assert.equal(resolveResponsiveModalDimension(900, 800, 48, 240), 752);
assert.equal(resolveResponsiveModalDimension(300, 200, 48, 240), 240);

const original = { zoom: 1, offsetX: 24, offsetY: -18 };
const pointer = { x: 700, y: 180 };
const panel = { width: 1200, height: 800 };
const zoomed = zoomDesktopViewportAroundPointer(
  original,
  2,
  pointer.x,
  pointer.y,
  panel.width,
  panel.height
);
const beforeDocumentX = (pointer.x - panel.width / 2 - original.offsetX) / original.zoom;
const beforeDocumentY = (pointer.y - panel.height / 2 - original.offsetY) / original.zoom;
const afterDocumentX = (pointer.x - panel.width / 2 - zoomed.offsetX) / zoomed.zoom;
const afterDocumentY = (pointer.y - panel.height / 2 - zoomed.offsetY) / zoomed.zoom;
assert.ok(Math.abs(beforeDocumentX - afterDocumentX) < 1e-9);
assert.ok(Math.abs(beforeDocumentY - afterDocumentY) < 1e-9);

assert.deepEqual(resolveDesktopAxisMotion(1, 0, 24, false, false, 1), {
  panX: 0,
  panY: -24,
  zoomFactor: 1
});
assert.deepEqual(resolveDesktopAxisMotion(1, 0, 24, false, true, 1), {
  panX: -24,
  panY: 0,
  zoomFactor: 1
});
assert.ok(resolveDesktopAxisMotion(-1, 0, 24, true, false, 1).zoomFactor > 1);
assert.ok(resolveDesktopAxisMotion(1, 0, 24, true, false, 1).zoomFactor < 1);
assert.deepEqual(resolveDesktopAxisMotion(99, 99, 1000, false, false, 1), {
  panX: -144,
  panY: -144,
  zoomFactor: 1
});
assert.deepEqual(resolveDesktopAxisMotion(0, 0, undefined, false, false, 1.5), {
  panX: 0,
  panY: 0,
  zoomFactor: 1.38
});
});
});
