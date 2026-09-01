import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import { resolvePanoramaProjection } from '../entry/src/main/ets/services/workflow/PanoramaProjectionPolicy.ts';
import * as profile from '../entry/src/main/ets/services/render/ColorProfileMath.ts';

function production(path, name, dependencies) {
  const source = readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(
    source.replace(/^import[\s\S]*?;\n/gm, '').replace(/export /g, ''))}\nreturn ${name};`)(...Object.values(dependencies));
}
const Catalog = production('services/workflow/WorkflowCatalogService.ets', 'WorkflowCatalogService', {
  ...profile, resolvePanoramaProjection, util: { generateRandomUUID: () => 'projection-warning' }
});

describe('全景投影能力如实开放与旧配方恢复', () => {
  test('新自动和透视均使用真实平面路径，旧柱面/球面保留请求但明确回退', () => {
    for (const requested of [undefined, 'auto', 'perspective', 'cylindrical', 'spherical']) {
      const result = resolvePanoramaProjection(requested);
      assert.equal(result.requested, requested ?? 'auto');
      assert.equal(result.effective, 'perspective');
      assert.equal(result.notice !== '', requested === 'cylindrical' || requested === 'spherical');
    }
    assert.throws(() => resolvePanoramaProjection('fisheye'), /投影方式无效/);
  });

  test('实际合同校验让旧配方可继续恢复，但必须给可见警告且不篡改原配方', () => {
    const fresh = Catalog.createDefaultParameters('panorama');
    assert.equal(fresh.panoramaProjection, 'auto');
    assert.deepEqual(Catalog.validateParameters('panorama', fresh, 'task'), []);
    for (const projection of ['cylindrical', 'spherical']) {
      const recipe = { ...fresh, panoramaProjection: projection };
      const saved = structuredClone(recipe);
      const diagnostics = Catalog.validateParameters('panorama', recipe, 'task');
      assert.equal(diagnostics.length, 1);
      assert.equal(diagnostics[0].severity, 'warning');
      assert.equal(diagnostics[0].code, 'PANORAMA_PROJECTION_LEGACY_FALLBACK');
      assert.match(diagnostics[0].message, /本次将使用透视平面投影/);
      assert.deepEqual(recipe, saved);
    }
  });

  test('实际输出清单记录请求与生效投影，而不是把平面结果标成球面', () => {
    let written;
    const Executor = production('services/workflow/PanoramaWorkflowService.ets', 'PanoramaWorkflowService', {
      resolvePanoramaProjection, WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS: 100000000,
      WorkflowExecutionRuntimeService: { atomicWriteText: (_path, text) => { written = JSON.parse(text); } }
    });
    const envelope = { job: { jobId: 'job' }, task: { taskId: 'task', referenceAssetId: 'asset',
      parameters: { panoramaProjection: 'spherical' } }, assetSet: { assetSetId: 'set' } };
    Executor.writePanoramaAlignmentManifest(envelope, { descriptors: [] }, [],
      { diagnostics: [], medianResidual: 0, p95Residual: 0, excludedEdgeCount: 0 }, [], [], [],
      { minimumX: 0, minimumY: 0, width: 2, height: 2 }, { x: 0, y: 0, width: 2, height: 2 },
      resolvePanoramaProjection('spherical').effective, 1, { outputDirectory: '/not-written' });
    assert.equal(written.projection, 'perspective');
    assert.equal(written.requestedProjection, 'spherical');
    assert.match(written.projectionFallbackReason, /相机标定/);
    const source = readFileSync(new URL('../entry/src/main/ets/services/workflow/PanoramaWorkflowService.ets', import.meta.url), 'utf8');
    assert.match(source, /const effectiveProjection = projectionDecision\.effective/);
    assert.doesNotMatch(source, /descriptors\.length > 2 \? 'cylindrical'/);
  });

  test('UI不再创建未标定投影配方，旧请求仍有明确回退标签', () => {
    const source = readFileSync(new URL('../entry/src/main/ets/components/LumenPanoramaRecipeControls.ets', import.meta.url), 'utf8');
    assert.match(source, /onProjectionChange\('auto'\)/);
    assert.match(source, /onProjectionChange\('perspective'\)/);
    assert.doesNotMatch(source, /onProjectionChange\('(spherical|cylindrical)'\)/);
    assert.match(source, /旧配方 · 透视平面回退/);
    assert.doesNotMatch(source, /估算焦距|近似）/);
  });
});
