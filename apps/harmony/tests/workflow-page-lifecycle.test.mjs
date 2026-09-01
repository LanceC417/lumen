import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';

const source = (name) => readFileSync(new URL(`../entry/src/main/ets/pages/${name}.ets`, import.meta.url), 'utf8');
function subject(name, start, end, dependencies = {}) {
  const content = source(name);
  const methods = content.slice(content.indexOf(start), content.indexOf(end, content.indexOf(start)));
  return runInNewContext(stripTypeScriptTypes(`class Subject {\n${methods}\n}\nSubject;`), dependencies);
}

describe('工作流页面生命周期与异步反馈', () => {
  test('拒绝恢复配方前不创建修订、不访问磁盘、不改变正在编辑的配方', async () => {
    const Controller = subject('WorkflowStartPageController', '  async confirmRecompute(', '  clearReview(');
    let gates = 0;
    let contexts = 0;
    const state = { workflowRecomputeSourceTaskId: 'original', workflowRecomputeSourceLayerId: '',
      selectedWorkflowKind: 'hdr', workflowInFlight: false, workflowStatusMessage: '原配方' };
    const before = JSON.stringify(state);
    await new Controller().confirmRecompute({ state,
      gateWorkflow: () => { gates++; return false; },
      getContext: () => { contexts++; throw new Error('拒绝门禁后不得访问任务目录'); }
    });
    assert.equal(gates, 1);
    assert.equal(contexts, 0);
    assert.equal(JSON.stringify(state), before);
  });

  test('拒绝重新运行时不创建遗留ready任务', async () => {
    const Controller = subject('WorkflowJobPageController', '  async rerun(', '  cancel(');
    let gates = 0;
    let contexts = 0;
    const state = { workflowInFlight: false, workflowStatusMessage: '旧任务结果' };
    const before = JSON.stringify(state);
    await new Controller().rerun({ state,
      gateWorkflow: () => { gates++; return false; },
      getContext: () => { contexts++; throw new Error('拒绝门禁后不得创建新任务'); }
    }, { taskId: 'existing-task' });
    assert.equal(gates, 1);
    assert.equal(contexts, 0);
    assert.equal(JSON.stringify(state), before);
  });

  test('关闭工作台不取消任务，迟到的保存提示不能覆盖另一任务', () => {
    const Controller = subject('WorkflowWorkbenchPageController', '  static close(', '  static selected(');
    const state = { workflowWorkbenchJobId: 'first', workflowWorkbenchAssets: [{}],
      workflowWorkbenchFeedback: '', workflowInFlight: true, workflowJobs: [{ status: 'running' }] };
    Controller.feedback(state, 'first', '保存完成');
    assert.equal(state.workflowWorkbenchFeedback, '保存完成');
    Controller.close(state);
    assert.equal(state.workflowWorkbenchJobId, '');
    assert.equal(state.workflowWorkbenchAssets.length, 0);
    assert.equal(state.workflowWorkbenchFeedback, '');
    assert.equal(state.workflowInFlight, true);
    assert.equal(state.workflowJobs[0].status, 'running');
    state.workflowWorkbenchJobId = 'second';
    Controller.feedback(state, 'first', '迟到的失败');
    assert.equal(state.workflowWorkbenchFeedback, '');
    Controller.feedback(state, 'second', '正在保存当前任务');
    assert.equal(state.workflowWorkbenchFeedback, '正在保存当前任务');
  });

  test('运行页面绑定实时进度、独立交付反馈与过渡保护', () => {
    const run = source('WorkflowRunPageSection');
    assert.match(run, /message: this\.state\.workflowWorkbenchFeedback \|\| item\.job\.progress\.message/);
    assert.doesNotMatch(run, /message: this\.state\.workflowStatusMessage/);
    assert.match(run, /transitioning: item\.job\.status === 'pause-requested' \|\| item\.job\.status === 'cancel-requested'/);
    assert.match(run, /deliveryBusy: item\.deliveryBusy/);
    assert.match(source('WorkflowHomePageController'), /if \(id === 'open-workbench'\) bridge\.openWorkbench\(job\)/);
  });

  test('仅有实际接管计划的图层显示手动接管，其他合成仍保留重开配方', () => {
    const canvas = readFileSync(new URL('../entry/src/main/ets/components/LumenEditorCanvasLayer.ets', import.meta.url), 'utf8');
    assert.match(canvas, /if \(this\.canManualTakeover\)\s*\{\s*MenuItem\(\{ content: lumenText\('进入手动接管', this\.language\) \}\)\.onClick\(\(\) => this\.onManualTakeover\(\)\)/);
    assert.match(canvas, /content: lumenText\('重新打开合成配方', this\.language\) \}\)\.onClick\(\(\) => this\.onReopenRecipe\(\)\)/);
    assert.match(source('Index'), /workflowTakeoverPageController\.plan\(this\.workflowTakeoverPageBridge\(\)\) !== undefined/);
  });
});
