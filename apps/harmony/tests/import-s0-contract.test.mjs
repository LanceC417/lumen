import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';

const service = readFileSync(new URL(
  '../entry/src/main/ets/services/import/ImportService.ets', import.meta.url
), 'utf8');
const controller = readFileSync(new URL(
  '../entry/src/main/ets/pages/ImportPageController.ets', import.meta.url
), 'utf8');
const home = readFileSync(new URL(
  '../entry/src/main/ets/components/LumenHomeComponents.ets', import.meta.url
), 'utf8');

describe('S0 single-photo import contract', () => {
  test('首页图库和文件是同等主入口，不展示禁用 RAW 占位或格式工程说明', () => {
    for (const [label, action] of [['从图库打开', 'gallery'], ['从文件打开', 'import']]) {
      assert.match(home, new RegExp(`LumenHomeActionTile\\(\\{[^}]*title: '${label}'[^}]*isEnabled: this\\.importEnabled,[^}]*this\\.onAction\\('${action}'\\)`));
    }
    assert.doesNotMatch(home, /RAW 显影 · 暂未开放|this\.rawReleaseReady|RAW 相机兼容性/);
    assert.doesNotMatch(home, /workflows\[0\]\.availabilityNotice/);
    assert.match(home, /detail: '选择图库中的照片'/);
    assert.match(home, /detail: '浏览设备与云盘中的照片'/);
    assert.match(service, /PhotoViewPicker\(\)\.select/);
  });

  test('文件选择、内容校验与项目创建顺序只公开 JPEG/PNG', () => {
    assert.match(service, /fileSuffixFilters = \[RELEASE_PHOTO_FILE_SUFFIX_FILTER\]/);
    assert.match(service, /matchesReleasePhotoSignature/);
    assert.match(service, /statInfo\.sizeBytes <= 0/);
    assert.match(service, /readDimensions\(uri\)/);
    assert.match(service, /assertTemporarySpace/);
    assert.match(service, /statfs\.getFreeSize/);
  });

  test('进入编辑器后发布四个阶段，并在 5 秒和 15 秒开放安全退出', () => {
    for (const stage of ['正在读取文件', '正在解析图像', '正在准备色彩', '正在生成预览']) {
      assert.match(service, new RegExp(stage));
    }
    assert.match(controller, /setCurrentView\('editor'\)/);
    assert.match(controller, /5000/);
    assert.match(controller, /15000/);
    assert.match(controller, /继续等待/);
    assert.match(controller, /取消并返回/);
  });

  test('取消或失败清理本次托管资源且不留下空项目', () => {
    assert.match(controller, /discardManagedAsset\(asset\)/);
    assert.match(controller, /未创建项目，原始照片未被修改/);
    assert.match(service, /removeManagedFile\(displayUri\)/);
    assert.match(service, /removeManagedFile\(localUri\)/);
    assert.match(service, /IMPORT_CANCELLED/);
  });

  test('旧项目的低清代理会按 Pad 规范无损升级', () => {
    assert.match(service, /upgradeDisplayProxyIfNeeded/);
    assert.match(service, /Math\.min\(3072, Math\.max\(source\.width, source\.height\)\)/);
    assert.match(service, /return ImportService\.createOrientedDisplayProxy\(context, sourceUri, source\)/);
  });
});
