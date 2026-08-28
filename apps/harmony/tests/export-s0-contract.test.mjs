import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';

const settings = readFileSync(new URL(
  '../entry/src/main/ets/components/LumenEditorExportDialog.ets', import.meta.url
), 'utf8');
const completion = readFileSync(new URL(
  '../entry/src/main/ets/components/LumenExportDeliveryDialog.ets', import.meta.url
), 'utf8');
const controller = readFileSync(new URL(
  '../entry/src/main/ets/pages/CanvasExportPageController.ets', import.meta.url
), 'utf8');
const delivery = readFileSync(new URL(
  '../entry/src/main/ets/services/render/ExportDeliveryService.ets', import.meta.url
), 'utf8');

describe('S0 export interaction contract', () => {
  test('面板明确展示格式、尺寸、文件名、位置和 sRGB', () => {
    for (const label of ['JPEG', 'PNG', '原始', '长边 2048', '自定义', '文件名', '保存位置', 'sRGB']) {
      assert.match(settings, new RegExp(label));
    }
    assert.match(settings, /height\(48\)/);
  });

  test('成功页可以用系统查看器打开导出的文件', () => {
    assert.match(completion, /查看文件/);
    assert.match(controller, /viewLast/);
    assert.match(delivery, /ohos\.want\.action\.viewData/);
    assert.match(delivery, /FLAG_AUTH_READ_URI_PERMISSION/);
  });
});
