import assert from 'node:assert/strict';
import fs from 'node:fs';
import test, { describe } from 'node:test';

const controllerSource = fs.readFileSync(
  new URL('../entry/src/main/ets/services/editor/EditorCanvasExportController.ets', import.meta.url),
  'utf8'
);
const rendererSource = fs.readFileSync(
  new URL('../entry/src/main/ets/services/render/CanvasExportService.ets', import.meta.url),
  'utf8'
);
describe('single export cancellation policy', () => {
test('单张导出取消可穿透渲染检查点且不会覆盖或删除既有目标', () => {
  assert.match(controllerSource, /renderCanvas\([\s\S]*checkedProgress, isCancelled/);
  assert.match(controllerSource, /所选位置已有同名文件；Lumen 不会覆盖原文件/);
  assert.doesNotMatch(controllerSource, /fileIo\.unlinkSync\(destinationUri\)/);
  assert.doesNotMatch(controllerSource, /deleteToTrash\(destinationUri\)/);
  assert.doesNotMatch(controllerSource, /destinationUri[\s\S]{0,180}OpenMode\.TRUNC/);
  assert.match(rendererSource, /assertNotCancelled\(isCancelled\)/);
  assert.match(rendererSource, /setTimeout\(resolve, 1\)/);
  assert.ok(
    controllerSource.indexOf('CanvasExportService.renderCanvas(') <
      controllerSource.indexOf('ImportService.pickExportDestination('),
    '应先在应用缓存完成可取消渲染，再打开系统目标选择器，避免取消时留下空文件'
  );
});
});
