// Independent algorithm properties. These are expected to FAIL before the audited defects are fixed.
// Production ArkTS bodies and TS kernels run unchanged; only platform scheduling/files are replaced.
import assert from 'node:assert/strict';
import test from 'node:test';
import { loadRenderProduction } from '../../../apps/harmony/tests/helpers/render-production-fixture.mjs';
import * as multiBand from '../../../apps/harmony/entry/src/main/ets/services/workflow/MultiBandBlendMath.ts';
import * as projective from '../../../apps/harmony/entry/src/main/ets/services/workflow/ProjectiveAlignmentMath.ts';
import * as panorama from '../../../apps/harmony/entry/src/main/ets/services/workflow/PanoramaAlignmentMath.ts';
import * as photometric from '../../../apps/harmony/entry/src/main/ets/services/workflow/PanoramaPhotometricMath.ts';
import * as stripe from '../../../apps/harmony/entry/src/main/ets/services/workflow/WorkflowStripeMath.ts';
import * as stack from '../../../apps/harmony/entry/src/main/ets/services/workflow/StackModeMath.ts';
import { fuseWorkflowStackStripe } from '../../../apps/harmony/entry/src/main/ets/services/workflow/WorkflowTaskPoolMath.ts';

const load = (file, name, dependencies) => loadRenderProduction(`services/workflow/${file}`, name, dependencies);
const Raster = load('WorkflowRasterService.ets', 'WorkflowRasterService', stripe);
const panoramaWorker = load('WorkflowTaskPoolService.ets', 'workflowPanoramaBlendWorker', {
  ...multiBand, taskpool: { Task: { isCanceled: () => false } }
});
const envelope = { job: { jobId: 'algorithm-audit' }, task: { parameters: {} }, assetSet: { assets: [] } };
const state = { outputDirectory: '/virtual-audit' };

function solid(width, height, rgba) {
  const pixels = new Uint8Array(width * height * 4);
  for (let offset = 0; offset < pixels.length; offset += 4) pixels.set(rgba, offset);
  return pixels;
}
function pixel(pixels, width, x, y) {
  return [...pixels.subarray((y * width + x) * 4, (y * width + x) * 4 + 4)];
}
function fixture() {
  const files = new Map();
  const branches = [];
  const fileIo = {
    OpenMode: { READ_WRITE: 1, CREATE: 2, TRUNC: 4 },
    openSync(path) { files.set(path, new Uint8Array()); return { fd: path }; },
    closeSync() {}, fsyncSync() {}, statSync: (path) => ({ size: files.get(path)?.length ?? 0 })
  };
  const runtime = {
    cooperate: async () => {}, assertJobRunning() {}, report: async () => {},
    readRawRows(store, start, count) {
      assert.ok(start >= 0 && start + count <= store.height, 'fixture input rows must be valid');
      return files.get(store.path).slice(start * store.width * 4, (start + count) * store.width * 4);
    },
    writeAllBytes(fd, bytes) {
      const previous = files.get(fd);
      const result = new Uint8Array(previous.length + bytes.length);
      result.set(previous); result.set(bytes, previous.length); files.set(fd, result);
    },
    assertRawSize(path, width, height, channels) {
      assert.equal(files.get(path).length, width * height * channels, 'production output size');
    }
  };
  const dependencies = {
    ...stripe, ...multiBand, ...projective, ...panorama, ...photometric, ...stack,
    fileIo, WorkflowRasterService: Raster, WorkflowExecutionRuntimeService: runtime,
    WorkflowJobService: { shouldStop: () => false },
    WorkflowTaskPoolService: {
      createCancelToken: () => ({ cancelled: false }), cancel: (token) => { token.cancelled = true; },
      async blendPanoramaStripeOwned(previous, incoming, mask, width, height, options) {
        return new Uint8Array(panoramaWorker(previous.buffer, incoming.buffer, mask.buffer,
          width, height, JSON.stringify(options)));
      },
      async fuseStackStripe(samples, width, height, options) {
        branches.push('worker');
        return fuseWorkflowStackStripe(samples, width, height, options);
      }
    }
  };
  return {
    files, branches,
    add(path, width, height, pixels) { files.set(path, pixels); return { path, width, height }; },
    Panorama: load('PanoramaBlendService.ets', 'PanoramaBlendService', dependencies),
    Focus: load('FocusStackWorkflowExecutor.ets', 'FocusStackWorkflowExecutor', dependencies),
    Stack: load('StackWorkflowExecutor.ets', 'StackWorkflowExecutor', dependencies)
  };
}

test('controls: full-coverage equal inputs survive all three production kernels', async () => {
  const width = 64, height = 64, rgba = [40, 100, 180, 255];
  const source = solid(width, height, rgba);
  const blended = new Uint8Array(panoramaWorker(source.slice().buffer, source.slice().buffer,
    new Uint8Array(width * height).fill(137).buffer, width, height,
    JSON.stringify({ levels: 5, maximumPixels: width * height })));
  assert.deepEqual(blended, source, 'panorama with matching coverage is identity');
  const f = fixture();
  const stores = [f.add('same-a', width, height, source), f.add('same-b', width, height, source.slice())];
  await f.Focus.focusStackStriped({}, envelope, stores, '/control-focus', '/control-map', 0.35, state);
  assert.deepEqual(f.files.get('/control-focus'), source, 'equal focus inputs are identity');
  for (const count of [24, 27]) {
    await f.Stack.stackStriped({}, envelope, Array.from({ length: count }, () => stores[0]),
      '/control-stack', 'average', state, 'denoise', 0,
      { outlierRejection: 60, motionSmoothing: 100, objectSensitivity: 70, trailGapRepairRadius: 0 });
    assert.deepEqual(f.files.get('/control-stack'), source, `opaque ${count}-frame stack is identity`);
  }
});

test('B01: identical opaque colours remain constant through production panorama warp, masks and blend', async (t) => {
  const f = fixture();
  const width = 256, height = 128, sourceWidth = 160;
  const rgba = [128, 128, 128, 255];
  const stores = [0, 96].map((shift, frameIndex) => ({
    frameIndex,
    store: f.add(`frame-${frameIndex}`, sourceWidth, height, solid(sourceWidth, height, rgba)),
    pose: { h: [1, 0, shift, 0, 1, 0, 0, 0, 1] },
    inversePose: { h: [1, 0, -shift, 0, 1, 0, 0, 0, 1] },
    bounds: { minimumX: shift, minimumY: 0, maximumX: shift + sourceWidth - 1,
      maximumY: height - 1, width: sourceWidth, height },
    gains: { red: 1, green: 1, blue: 1 },
    // A valid vertical seam entirely within the known overlap; production computes every weight.
    seam: frameIndex === 0 ? undefined : {
      axis: 'vertical', start: 0, values: new Array(height).fill(128),
      overlapMinimumX: 96, overlapMinimumY: 0, overlapMaximumX: 160, overlapMaximumY: height,
      currentOnPositiveSide: true, meanEnergy: 0
    }
  }));
  await f.Panorama.composePanoramaGraphStriped({}, envelope, stores, '/panorama', '/seam',
    { minimumX: 0, minimumY: 0, maximumX: width - 1, maximumY: height - 1, width, height },
    'perspective', state);
  const output = f.files.get('/panorama');
  const row = [94, 95, 96, 97, 100, 110, 128, 150, 158, 159, 160, 161].map((x) => ({
    x, rgba: pixel(output, width, x, 64)
  }));
  let maximumError = 0, worstPixel = {};
  for (let offset = 0; offset < output.length; offset += 4) {
    assert.equal(output[offset + 3], 255, 'the complete panorama is covered by opaque photographs');
    for (let channel = 0; channel < 3; channel++) {
      const error = Math.abs(output[offset + channel] - rgba[channel]);
      if (error > maximumError) {
        maximumError = error;
        const x = offset / 4 % width, y = Math.floor(offset / 4 / width);
        worstPixel = { x, y, rgba: pixel(output, width, x, y) };
      }
    }
  }
  t.diagnostic(JSON.stringify({ expected: rgba, maximumError, worstPixel, row }));
  assert.ok(maximumError <= 1, `constant colour must survive blending; maximum error=${maximumError}`);
});

test('B02: a missing focus sample cannot replace an available opaque sample', async (t) => {
  const f = fixture();
  const width = 64, height = 64, rgba = [128, 128, 128, 255];
  const intact = solid(width, height, rgba);
  const hole = intact.slice();
  hole.set([0, 0, 0, 0], (32 * width + 32) * 4);
  const stores = [f.add('intact', width, height, intact), f.add('one-hole', width, height, hole)];
  await f.Focus.focusStackStriped({}, envelope, stores, '/focus', '/focus-map', 0.35, state);
  const actual = pixel(f.files.get('/focus'), width, 32, 32);
  t.diagnostic(JSON.stringify({ expected: rgba, actual,
    intactScore: f.Focus.alignedFocusScore(intact, width, height, 32, 32),
    missingScore: f.Focus.alignedFocusScore(hole, width, height, 32, 32) }));
  assert.deepEqual(actual, rgba, 'valid uniform data must win over a transparent hole');
});

test('B03: repeating the same denoise sample distribution across the worker threshold preserves colour', async (t) => {
  const rgba = [40, 100, 180, 255], width = 64, height = 64;
  const outputs = [];
  for (const repetitions of [8, 9]) {
    const f = fixture(), stores = [];
    for (let group = 0; group < repetitions; group++) for (let member = 0; member < 3; member++) {
      const data = solid(width, height, rgba);
      if (member === 2) data.set([0, 0, 0, 0], (32 * width + 32) * 4);
      stores.push(f.add(`frame-${group}-${member}`, width, height, data));
    }
    await f.Stack.stackStriped({}, envelope, stores, '/stack', 'average', state, 'denoise', 0,
      { outlierRejection: 60, motionSmoothing: 100, objectSensitivity: 70, trailGapRepairRadius: 0 });
    outputs.push({ frames: stores.length, workerCalls: f.branches.length,
      rgba: pixel(f.files.get('/stack'), width, 32, 32) });
  }
  t.diagnostic(JSON.stringify({ expected: rgba, outputs }));
  assert.deepEqual(outputs[0].rgba, outputs[1].rgba,
    'repeating the same distribution must not change the algorithm when scheduling switches');
  assert.deepEqual(outputs[0].rgba, rgba, 'missing measurements must not bias opaque colour');
});
