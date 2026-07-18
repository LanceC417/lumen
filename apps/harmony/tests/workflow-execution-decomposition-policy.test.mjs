import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';

function source(relativePath) {
  return readFileSync(new URL(relativePath, import.meta.url), 'utf8');
}

describe('风光工作流执行器拆分', () => {
  const coordinator = source(
    '../entry/src/main/ets/services/workflow/WorkflowExecutionService.ets'
  );

  test('总执行器只保留协调规模', () => {
    const lines = coordinator.split(/\r?\n/).length;
    assert.ok(lines <= 180,
      `WorkflowExecutionService.ets 达到 ${lines} 行，策略实现正在回流总执行器`);
  });

  test('六类工作流分别委派给专项执行器', () => {
    for (const serviceName of [
      'StackWorkflowExecutor',
      'HdrWorkflowExecutor',
      'FocusStackWorkflowExecutor',
      'PanoramaWorkflowService',
      'TimelapseWorkflowService',
      'MilkyWayWorkflowExecutor'
    ]) {
      assert.match(coordinator, new RegExp(`\\b${serviceName}\\b`),
        `总执行器必须把对应职责委派给 ${serviceName}`);
    }
  });

  test('总执行器不再包含条带、像素和清单实现', () => {
    assert.doesNotMatch(coordinator,
      /stackStriped|mergeHdrStriped|focusStackStriped|createGalaxySkyCoverage|writeSourceFrameAlignmentManifest/,
      '专项算法不得回流总执行器');
  });

  test('抽离服务写明中文职责边界', () => {
    for (const relativePath of [
      '../entry/src/main/ets/services/workflow/PanoramaWorkflowService.ets',
      '../entry/src/main/ets/services/workflow/TimelapseWorkflowService.ets',
      '../entry/src/main/ets/services/workflow/StackWorkflowExecutor.ets',
      '../entry/src/main/ets/services/workflow/HdrWorkflowExecutor.ets',
      '../entry/src/main/ets/services/workflow/FocusStackWorkflowExecutor.ets',
      '../entry/src/main/ets/services/workflow/MilkyWayWorkflowExecutor.ets'
    ]) {
      const content = source(relativePath);
      assert.match(content, /\/\*\*[\s\S]{0,800}[\u4e00-\u9fff]/,
        `${relativePath} 缺少面向接手者的中文模块说明`);
    }
  });
});
