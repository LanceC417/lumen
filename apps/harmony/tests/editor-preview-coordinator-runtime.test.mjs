import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import { resolveAdjustmentRenderProfile } from '../entry/src/main/ets/services/render/AdjustmentRenderPolicy.ts';

// Execute the production coordinator; only platform I/O and time are replaced.
const source = readFileSync(new URL(
  '../entry/src/main/ets/services/render/EditorPreviewCoordinator.ets', import.meta.url), 'utf8');
const body = source.slice(source.indexOf('export class EditorPreviewCoordinator'))
  .replace('export class', 'class');
const runtime = stripTypeScriptTypes(`${body}\nEditorPreviewCoordinator;`);

function session(contrast, id = 'workflow-result') {
  return {
    selectedLayerId: id,
    document: { projectId: 'galaxy', documentVersion: 1, layers: [{
      id, assetUri: `/sandbox/${id}.png`, visible: true, type: 'image',
      contrast, exposure: 0, width: 320, height: 240
    }] },
    viewport: { zoom: 1, offsetX: 0, offsetY: 0 }
  };
}

function fixture() {
  const timers = new Map();
  const calls = [];
  const published = [];
  const removed = [];
  const discarded = [];
  const statuses = [];
  let clock = 0;
  let nextTimerId = 0;
  const PreviewService = {
    createToken: (version) => ({ version, cancelled: false }),
    cancel: (token) => { token.cancelled = true; },
    discardUnpublishedPreview: (result) => discarded.push(result),
    render: (_context, layer, longestEdge, token, _priority, preferPixelMap) => new Promise((resolve, reject) => {
      calls.push({ layer: structuredClone(layer), longestEdge, token, preferPixelMap, resolve, reject });
    })
  };
  const Subject = runInNewContext(runtime, {
    GROUP_LAYER_TYPE: '图层组',
    ADJUSTMENT_LAYER_TYPE: '调整图层',
    PREVIEW_LOG_DOMAIN: 0x57C1,
    PREVIEW_LOG_TAG: 'test',
    hilog: { info() {}, warn() {}, error() {} },
    AdjustmentPreviewService: PreviewService,
    AdjustmentPipelineService: {
      requiresRasterPreview: (layer) => layer.contrast !== 0,
      fromLayer: (layer) => ({ exposure: layer.exposure ?? 0, contrast: layer.contrast ?? 0 })
    },
    GeometryPipelineService: { isNeutral: () => true },
    resolveAdjustmentRenderProfile,
    setTimeout: (callback, delay) => {
      const id = ++nextTimerId;
      timers.set(id, { callback, due: clock + delay });
      return id;
    },
    clearTimeout: (id) => timers.delete(id)
  });
  const subject = new Subject();
  const bridge = (getSession) => ({
    getSession,
    getHostContext: () => ({}),
    getDeviceType: () => 'pad',
    onCanvasStale() {}, onCanvasStateChanged() {}, onCanvasPublished() {},
    onAdjustmentPublished: (result, signature, renderedLayer) =>
      published.push({ result, signature, renderedLayer: structuredClone(renderedLayer) }),
    onAdjustmentRemoved: (id, removeFile) => removed.push({ id, removeFile }),
    onStatusMessage: (message) => statuses.push(message)
  });
  const nextTimer = () => {
    assert.ok(timers.size > 0, 'expected queued production work');
    const [id, timer] = [...timers].sort((left, right) => left[1].due - right[1].due)[0];
    timers.delete(id);
    clock = timer.due;
    timer.callback();
  };
  const flush = async () => {
    for (let count = 0; count < 8; count += 1) await Promise.resolve();
  };
  const complete = async (call) => {
    const neutral = call.layer.contrast === 0;
    const result = {
      layerId: call.layer.id, sourceUri: call.layer.assetUri,
      uri: neutral ? call.layer.assetUri : `/preview/${call.token.version}.png`,
      width: 320, height: 240, version: call.token.version,
      frameKey: `frame-${call.token.version}`, usedOriginalSource: neutral
    };
    call.resolve(result);
    await flush();
    return result;
  };
  return { subject, bridge, calls, published, removed, discarded, statuses,
    timers, nextTimer, complete, flush };
}

describe('raster adjustment coordinator runtime', () => {
  test('an interactive neutral draft publishes the immutable source instead of leaving an older effect', async () => {
    const f = fixture();
    f.subject.requestInteractiveAdjustment(f.bridge(() => session(0)));
    f.nextTimer();
    assert.equal(f.calls.length, 1);
    assert.equal(f.calls[0].longestEdge, 1280);
    assert.equal(f.calls[0].preferPixelMap, true);
    await f.complete(f.calls[0]);
    assert.equal(f.published.length, 1);
    assert.equal(f.published[0].result.usedOriginalSource, true);
    assert.equal(f.timers.size, 0);
  });

  test('rapid dragging back to neutral discards the outdated colored frame and renders the latest source', async () => {
    const f = fixture();
    f.subject.requestInteractiveAdjustment(f.bridge(() => session(40)));
    f.nextTimer();
    f.subject.requestInteractiveAdjustment(f.bridge(() => session(0)));
    await f.complete(f.calls[0]);
    assert.equal(f.published.length, 0);
    assert.equal(f.discarded.length, 1);
    f.nextTimer();
    assert.equal(f.calls[1].layer.contrast, 0);
    await f.complete(f.calls[1]);
    assert.equal(f.published.length, 1);
    assert.equal(f.published[0].result.usedOriginalSource, true);
  });

  test('a queued final uses the committed bridge, never the in-flight draft bridge', async () => {
    const f = fixture();
    f.subject.requestInteractiveAdjustment(f.bridge(() => session(15)));
    f.nextTimer();
    f.subject.requestFinalAdjustment(f.bridge(() => session(55)), 0);
    await f.complete(f.calls[0]);
    assert.equal(f.published.length, 0, 'the old draft must not be published after release');
    f.nextTimer();
    assert.equal(f.calls[1].layer.contrast, 55);
    assert.equal(f.calls[1].longestEdge, 2048);
    await f.complete(f.calls[1]);
    assert.equal(f.published.length, 1);
    assert.equal(JSON.parse(f.published[0].signature).contrast, 55);
    assert.equal(f.timers.size, 0);
  });

  test('cancelled old completion cannot consume or reschedule the newer fast-to-final queue', async () => {
    const f = fixture();
    f.subject.requestInteractiveAdjustment(f.bridge(() => session(10)));
    f.nextTimer();
    const old = f.calls[0];
    f.subject.cancelAdjustment('workflow-result');
    f.subject.requestFastThenFinalAdjustment(f.bridge(() => session(60)));
    const fast = f.calls[1];
    assert.equal(old.token.cancelled, true);
    assert.equal(fast.longestEdge, 1280);
    assert.equal(fast.preferPixelMap, true);
    await f.complete(old);
    assert.equal(f.published.length, 0);
    assert.equal(f.subject.pendingFinal, true, 'old finally does not own the new pending final');
    assert.equal(f.subject.adjustmentTokens.get('workflow-result'), fast.token);
    assert.equal(f.timers.size, 0, 'old finally must not start a new timer');
    await f.complete(fast);
    assert.equal(f.published.length, 1);
    f.nextTimer();
    assert.equal(f.calls[2].longestEdge, 2048);
    assert.equal(f.calls[2].layer.contrast, 60);
    await f.complete(f.calls[2]);
    assert.equal(f.published.length, 2);
    assert.equal(f.timers.size, 0);
    assert.deepEqual(f.statuses, []);
  });

  test('cancelled old failure cannot consume the newer queued final or show an error', async () => {
    const f = fixture();
    f.subject.requestInteractiveAdjustment(f.bridge(() => session(10)));
    f.nextTimer();
    f.subject.cancelAdjustment('workflow-result');
    f.subject.requestFastThenFinalAdjustment(f.bridge(() => session(25)));
    f.calls[0].reject(new Error('Task has been canceled'));
    await f.flush();
    assert.equal(f.subject.pendingFinal, true);
    assert.equal(f.timers.size, 0);
    assert.deepEqual(f.statuses, []);
    await f.complete(f.calls[1]);
    f.nextTimer();
    await f.complete(f.calls[2]);
    assert.equal(f.published.length, 2);
  });

  test('settled neutral reset still cancels old work and removes its displayed effect immediately', async () => {
    const f = fixture();
    f.subject.requestInteractiveAdjustment(f.bridge(() => session(75)));
    f.nextTimer();
    f.subject.requestFastThenFinalAdjustment(f.bridge(() => session(0)));
    assert.equal(f.calls[0].token.cancelled, true);
    assert.deepEqual(f.removed, [{ id: 'workflow-result', removeFile: false }]);
    await f.complete(f.calls[0]);
    assert.equal(f.published.length, 0);
    assert.equal(f.calls.length, 1, 'settled neutral does not waste another pixel render');
    assert.equal(f.timers.size, 0);
  });

  test('opted-in continuous dragging publishes completed true drafts in order and still renders the latest input', async () => {
    const f = fixture();
    let current = session(10);
    const bridge = f.bridge(() => current);
    bridge.isRasterGestureActive = (id) => id === current.selectedLayerId;
    f.subject.requestInteractiveAdjustment(bridge);
    f.nextTimer();
    for (const contrast of [20, 30, 40]) {
      current = session(contrast);
      f.subject.requestInteractiveAdjustment(bridge);
    }
    await f.complete(f.calls[0]);
    assert.deepEqual(f.published.map((entry) => JSON.parse(entry.signature).contrast), [10],
      'a true completed frame must not be starved by faster touch samples');
    f.nextTimer();
    assert.equal(f.calls[1].layer.contrast, 40, 'queued work coalesces to the newest input');
    for (const contrast of [50, 60]) {
      current = session(contrast);
      f.subject.requestInteractiveAdjustment(bridge);
    }
    await f.complete(f.calls[1]);
    f.nextTimer();
    assert.equal(f.calls[2].layer.contrast, 60);
    await f.complete(f.calls[2]);
    assert.deepEqual(f.published.map((entry) => JSON.parse(entry.signature).contrast), [10, 40, 60]);
    assert.deepEqual(f.published.map((entry) => entry.result.version), [1, 2, 3]);
    assert.equal(f.discarded.length, 0);
    assert.equal(f.timers.size, 0);
  });

  test('release rejects an outdated moving draft even if a bridge opt-in remains true', async () => {
    const f = fixture();
    let current = session(10);
    const bridge = f.bridge(() => current);
    bridge.isRasterGestureActive = () => true;
    f.subject.requestInteractiveAdjustment(bridge);
    f.nextTimer();
    current = session(50);
    f.subject.requestFinalAdjustment(bridge, 0);
    await f.complete(f.calls[0]);
    assert.equal(f.published.length, 0, 'pending final takes precedence over moving-draft opt-in');
    assert.equal(f.discarded.length, 1);
    f.nextTimer();
    assert.equal(f.calls[1].layer.contrast, 50);
    assert.equal(f.calls[1].longestEdge, 2048);
    await f.complete(f.calls[1]);
    assert.equal(f.published.length, 1);
    assert.equal(JSON.parse(f.published[0].signature).contrast, 50);
  });

  test('an opt-in cannot publish an obsolete task after a new gesture cancels its token', async () => {
    const f = fixture();
    let current = session(10);
    const bridge = f.bridge(() => current);
    bridge.isRasterGestureActive = () => true;
    f.subject.requestInteractiveAdjustment(bridge);
    f.nextTimer();
    f.subject.cancelAdjustment('workflow-result');
    current = session(70);
    f.subject.requestInteractiveAdjustment(bridge);
    f.nextTimer();
    await f.complete(f.calls[0]);
    assert.equal(f.published.length, 0);
    assert.equal(f.discarded.length, 1);
    await f.complete(f.calls[1]);
    assert.equal(f.published.length, 1);
    assert.equal(JSON.parse(f.published[0].signature).contrast, 70);
  });

  test('moving-draft opt-in never crosses project, source, display source, or selected-layer boundaries', async () => {
    const mutations = [
      (value) => { value.document.projectId = 'another-project'; },
      (value) => { value.document.layers[0].assetUri = '/sandbox/another-result.png'; },
      (value) => { value.document.layers[0].displayAssetUri = '/sandbox/new-proxy.png'; },
      (value) => { value.selectedLayerId = 'another-layer'; }
    ];
    for (const mutate of mutations) {
      const f = fixture();
      let current = session(10);
      const bridge = f.bridge(() => current);
      bridge.isRasterGestureActive = () => true;
      f.subject.requestInteractiveAdjustment(bridge);
      f.nextTimer();
      current = session(10);
      mutate(current);
      await f.complete(f.calls[0]);
      assert.equal(f.published.length, 0, 'even equal adjustment values cannot cross a source boundary');
      assert.equal(f.discarded.length, 1);
      f.subject.cancelAllAdjustments();
    }
  });
});
