import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';
import { loadRenderProduction as production } from './helpers/render-production-fixture.mjs';

const Catalog = production('services/workflow/WorkflowCatalogService.ets', 'WorkflowCatalogService');

describe('HDR 默认输出路径合同', () => {
  test('新 HDR 任务默认走自然曝光融合，32F 色调映射只服务旧任务或显式选择', () => {
    const defaults = Catalog.createDefaultParameters('hdr');
    assert.equal(defaults.hdrMergeMode, 'natural-fusion');
    const executor = readFileSync(new URL(
      '../entry/src/main/ets/services/workflow/HdrWorkflowExecutor.ets', import.meta.url
    ), 'utf8');
    assert.match(executor, /hdrMergeMode === 'natural-fusion'[\s\S]{0,100}\? 'natural-fusion' : 'radiance-32f'/);
    assert.match(executor, /旧任务没有该字段时保持原有辐照度合成行为/);
  });
});
