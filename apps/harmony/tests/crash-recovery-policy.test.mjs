import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';

const service = readFileSync(new URL(
  '../entry/src/main/ets/services/project/CrashRecoveryService.ets', import.meta.url
), 'utf8');
const entry = readFileSync(new URL(
  '../entry/src/main/ets/entryability/EntryAbility.ets', import.meta.url
), 'utf8');
const home = readFileSync(new URL(
  '../entry/src/main/ets/components/LumenHomeComponents.ets', import.meta.url
), 'utf8');
const projectController = readFileSync(new URL(
  '../entry/src/main/ets/pages/ProjectPageController.ets', import.meta.url
), 'utf8');

describe('crash recovery product contract', () => {
  test('未捕获异常只记录脱敏时间标记', () => {
    assert.match(entry, /CrashRecoveryService\.mark\(context\)/);
    assert.match(service, /occurredAt/);
    assert.doesNotMatch(service, /originalUri|stack|message:/);
  });

  test('首页恢复卡片提供恢复和忽略，且不改写项目正文', () => {
    assert.match(home, /上次编辑未正常结束/);
    assert.match(home, /Button\(lumenText\('恢复', this\.language\)\)[\s\S]{0,260}onClick\(\(\) => this\.onRecover\(\)\)/);
    assert.match(home, /Button\(lumenText\('忽略', this\.language\)\)[\s\S]{0,260}onClick\(\(\) => this\.onIgnoreRecovery\(\)\)/);
    assert.doesNotMatch(service, /ProjectRepositoryService|saveProject/);
  });

  test('不存在可恢复项目时清理过期提示，避免之后误关联新项目', () => {
    assert.match(projectController,
      /if \(recent === undefined\) \{\s*CrashRecoveryService\.clear\(context\)/);
  });
});
