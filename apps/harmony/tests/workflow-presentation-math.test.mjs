import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  hasWorkflowImageSequence,
  primaryWorkflowImageArtifact,
  primaryWorkflowRadianceArtifact,
  primaryWorkflowVideoArtifact,
  workflowCanCancel,
  workflowCanResume,
  workflowDialogDescription,
  workflowJobMenuSpecs,
  workflowRecipeSummary,
  workflowSelectedResult,
  workflowStatusLabel
} from '../entry/src/main/ets/services/workflow/WorkflowPresentationMath.ts';

describe('工作流展示规则', () => {
  test('任务状态和可操作性投影稳定', () => {
    assert.equal(workflowStatusLabel('validating'), '正在检查素材');
    assert.equal(workflowStatusLabel('succeeded'), '已完成');
    assert.equal(workflowCanResume('failed', true), true);
    assert.equal(workflowCanResume('failed', false), false);
    assert.equal(workflowCanCancel('pause-requested'), true);
    assert.equal(workflowCanCancel('succeeded'), false);
  });

  test('HDR 与延时结果名称反映真实输出格式', () => {
    assert.equal(workflowSelectedResult('hdr', '', 'mp4', 'radiance-32f'),
      '显示预览 PNG + 32F PFM 合成缓存');
    assert.equal(workflowSelectedResult('timelapse', '', 'image-sequence', 'natural-fusion'),
      '无损去闪 PNG 序列');
  });

  test('配方摘要保留风光专项关键参数', () => {
    const summary = workflowRecipeSummary({
      kind: 'panorama', hdrMergeMode: 'natural-fusion', hdrDeghostStrength: 50,
      focusSmoothing: 30, stackIntent: 'denoise', panoramaProjection: 'cylindrical',
      panoramaCropToContent: false, panoramaHorizonDegrees: -1.25, panoramaControlPointCount: 4,
      starRadius: 2, starStrength: 60, timelapseFps: 25, timelapseOutputFormat: 'mp4'
    });
    assert.equal(summary, '柱面（近似） · 保留完整画布 · 地平线 -1.3° · 4 个控制点');
  });

  test('重算说明明确原任务和历史不会被覆盖', () => {
    assert.match(workflowDialogDescription('', 'layer-1', ''), /不会被覆盖/);
    assert.match(workflowDialogDescription('', '', ''), /选择素材/);
    assert.match(workflowDialogDescription('', '', 'set-1'), /确认参与素材/);
  });

  test('任务菜单只展示当前结果真实具备的动作', () => {
    const menu = workflowJobMenuSpecs({
      status: 'succeeded', failureRecoverable: false, hasFailure: false,
      temporalKind: '运动对象', hasTemporalManifest: true, hasTimelapseReview: false,
      hasImage: true, hasRadiance: false
    });
    assert.deepEqual(menu.map((item) => item.action), [
      'open-project', 'candidates', 'rerun', 'edit-recipe', 'save-image', 'retry-delivery'
    ]);
  });

  test('产物选择器只返回真实存在且可交付的结果', () => {
    const outputs = [
      { role: 'stack-result', mimeType: 'image/png', sizeBytes: 0, uri: 'empty' },
      { role: 'stack-result', mimeType: 'image/png', sizeBytes: 120, uri: 'image' },
      { role: 'timelapse-video', mimeType: 'video/mp4', sizeBytes: 500, uri: 'video' },
      { role: 'timelapse-frame-0001', mimeType: 'image/png', sizeBytes: 90, uri: 'frame' },
      { role: 'hdr-radiance-32f', mimeType: 'image/x-portable-floatmap', sizeBytes: 800, uri: 'hdr' }
    ];
    assert.equal(primaryWorkflowImageArtifact(outputs)?.uri, 'image');
    assert.equal(primaryWorkflowVideoArtifact(outputs)?.uri, 'video');
    assert.equal(primaryWorkflowRadianceArtifact(outputs)?.uri, 'hdr');
    assert.equal(hasWorkflowImageSequence(outputs), true);
  });
});
