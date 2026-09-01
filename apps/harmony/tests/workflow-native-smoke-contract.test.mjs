import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import { isWorkflowDiagnosticImage, selectAttachableWorkflowImages } from '../entry/src/main/ets/services/workflow/WorkflowOutputDeliveryMath.ts';
import { primaryWorkflowImageArtifact } from '../entry/src/main/ets/services/workflow/WorkflowPresentationMath.ts';
import {
  applyAdjustmentGlobalTone, createAdjustmentGlobalToneKernel, createLinearToSrgbLut,
  createSrgbToLinearByteLut, sampleAdjustmentCurveLut, srgbToLinearChannel
} from '../entry/src/main/ets/services/render/AdjustmentColorMath.ts';
import { applyPhotographicTone, createPhotographicToneKernel, remapPhotographicLuminance } from '../entry/src/main/ets/services/render/PhotographicToneMath.ts';
import { createPhotographicCurveLut } from '../entry/src/main/ets/services/render/PhotographicCurveMath.ts';

const source = readFileSync(new URL('../entry/src/main/ets/services/dev/WorkflowNativeSmokeService.ets', import.meta.url), 'utf8');
const previewSource = readFileSync(new URL('../entry/src/main/ets/services/dev/AdjustmentPreviewNativeSmokeService.ets', import.meta.url), 'utf8');

function previewSubject(overrides = {}) {
  const body = previewSource.slice(previewSource.indexOf('export class ')).replace('export class ', 'class ');
  return runInNewContext(stripTypeScriptTypes(`${body}\nAdjustmentPreviewNativeSmokeService;`), {
    WIDTH: 1440, HEIGHT: 960, COLUMNS: 4, ROWS: 3, Uint8Array, ...overrides
  });
}

describe('显式 Debug 原生工作流冒烟边界', () => {
  test('执行真实入口：release、普通Want、错误版本均不运行，显式Debug触发只运行一次', async () => {
    const methods = source.slice(source.indexOf('  private static running:'), source.indexOf('  private static cases('));
    const runtime = stripTypeScriptTypes(`class WorkflowNativeSmokeService {\n${methods}\nstatic run() { return invoke(); }\n}\nWorkflowNativeSmokeService;`);
    let invocations = 0;
    let finish;
    const BuildProfile = { DEBUG: false };
    const subject = runInNewContext(runtime, {
      BuildProfile, hilog: { error() { assert.fail('入口不应抛出异常'); } },
      invoke() { invocations++; return new Promise((resolve) => { finish = resolve; }); }
    });
    subject.startIfRequested({}, { parameters: { lumenWorkflowSmoke: 'v1' } });
    BuildProfile.DEBUG = true;
    subject.startIfRequested({}, {});
    subject.startIfRequested({}, { parameters: { lumenWorkflowSmoke: 'v2' } });
    assert.equal(invocations, 0);
    subject.startIfRequested({}, { parameters: { lumenWorkflowSmoke: 'v1' } });
    subject.startIfRequested({}, { parameters: { lumenWorkflowSmoke: 'v1' } });
    assert.equal(invocations, 1);
    finish();
    await Promise.resolve();
    await Promise.resolve();
  });

  test('必须同时满足 Debug、精确 Want 参数且无并发运行，正常启动无工作', () => {
    assert.match(source, /BuildProfile\.DEBUG !== true \|\| want\.parameters\?\.\['lumenWorkflowSmoke'\] !== 'v1'/);
    assert.ok(source.indexOf('BuildProfile.DEBUG !== true') < source.indexOf('WorkflowNativeSmokeService.run(context,'));
    assert.match(source, /WorkflowNativeSmokeService\.running\) return/);
  });

  test('仅创建独立夹具和标识项目，使用真实导入、校验、执行、交付服务', () => {
    assert.match(source, /lumen-dev-workflow-smoke/);
    assert.match(source, /示例 ·/);
    assert.doesNotMatch(source, /`\[开发验证\]/);
    for (const call of ['WorkflowPngService.writePng', 'AssetSetRepositoryService.createFromUris',
      'AssetSetRepositoryService.updateReview', 'WorkflowJobService.createTask',
      'WorkflowExecutionService.executeJob', 'WorkflowResultDeliveryService.ensureWorkflowOutputAttached']) {
      assert.ok(source.includes(call), call);
    }
    assert.doesNotMatch(source, /deleteProject|discardManagedAsset|cleanupDirectory|unlinkSync|FeatureGateService|remoteAccess/);
  });

  test('覆盖六种执行器、四种堆栈意图、PNG序列和真实MP4', () => {
    for (const kind of ['hdr', 'focus-stack', 'stack', 'panorama', 'milky-way-star-reduction', 'timelapse']) {
      assert.ok(source.includes(`kind: '${kind}'`));
    }
    for (const intent of ['denoise', 'long-exposure', 'remove-people', 'light-trails']) {
      assert.ok(source.includes(`stackIntent: '${intent}'`));
    }
    assert.match(source, /video: false/);
    assert.match(source, /video: true/);
  });

  test('成功依赖真实落盘产物解码/文件头，且明确不是画质性能验收', () => {
    assert.match(source, /await source\.createPixelMap\(\)/);
    assert.match(source, /isMp4FtypHeader/);
    assert.match(source, /bytes === artifact\.sizeBytes/);
    assert.match(source, /not camera image-quality or performance acceptance/);
    assert.ok(source.indexOf('await WorkflowNativeSmokeService.verifyArtifact') < source.indexOf("result.status = 'passed'"));
  });

  test('精调回归完整交付诊断并拒绝锁定或非主成片选择，不能只验证主结果交付', async () => {
    const start = source.indexOf('  private static async verifyRefinement(');
    const methods = source.slice(start, source.indexOf('  private static async verifyArtifact(', start));
    const runtime = stripTypeScriptTypes(`class WorkflowNativeSmokeService {\n${methods}\n}\nWorkflowNativeSmokeService;`);
    const outputs = ['star-reduction-result', 'star-reduction-mask', 'milky-way-sky-stack'].map((role) => ({
      artifactId: role, role, uri: `/test/${role}.png`, mimeType: 'image/png', sizeBytes: 12
    }));
    for (const invalid of ['locked-main', 'diagnostic']) {
      const attached = [];
      const subject = runInNewContext(runtime, {
        isWorkflowDiagnosticImage, selectAttachableWorkflowImages, primaryWorkflowImageArtifact,
        WorkflowResultDeliveryService: { async ensureWorkflowOutputAttached(_context, jobId, artifactId) {
          assert.equal(jobId, 'test-job'); attached.push(artifactId);
        } },
        ProjectRepositoryService: { loadProjectSnapshot() { return {
          selectedLayerId: 'selected', document: { layers: [{ id: 'selected',
            sourceWorkflowJobId: 'test-job', visible: true, locked: invalid === 'locked-main',
            sourceArtifactId: invalid === 'diagnostic' ? 'star-reduction-mask' : 'star-reduction-result' }]
          }
        }; } }
      });
      await assert.rejects(subject.verifyRefinement({}, 'test-project', { jobId: 'test-job', outputs }),
        /完整交付后未选中当前任务的可编辑主成片/);
      assert.deepEqual(attached, outputs.map((output) => output.artifactId));
    }
  });

  test('精调参数仅写入克隆，保留诊断保护，并明确不代表 UI 拖动验证', () => {
    const start = source.indexOf('  private static async verifyRefinement(');
    const method = source.slice(start, source.indexOf('  private static async verifyArtifact(', start));
    assert.match(method, /EditorSessionService\.cloneSession\(project\)/);
    for (const call of ['setLayerExposure', 'setLayerTemperature', 'setLayerTexture', 'setLayerGeometry']) {
      assert.ok(method.includes(`EditorSessionService.${call}(edited, layerId,`), call);
    }
    assert.match(method, /diagnostic === undefined \|\| diagnostic\.visible \|\| !diagnostic\.locked/);
    assert.match(method, /JSON\.stringify\(ProjectRepositoryService\.loadProjectSnapshot\(context, projectId\)\) !== persistedBefore/);
    assert.doesNotMatch(method, /saveProject|toggleLayerLock|setLayerVisibility/);
    assert.match(method, /not UI slider gesture validation/);
    assert.match(source, /'REFINEMENT %\{public\}s %\{public\}s'/);
  });

  test('对比度专用验证提前分流，不运行风光合成任务', async () => {
    const start = source.indexOf('  private static async run(context:');
    const method = source.slice(start, source.indexOf('  private static async runCase(', start));
    const runtime = stripTypeScriptTypes(`class WorkflowNativeSmokeService {\n${method}\n}\nWorkflowNativeSmokeService;`);
    let calls = 0;
    const subject = runInNewContext(runtime, {
      AdjustmentPreviewNativeSmokeService: { async run(context) { assert.equal(context.test, true); calls++; } }
    });
    await subject.run({ test: true }, 'adjustment-preview');
    assert.equal(calls, 1);
  });

  test('对比度验证额外拒绝 release，且不读写持久项目或清理共享缓存', async () => {
    await previewSubject({ BuildProfile: { DEBUG: false } }).run({});
    assert.doesNotMatch(previewSource, /ProjectRepositoryService|saveProject|loadProject|clearCache|invalidateLayer/);
    assert.match(previewSource, /lumen-dev-adjustment-smoke/);
    assert.match(previewSource, /not camera quality, UI gesture or compositor flash validation/);
    assert.match(previewSource, /const values: number\[\] = \[50, -40, 0\]/);
    assert.match(previewSource, /equalBytes\(originalBytes, afterBytes\)/);
    assert.match(previewSource, /JSON\.stringify\(session\) === sessionBefore/);
  });

  test('实际策略尺寸和 tile 进入同一原生精调服务，抽样结束仅释放本次产物', async () => {
    const requests = [];
    const released = [];
    const subject = previewSubject({
      resolveAdjustmentRenderProfile(device, intent) {
        assert.equal(device, 'pad');
        return { longestEdge: intent === 'interactive' ? 480 : 1440, tileSize: intent === 'interactive' ? 96 : 128 };
      },
      AdjustmentPreviewService: {
        createToken(version) { return { version, cancelled: false }; },
        async render(context, layer, edge, token, policy) {
          requests.push({ context, layer, edge, token, policy });
          return { uri: `/test/${edge}`, usedOriginalSource: false };
        },
        discardUnpublishedPreview(result) { released.push(result.uri); }
      }
    });
    subject.readFrame = async (path, usedOriginalSource) => ({ width: Number(path.split('/').at(-1)), usedOriginalSource });
    const layer = { id: 'test-layer', contrast: 50 };
    await subject.renderFrame({}, layer, true, 1);
    await subject.renderFrame({}, layer, false, 2);
    assert.deepEqual(requests.map((request) => [request.edge, request.policy.tileSize, request.token.version]),
      [[480, 96, 1], [1440, 128, 2]]);
    assert.ok(requests.every((request) => request.layer === layer));
    assert.deepEqual(released, ['/test/480', '/test/1440']);
  });

  test('有内存精确帧时直接采样而不是解码原图，并在成功和异常时仅释放一次', async () => {
    for (const failRead of [false, true]) {
      let releaseCount = 0;
      let discardCount = 0;
      const pixelMap = { async release() { releaseCount++; } };
      const subject = previewSubject({
        resolveAdjustmentRenderProfile() { return { longestEdge: 480, tileSize: 96 }; },
        AdjustmentPreviewService: {
          createToken(version) { return { version }; },
          async render() { return { uri: '/source.png', sourceUri: '/source.png', pixelMap, usedOriginalSource: false }; },
          discardUnpublishedPreview() { discardCount++; }
        }
      });
      subject.readFrame = async () => assert.fail('不得以 result.uri 指向的原图替代内存输出');
      subject.samplePixelMap = async (actual, original) => {
        assert.equal(actual, pixelMap);
        assert.equal(original, false);
        if (failRead) throw new Error('sample failure');
        return { width: 480 };
      };
      if (failRead) await assert.rejects(subject.renderFrame({}, {}, true, 1), /sample failure/);
      else assert.equal((await subject.renderFrame({}, {}, true, 1)).width, 480);
      assert.equal(releaseCount, 1);
      assert.equal(discardCount, 1);
    }
  });

  test('非中性输出没有内存帧且 URI 仍是原图时自检失败，不默默比较两份原图', async () => {
    const subject = previewSubject({
      resolveAdjustmentRenderProfile() { return { longestEdge: 480, tileSize: 96 }; },
      AdjustmentPreviewService: {
        createToken() { return {}; },
        async render() { return { uri: '/source.png', sourceUri: '/source.png', usedOriginalSource: false }; },
        discardUnpublishedPreview() {}
      }
    });
    subject.readFrame = async () => assert.fail('无实际输出不可读取原图冒充');
    await assert.rejects(subject.renderFrame({}, {}, true, 1), /不能以原图替代自检/);
  });

  test('原图、编码文件解码和内存帧均断言实际 sRGB，不能仅重新贴标签', async () => {
    const checked = [];
    const pixelMap = {
      async getImageInfo() { return { size: { width: 4, height: 3 } }; },
      async readPixelsToBuffer(buffer) { new Uint8Array(buffer).fill(128); },
      async release() {}
    };
    const subject = previewSubject({
      fileIo: { OpenMode: { READ_ONLY: 0 }, openSync() { return { fd: 7 }; }, closeSync() {} },
      image: { PixelMapFormat: { RGBA_8888: 1 }, createImageSource() { return {
        async createPixelMap() { return pixelMap; }, async release() {}
      }; } },
      ImageColorProfileService: { assertPixelMapProfile(actual, expected) {
        assert.equal(actual, pixelMap); assert.equal(expected, 'sRGB'); checked.push(expected);
      } }
    });
    await subject.readFrame('/source.png', true);
    await subject.readFrame('/rendered.png', false);
    await subject.samplePixelMap(pixelMap, false);
    assert.equal(checked.length, 3);
    assert.doesNotMatch(previewSource, /setColorSpace|convertWorkingSrgbPixelMap/);
  });

  test('读图构造或任意释放步骤抛错仍逐一释放已有资源，不因前一release失败漏FD', async () => {
    for (const failure of ['open', 'create-source', 'decode', 'sample', 'pixel-release', 'source-release', 'close']) {
      const calls = [];
      const fail = (stage) => {
        calls.push(stage);
        if (failure === stage) throw new Error(`fixture ${stage}`);
      };
      const pixelMap = { async release() { fail('pixel-release'); } };
      const subject = previewSubject({
        fileIo: { OpenMode: { READ_ONLY: 0 }, openSync() { fail('open'); return { fd: 7 }; },
          closeSync(file) { assert.equal(file.fd, 7); fail('close'); } },
        image: { PixelMapFormat: { RGBA_8888: 1 }, createImageSource(fd) {
          assert.equal(fd, 7); fail('create-source');
          return { async createPixelMap() { fail('decode'); return pixelMap; },
            async release() { fail('source-release'); } };
        } }
      });
      subject.samplePixelMap = async () => { fail('sample'); return { width: 4, height: 3, samples: [] }; };
      await assert.rejects(subject.readFrame('/fixture.png', false, true), new RegExp(`fixture ${failure}`));
      assert.equal(calls.filter((stage) => stage === 'close').length, failure === 'open' ? 0 : 1);
      assert.equal(calls.filter((stage) => stage === 'source-release').length,
        ['open', 'create-source'].includes(failure) ? 0 : 1);
      assert.equal(calls.filter((stage) => stage === 'pixel-release').length,
        ['open', 'create-source', 'decode'].includes(failure) ? 0 : 1);
    }
  });

  test('目录和摘要写入异常向上层传播，fsync失败仍关闭；统计失败记入failed摘要', async () => {
    for (const failure of ['access', 'mkdir', 'summary-open', 'summary-sync', 'summary-close', 'fixture-stat']) {
      const calls = [];
      let persisted;
      const fail = (stage) => { calls.push(stage); if (stage === failure) throw new Error(`fixture ${stage}`); };
      const subject = previewSubject({
        BuildProfile: { DEBUG: true }, util: { generateRandomUUID: () => 'unique-run',
          TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text); } } },
        LOG_DOMAIN: 1, LOG_TAG: 'test', hilog: { info() {} },
        fileIo: { OpenMode: { CREATE: 1, READ_WRITE: 2 }, accessSync() { fail('access'); return false; },
          mkdirSync() { fail('mkdir'); }, statSync() { fail('fixture-stat'); return { size: 3 }; },
          openSync() { fail('summary-open'); return { fd: 9 }; },
          fsyncSync() { fail('summary-sync'); }, closeSync() { fail('summary-close'); } },
        WorkflowPngService: { async writePng() {} },
        WorkflowExecutionRuntimeService: { readExactBytes() { throw new Error('stop before imports'); },
          writeAllBytes(fd, bytes) { assert.equal(fd, 9); persisted = JSON.parse(new TextDecoder().decode(bytes)); } }
      });
      subject.createFixture = () => new Uint8Array([0, 0, 0, 255]);
      if (failure === 'fixture-stat') {
        await subject.run({ filesDir: '/test' });
        assert.equal(persisted.status, 'failed'); assert.equal(persisted.error, 'fixture fixture-stat');
      } else {
        await assert.rejects(subject.run({ filesDir: '/test' }), new RegExp(`fixture ${failure}`));
      }
      if (['summary-sync', 'summary-close', 'fixture-stat'].includes(failure)) {
        assert.equal(calls.filter((stage) => stage === 'summary-close').length, 1);
      }
    }
    assert.match(source, /WorkflowNativeSmokeService\.run\(context, caseId\)\.catch/);
    assert.match(source, /'FATAL %\{public\}s'/);
    assert.match(source, /\.finally\(\(\): void => \{\s*WorkflowNativeSmokeService\.running = false/);
  });

  test('12 个色块中心覆盖灰阶、暖冷颜色，夹具缓冲区独立且 alpha 不变', () => {
    const subject = previewSubject();
    const first = subject.createFixture();
    const samples = Array.from(subject.sampleCenters(first, 1440, 960));
    assert.equal(samples.length, 48);
    assert.deepEqual(samples.slice(0, 16), [16, 16, 16, 255, 64, 64, 64, 255, 128, 128, 128, 255, 240, 240, 240, 255]);
    for (let index = 3; index < samples.length; index += 4) assert.equal(samples[index], 255);
    first.fill(0);
    assert.equal(subject.createFixture()[0], 16);
    assert.equal(subject.equalBytes(new Uint8Array([1, 2]), new Uint8Array([1, 2])), true);
    assert.equal(subject.equalBytes(new Uint8Array([1, 2]), new Uint8Array([1, 3])), false);
    assert.equal(subject.equalBytes(new Uint8Array([1]), new Uint8Array([1, 2])), false);
  });

  test('真实比对拒绝颜色偏差、透明度变化和未生效，允许最多 2 码值误差', () => {
    const subject = previewSubject();
    const samples = Array.from(subject.sampleCenters(subject.createFixture(), 1440, 960));
    const original = { samples, width: 1440, height: 960, usedOriginalSource: true };
    const settled = { ...original, samples: samples.slice(), usedOriginalSource: false };
    settled.samples[0] += 12;
    const interactive = { ...settled, width: 480, height: 320, samples: settled.samples.slice() };
    interactive.samples[0] += 2;
    const evidence = subject.compareFrames(50, interactive, settled, original);
    assert.equal(evidence.maximumRgbDelta, 2);
    assert.equal(evidence.maximumSourceDelta, 12);
    assert.equal(evidence.opaqueSampleCount, 12);
    interactive.samples[0]++;
    assert.throws(() => subject.compareFrames(50, interactive, settled, original), /最大 RGB 差 3/);
    interactive.samples[0] = settled.samples[0];
    interactive.samples[3] = 254;
    assert.throws(() => subject.compareFrames(-40, interactive, settled, original), /alpha/);
    assert.throws(() => subject.compareFrames(-40, original, original, original), /未实际改变色块/);
    assert.throws(() => subject.compareFrames(50, { ...interactive, samples: [] }, settled, original), /长度/);
  });

  test('归零必须两种策略均返回原图且样本逐字节一致', () => {
    const subject = previewSubject();
    const samples = Array.from(subject.sampleCenters(subject.createFixture(), 1440, 960));
    const original = { samples, width: 1440, height: 960, usedOriginalSource: true };
    assert.equal(subject.compareFrames(0, original, original, original).neutralReturnsOriginal, true);
    assert.throws(() => subject.compareFrames(0, { ...original, usedOriginalSource: false }, original, original), /无损返回原图/);
    const changed = { ...original, samples: samples.slice() };
    changed.samples[0]++;
    assert.throws(() => subject.compareFrames(0, changed, changed, original), /无损返回原图/);
  });

  test('v2 原生数值验证覆盖真实 NAPI、TS 核心、灰阶、暗蓝天空和兼容旧配方，未把两份 Native 输出互比', () => {
    assert.match(previewSource, /NativeAdjustmentRenderService\.applyBasic\(pixels,/);
    assert.match(previewSource, /applyPhotographicTone\(decode\[fixtures\[offset\]\]/);
    assert.match(previewSource, /applyAdjustmentGlobalTone\(decode\[fixtures\[offset\]\]/);
    assert.match(previewSource, /maximumRgbDelta > 1/);
    assert.match(previewSource, /v1-contrast-10/);
    assert.match(previewSource, /v2-contrast-10/);
    assert.match(previewSource, /summary\.toneMath = AdjustmentPreviewNativeSmokeService\.verifyToneMath\(testLayer\)/);
    assert.ok(previewSource.indexOf('summary.toneMath =') < previewSource.indexOf("summary.status = 'passed'"));
  });

  test('数值自检执行 19 项配方且能拒绝 Native 不生效、色偏、alpha 改写', () => {
    const decode = createSrgbToLinearByteLut();
    const encode = createLinearToSrgbLut();
    const defaults = Object.fromEntries(['exposure', 'contrast', 'highlights', 'shadows', 'whites', 'blacks',
      'temperature', 'tint', 'vibrance', 'saturation', 'dehaze'].map((field) => [field, 0]));
    const create = (failure) => previewSubject({
      createSrgbToLinearByteLut, createLinearToSrgbLut, sampleAdjustmentCurveLut,
      applyPhotographicTone, createPhotographicToneKernel, applyAdjustmentGlobalTone, createAdjustmentGlobalToneKernel,
      LOG_DOMAIN: 1, LOG_TAG: 'test', hilog: { info() {} },
      AdjustmentPipelineService: { defaultAdjustments() { return { ...defaults }; } },
      NativeAdjustmentRenderService: { applyBasic(pixels, width, height, layer, a) {
        assert.equal(width, 266); assert.equal(height, 1);
        if (failure === 'no-effect') return;
        const input = { ...a, brightness: layer.brightness };
        const v2 = createPhotographicToneKernel(input);
        const legacy = createAdjustmentGlobalToneKernel(input);
        const result = [0, 0, 0];
        for (let offset = 0; offset < pixels.length; offset += 4) {
          const rgb = [decode[pixels[offset]], decode[pixels[offset + 1]], decode[pixels[offset + 2]]];
          if (a.toneModelVersion === 2) applyPhotographicTone(...rgb, v2, result);
          else applyAdjustmentGlobalTone(...rgb, legacy, result);
          for (let channel = 0; channel < 3; channel++) pixels[offset + channel] = Math.round(sampleAdjustmentCurveLut(encode, result[channel]) * 255);
        }
        if (failure === 'alpha') pixels[3] = 17;
        if (failure === 'color-bias') pixels[0] = 50;
      } }
    });
    const evidence = create().verifyToneMath({ id: 'isolated-fixture' });
    assert.equal(evidence.length, 19);
    assert.ok(evidence.some((item) => item.name === 'v2-wb-epsilon-brightness'));
    assert.ok(evidence.every((item) => item.maximumRgbDelta === 0 && item.alphaPreserved));
    assert.deepEqual(Array.from(evidence.find((item) => item.name === 'v1-contrast-10').darkSkyRgb), [0, 0, 38]);
    assert.ok(evidence.find((item) => item.name === 'v2-contrast-10').darkSkyRgb[0] > 0);
    assert.throws(() => create('no-effect').verifyToneMath({}), /Native\/TS/);
    assert.throws(() => create('alpha').verifyToneMath({}), /alpha/);
    assert.throws(() => create('color-bias').verifyToneMath({}), /灰阶/);
  });

  test('真实主曲线验证分别记录暗部 4%/48%，走交互/最终策略且不改原图层', async () => {
    const colors = [[16, 16, 16], [64, 64, 64], [128, 128, 128], [240, 240, 240],
      [180, 64, 48], [48, 168, 72], [48, 72, 184], [208, 176, 48],
      [40, 144, 152], [168, 56, 152], [176, 120, 88], [40, 64, 88]];
    const original = { samples: colors.flatMap((rgb) => [...rgb, 255]), usedOriginalSource: true };
    const layer = { id: 'independent-fixture', adjustments: { untouched: true } };
    const before = JSON.stringify(layer);
    const requests = [];
    const subject = previewSubject({
      AdjustmentPipelineService: { defaultAdjustments() { return {}; } },
      LOG_DOMAIN: 1, LOG_TAG: 'test', hilog: { info() {} }
    });
    subject.verifyCurveMath = (edited) => {
      assert.equal(edited.adjustments.toneModelVersion, 2);
      return 0;
    };
    subject.renderFrame = async (_context, edited, interactive, version) => {
      requests.push([edited.adjustments.toneCurve[1].output, interactive, version]);
      assert.notEqual(edited, layer);
      assert.equal(edited.adjustments.toneModelVersion, 2);
      assert.deepEqual(Array.from(edited.adjustments.toneCurve, (point) => point.input), [0, 0.25, 0.5, 0.75, 1]);
      assert.equal(edited.adjustments.toneCurve[2].output, 0.5);
      assert.equal(edited.adjustments.toneCurve[3].output, 0.75);
      return { samples: original.samples.map((value, index) => index % 4 === 3 ? value : Math.round(value * 0.9)),
        width: interactive ? 480 : 1440, usedOriginalSource: false };
    };
    const evidence = await subject.verifyCurveFrames({}, layer, original);
    assert.deepEqual(requests, [[0.04, true, 101], [0.04, false, 102], [0.48, true, 103], [0.48, false, 104]]);
    assert.equal(evidence.length, 2);
    assert.ok(evidence.every((item) => item.maximumRgbDelta === 0 && item.neutralGrayMonotone && item.blueChannelOrder));
    assert.ok(evidence.every((item) => item.maximumNativeTsDelta === 0 && item.elapsedMs >= 0));
    assert.equal(JSON.stringify(layer), before);
    assert.match(previewSource, /summary\.curveResults = await AdjustmentPreviewNativeSmokeService\.verifyCurveFrames/);
    assert.match(previewSource, /'CURVE %\{public\}s'/);

    const render = subject.renderFrame;
    for (const failure of ['parity', 'no-effect', 'gray', 'blue', 'alpha', 'original']) {
      subject.renderFrame = async (...args) => {
        const frame = await render(...args);
        if (failure === 'parity' && args[2]) frame.samples[16] += 2;
        if (failure === 'no-effect') frame.samples = original.samples.slice();
        if (failure === 'gray') frame.samples[0] += 10;
        if (failure === 'blue') frame.samples[24] = 255;
        if (failure === 'alpha') frame.samples[3] = 0;
        if (failure === 'original') frame.usedOriginalSource = true;
        return frame;
      };
      await assert.rejects(subject.verifyCurveFrames({}, layer, original), /主曲线/);
    }
  });

  test('曲线自检独立比较 Native 与 TS，不生效和 alpha 损坏均失败', () => {
    const decode = createSrgbToLinearByteLut();
    const encode = createLinearToSrgbLut();
    const layer = { adjustments: { toneModelVersion: 2, toneCurve: [
      { input: 0, output: 0 }, { input: 0.25, output: 0.48 }, { input: 0.5, output: 0.5 },
      { input: 0.75, output: 0.75 }, { input: 1, output: 1 }
    ] } };
    const subject = previewSubject({
      createSrgbToLinearByteLut, createLinearToSrgbLut, createPhotographicCurveLut,
      sampleAdjustmentCurveLut, srgbToLinearChannel, remapPhotographicLuminance,
      NativeAdjustmentRenderService: { applyBasic(pixels, width, height, suppliedLayer, a) {
        assert.equal(suppliedLayer, layer); assert.equal(a, layer.adjustments);
        assert.equal(width, 266); assert.equal(height, 1);
        const curve = createPhotographicCurveLut(a.toneCurve);
        const result = [0, 0, 0];
        for (let offset = 0; offset < pixels.length; offset += 4) {
          const rgb = [decode[pixels[offset]], decode[pixels[offset + 1]], decode[pixels[offset + 2]]];
          const encoded = sampleAdjustmentCurveLut(encode, rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722);
          remapPhotographicLuminance(...rgb, srgbToLinearChannel(sampleAdjustmentCurveLut(curve, encoded)), result);
          for (let channel = 0; channel < 3; channel++) pixels[offset + channel] = Math.round(sampleAdjustmentCurveLut(encode, result[channel]) * 255);
        }
      } }
    });
    assert.equal(subject.verifyCurveMath(layer), 0);
    const broken = previewSubject({
      createSrgbToLinearByteLut, createLinearToSrgbLut, createPhotographicCurveLut,
      sampleAdjustmentCurveLut, srgbToLinearChannel, remapPhotographicLuminance,
      NativeAdjustmentRenderService: { applyBasic() {} }
    });
    assert.throws(() => broken.verifyCurveMath(layer), /原生主曲线与 TS/);
    const alpha = previewSubject({
      createSrgbToLinearByteLut, createLinearToSrgbLut, createPhotographicCurveLut,
      sampleAdjustmentCurveLut, srgbToLinearChannel, remapPhotographicLuminance,
      NativeAdjustmentRenderService: { applyBasic(pixels) { pixels[3] = 0; } }
    });
    assert.throws(() => alpha.verifyCurveMath(layer), /alpha/);
    assert.throws(() => subject.verifyCurveMath({ adjustments: { toneModelVersion: 1 } }), /v2/);
  });
});
