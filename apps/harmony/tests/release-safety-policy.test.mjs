import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';

describe('release safety policy', () => {
test('release safety policy 模块行为保持稳定', () => {
  function source(relativePath) {
    return readFileSync(new URL(relativePath, import.meta.url), 'utf8');
  }

  function logCalls(code) {
    const calls = [];
    const matcher = /(?:hilog\.(?:debug|info|warn|error|fatal)|console\.(?:debug|info|warn|error|log))\(/g;
    let match = matcher.exec(code);
    while (match !== null) {
      const end = code.indexOf(');', match.index);
      assert.notEqual(end, -1, 'every release log call must have a bounded call expression');
      calls.push(code.substring(match.index, end + 2));
      matcher.lastIndex = end + 2;
      match = matcher.exec(code);
    }
    return calls;
  }

  const entryLogs = logCalls(source('../entry/src/main/ets/entryability/EntryAbility.ets'));
  const entrySource = source('../entry/src/main/ets/entryability/EntryAbility.ets');
  assert.ok(entryLogs.length > 0);
  for (const call of entryLogs) {
    assert.doesNotMatch(call,
      /JSON\.stringify|projectId|deviceId|want\.action|\.uri\b|filesDir|\.message\b|responseText|stack/i,
      `release hilog must not expose user or exception data: ${call}`);
  }
  assert.match(entrySource, /this\.pageContentLoaded = true;\s*this\.applySystemBarTheme\(/,
    '窗口主题只能在 ArkUI 内容挂载完成后应用，避免 uiContent 为空时设置背景失败');
  assert.match(entrySource, /this\.mainWindow === null \|\| !this\.pageContentLoaded/,
    '系统配置回调也必须等待主窗口和页面内容同时就绪');

  const backendLogs = logCalls(source('../entry/src/main/ets/services/backend/BackendService.ets'));
  assert.deepEqual(backendLogs, ["console.error('反馈提交失败 [feedback_http_rejected]');"],
    'feedback console logging must remain a fixed category without server or user content');

  const lightColors = JSON.parse(source('../entry/src/main/resources/base/element/color.json'));
  const darkColors = JSON.parse(source('../entry/src/main/resources/dark/element/color.json'));
  assert.equal(lightColors.color.find((item) => item.name === 'start_window_background')?.value, '#F2F2F7');
  assert.equal(darkColors.color.find((item) => item.name === 'start_window_background')?.value, '#000000');

  const moduleConfig = source('../entry/src/main/module.json5');
  const launchMark = source('../entry/src/main/resources/base/media/start_window_mark.svg');
  const darkLaunchMark = source('../entry/src/main/resources/dark/media/start_window_mark.svg');
  assert.match(moduleConfig, /"startWindowIcon": "\$media:start_window_mark"/,
    '启动窗必须使用独立的小尺寸品牌标记，不能直接复用 1024px 桌面图标');
  assert.match(launchMark, /width="256" height="256"/);
  assert.match(darkLaunchMark, /width="256" height="256"/);
  assert.doesNotMatch(launchMark, /<rect\b/,
    '启动标记应保持透明底，让启动窗背景和首页首帧自然衔接');
});
});
