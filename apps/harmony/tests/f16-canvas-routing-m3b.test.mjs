import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';
import {
  LEGACY_SRGB_UNORM8_PIPELINE,
  LINEAR_REC2020_F16_DISPLAY_PIPELINE,
  LINEAR_REC2020_F16_PIPELINE,
  LINEAR_REC2020_F16_SCENE_PIPELINE
} from '../entry/src/main/ets/models/DocumentColorPipeline.ts';
import { resolveCanvasRendererPlan } from
  '../entry/src/main/ets/services/render/F16CanvasRoutingMath.ts';

describe('M3B preview/export working-domain routing', () => {
  test('legacy stays unchanged, v1 fails closed and v2 enters the current capability gate', () => {
    assert.deepEqual(resolveCanvasRendererPlan(), { route: 'LEGACY_SRGB_UNORM8', reason: '' });
    assert.deepEqual(resolveCanvasRendererPlan(LEGACY_SRGB_UNORM8_PIPELINE),
      { route: 'LEGACY_SRGB_UNORM8', reason: '' });
    const old = resolveCanvasRendererPlan(LINEAR_REC2020_F16_PIPELINE);
    assert.equal(old.route, 'F16_INPUT_EVIDENCE_REQUIRED');
    assert.match(old.reason, /来源证据/);
    for (const pipeline of [LINEAR_REC2020_F16_DISPLAY_PIPELINE, LINEAR_REC2020_F16_SCENE_PIPELINE]) {
      const plan = resolveCanvasRendererPlan(pipeline);
      assert.equal(plan.route, 'F16_TILE_PIPELINE_CAPABILITY_CHECK');
      assert.match(plan.reason, /完整能力检查/);
    }
  });

  test('the shared exporter rejects evidence-free F16 before progress and v2 never uses direct-source fallback', () => {
    const exportSource = readFileSync(new URL(
      '../entry/src/main/ets/services/render/CanvasExportService.ets', import.meta.url
    ), 'utf8');
    const previewSource = readFileSync(new URL(
      '../entry/src/main/ets/services/render/CanvasCompositePreviewService.ets', import.meta.url
    ), 'utf8');
    const entrySource = readFileSync(new URL(
      '../entry/src/main/ets/entryability/EntryAbility.ets', import.meta.url
    ), 'utf8');
    const route = exportSource.indexOf('resolveCanvasRendererPlan(session.document.colorPipeline)');
    assert.ok(route > 0);
    assert.ok(route < exportSource.indexOf('CanvasExportService.emitProgress(onProgress'));
    const capability = exportSource.indexOf("rendererPlan.route === 'F16_TILE_PIPELINE_CAPABILITY_CHECK'");
    assert.ok(capability > route);
    assert.match(exportSource,
      /rendererPlan\.route === 'LEGACY_SRGB_UNORM8'[\s\S]{0,120}CanvasExportService\.canUseDirectSourcePath/,
      'the direct-source shortcut must remain unreachable for every F16 route');
    assert.match(exportSource, /F16_PIPELINE_UNAVAILABLE/);
    assert.match(exportSource, /F16CanvasPlatformExecutor\.render/);
    assert.match(previewSource, /CanvasExportService\.renderCanvas/,
      'preview must inherit exactly the same working-domain route as export');
    assert.match(entrySource, /F16TileCacheService\.cleanupAbandoned\(this\.context\)/,
      'persistent tile cache cleanup must be part of the managed startup boundary');
  });
});
