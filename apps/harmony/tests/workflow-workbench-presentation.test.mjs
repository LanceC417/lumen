import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';
import {
  workflowWorkbenchPreviewIndex,
  workflowWorkbenchQualityPercent,
  workflowWorkbenchReviewSummary,
  workflowWorkbenchStageState
} from '../entry/src/main/ets/models/WorkflowWorkbenchPresentation.ts';

const source = (name) => readFileSync(new URL(`../entry/src/main/ets/components/${name}.ets`, import.meta.url), 'utf8');
const asset = (id, overrides = {}) => ({
  assetId: id, state: 'available', included: true,
  qualityAnalysis: { status: 'analyzed', qualityScore: 82, reasonCodes: [] }, diagnostics: [], ...overrides
});

describe('风光选材与复核工作台展示', () => {
  test('检查汇总仅计入可用参与帧，未知分析不会当作通过', () => {
    const summary = workflowWorkbenchReviewSummary([
      asset('good'),
      asset('risk', { qualityAnalysis: { status: 'analyzed', qualityScore: 40, reasonCodes: ['low-sharpness'] },
        diagnostics: [{ severity: 'warning' }] }),
      asset('unknown', { qualityAnalysis: undefined }),
      asset('excluded', { included: false, diagnostics: [{ severity: 'error' }] }),
      asset('unreadable', { state: 'unreadable' })
    ]);
    assert.deepEqual(summary, {
      selectedCount: 3, availableCount: 4, analyzedCount: 2, attentionCount: 1, unavailableAnalysisCount: 1
    });
  });

  test('预览保留用户选择，否则优先真实参考帧，并兼容素材列表改变', () => {
    const assets = [asset('a'), asset('b'), asset('c', { state: 'unreadable' })];
    assert.equal(workflowWorkbenchPreviewIndex(assets, 'a', 'b'), 0);
    assert.equal(workflowWorkbenchPreviewIndex(assets, '', 'b'), 1);
    assert.equal(workflowWorkbenchPreviewIndex(assets, 'missing', 'b'), 1);
    assert.equal(workflowWorkbenchPreviewIndex(assets, 'c', 'b'), 2);
    assert.equal(workflowWorkbenchPreviewIndex(assets, '', 'missing'), 0);
    assert.equal(workflowWorkbenchPreviewIndex([], '', ''), -1);
  });

  test('分数与阶段只显示当前事实，不将后续步骤标为完成', () => {
    assert.equal(workflowWorkbenchQualityPercent(103), 100);
    assert.equal(workflowWorkbenchQualityPercent(-5), 0);
    assert.equal(workflowWorkbenchQualityPercent(NaN), 0);
    assert.equal(workflowWorkbenchQualityPercent(undefined), 0);
    assert.equal(workflowWorkbenchStageState(1, 2), 'completed');
    assert.equal(workflowWorkbenchStageState(2, 2), 'current');
    assert.equal(workflowWorkbenchStageState(3, 2), 'later');
    assert.equal(workflowWorkbenchStageState(5, 2), 'later');
  });

  test('工作台使用受限高度、三栏与窄屏分区，配方默认折叠', () => {
    const workbench = source('LumenWorkflowStartDialog');
    assert.match(workbench, /@Prop modalHeight: number/);
    assert.match(workbench, /height\(this\.modalHeight\)/);
    assert.match(workbench, /this\.modalWidth >= 1040/);
    assert.match(workbench, /private recipeExpanded: boolean = false/);
    assert.match(workbench, /this\.compactTab\('assets'/);
    assert.match(workbench, /this\.compactTab\('inspect'/);
    assert.match(workbench, /currentStep: this\.showAssetReview \? 2 : 1/);
    assert.match(workbench, /ImageFit\.Contain/);
    assert.match(workbench, /this\.previewDiagnostics\(\)/);
    assert.doesNotMatch(workbench, /\.height\(260\)/);
    assert.match(workbench, /this\.showAssetReview && this\.canReselect/);
    assert.match(workbench, /action: this\.onReselect/);
    assert.match(workbench, /@Prop canReselect: boolean = false/);
  });

  test('素材排序不再抢占列表滚动，后续阶段不可点击', () => {
    const row = source('LumenWorkflowAssetReviewRow');
    assert.doesNotMatch(row, /PanGesture/);
    assert.match(row, /this\.onMove\(this\.asset\.assetId, -1\)/);
    assert.match(row, /this\.onMove\(this\.asset\.assetId, 1\)/);
    assert.match(row, /onPreview/);
    assert.doesNotMatch(source('LumenWorkflowStageBar'), /\.onClick\(/);
    assert.match(row, /onSetRating/);
    assert.match(row, /\.width\(44\)\.height\(44\)/);
  });

  test('失败与取消任务的更多菜单不局限于成功分支', () => {
    const row = source('LumenWorkflowJobRow');
    const menuIndex = row.lastIndexOf('LumenOverflowIcon');
    const resumeIndex = row.indexOf('else if (this.canResume)');
    assert.ok(menuIndex > resumeIndex);
    assert.match(row, /this\.menuItems\.length > 0/);
    assert.match(row, /任务操作与错误详情/);
  });

  test('每种任务状态都能通过标题进度区重开工作台，不依赖安全菜单', () => {
    const row = source('LumenWorkflowJobRow');
    const home = source('LumenHomeComponents');
    const openIndex = row.indexOf('.onClick(() => this.onOpenWorkbench())');
    const statusActionsIndex = row.indexOf("if (this.job.status === 'succeeded')");
    assert.ok(openIndex >= 0 && openIndex < statusActionsIndex);
    assert.match(row, /Text\(lumenText\('查看工作台 →', this\.language\)\)/);
    assert.match(row, /accessibilityText\(`\$\{lumenText\(this\.title, this\.language\)\}, \$\{lumenText\(this\.statusLabel, this\.language\)\}, \$\{\s*lumenText\('打开工作台', this\.language\)\}`\)/);
    assert.match(home, /onOpenWorkbench: \(\): void => this\.onJobAction\('open-workbench', item\.job\)/);
    assert.match(home, /export type LumenHomeJobActionId[\s\S]*?'open-workbench'/);
    assert.match(row, /this\.job\.status !== 'running'/);
  });

  test('运行工作台消费真实快照并按产物能力展示交付与复核', () => {
    const run = source('LumenWorkflowRunDialog');
    assert.ok(run.split('\n').length < 500);
    assert.match(run, /currentStep: this\.succeeded \? 4 : 3/);
    assert.match(run, /this\.diagnosticUri !== ''\) this\.previewChoice\('diagnostic'/);
    assert.match(run, /this\.previewImage\(this\.previewUri\(\)\)/);
    assert.match(run, /if \(this\.hasVideo\)/);
    assert.match(run, /if \(this\.hasSequence\)/);
    assert.match(run, /if \(this\.hasImage\)/);
    assert.match(run, /if \(this\.hasTemporalReview\)/);
    assert.match(run, /if \(this\.hasTimelapseReview\)/);
    assert.match(run, /后台继续/);
    assert.match(run, /this\.modalWidth >= 1040/);
    assert.match(run, /height\(this\.modalHeight\)/);
    assert.doesNotMatch(run, /setInterval|setTimeout|from .*services\//);
    assert.doesNotMatch(run, /约.*秒|剩余.*秒|风险.*[0-9]+%/);
  });

  test('启动确认期间冻结业务编辑但仍可查看素材，完整状态可滚动读取', () => {
    const start = source('LumenWorkflowStartDialog');
    const row = source('LumenWorkflowAssetReviewRow');
    assert.match(start, /busy: this\.inFlight/);
    assert.match(start, /isEnabled: this\.primaryEnabled && !this\.inFlight/);
    assert.match(start, /alignItems\(HorizontalAlign\.Start\)\.enabled\(!this\.inFlight\)/);
    assert.match(start, /private inspectorPane\(\)[\s\S]*?Text\(lumenText\(this\.statusMessage, this\.language\)\)/);
    assert.match(row, /enabled\(!this\.busy && this\.asset\.state === 'available'\)/);
    assert.ok((row.match(/enabled\(!this\.busy\)/g) ?? []).length >= 4);
  });

  test('状态过渡和保存期间禁用重复动作，失效来源选择回退结果', () => {
    const run = source('LumenWorkflowRunDialog');
    assert.match(run, /@Prop transitioning: boolean = false/);
    assert.match(run, /@Prop deliveryBusy: boolean = false/);
    assert.match(run, /this\.canResume && !this\.transitioning/);
    assert.match(run, /this\.canCancel && !this\.transitioning/);
    assert.match(run, /this\.menuItems\.length > 0 && !this\.running && !this\.transitioning/);
    assert.match(run, /!\(this\.canCancel && !this\.canResume\) && !this\.deliveryBusy/);
    assert.ok((run.match(/isEnabled: !this\.deliveryBusy/g) ?? []).length >= 6);
    assert.match(run, /this\.previewMode === 'source' && this\.sourceItem\(\) !== undefined\) return/);
  });

  test('读取图片失败显示真实错误，不静默留白也不生成替代假图', () => {
    for (const component of ['LumenWorkflowStartDialog', 'LumenWorkflowRunDialog']) {
      const content = source(component);
      assert.match(content, /private previewImage\(uri: string\)/);
      assert.match(content, /onError\(\(\) => \{ this\.failedPreviewUri = uri;/);
      assert.match(content, /if \(this\.failedPreviewUri === uri\)/);
      assert.match(content, /预览无法载入/);
    }
  });
});
