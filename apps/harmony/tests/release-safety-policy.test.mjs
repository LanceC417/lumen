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
  assert.ok(entryLogs.length > 0);
  for (const call of entryLogs) {
    assert.doesNotMatch(call,
      /JSON\.stringify|projectId|deviceId|want\.action|\.uri\b|filesDir|\.message\b|responseText|stack/i,
      `release hilog must not expose user or exception data: ${call}`);
  }

  const backendLogs = logCalls(source('../entry/src/main/ets/services/backend/BackendService.ets'));
  assert.deepEqual(backendLogs, ["console.error('反馈提交失败 [feedback_http_rejected]');"],
    'feedback console logging must remain a fixed category without server or user content');

  const lightColors = JSON.parse(source('../entry/src/main/resources/base/element/color.json'));
  const darkColors = JSON.parse(source('../entry/src/main/resources/dark/element/color.json'));
  assert.equal(lightColors.color.find((item) => item.name === 'start_window_background')?.value, '#E9EDF2');
  assert.equal(darkColors.color.find((item) => item.name === 'start_window_background')?.value, '#0E1011');
});
});
