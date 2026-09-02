import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';

// 执行生产类，只替换平台文件 API、异步渲染和时钟；不重新实现待测生命周期。
function load(path, name, dependencies) {
  const body = readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8')
    .replace(/^import[\s\S]*?;\n/gm, '').replace(/^export \{[\s\S]*?\} from .*;\n/gm, '')
    .replace(/export /g, '');
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(body)};return ${name};`)
    (...Object.values(dependencies));
}
const flush = async () => { for (let i = 0; i < 12; i++) await Promise.resolve(); };
const png = Uint8Array.from([137, 80, 78, 71, 13, 10, 26, 10, 1]);

function canvasFixture() {
  const directory = '/cache/lumen-canvas-previews';
  const files = new Map([[directory, null]]);
  const calls = [];
  const io = {
    OpenMode: { READ_ONLY: 1 }, accessSync: (p) => files.has(p),
    mkdirSync: (p) => files.set(p, null), statSync: (p) => ({ size: files.get(p).length }),
    openSync: (p) => ({ fd: p }), closeSync() {},
    readSync: (fd, buffer) => { new Uint8Array(buffer).set(files.get(fd).subarray(0, buffer.byteLength)); return buffer.byteLength; },
    moveFileSync: (from, to) => { files.set(to, files.get(from)); files.delete(from); },
    unlinkSync: (p) => files.delete(p),
    listFileSync: (p) => [...files.keys()].filter((name) => name.startsWith(`${p}/`)).map((name) => name.slice(p.length + 1))
  };
  const Subject = load('services/render/CanvasCompositePreviewService.ets', 'CanvasCompositePreviewService', {
    fileIo: io,
    CanvasExportService: { renderCanvas: (...args) => new Promise((resolve, reject) => {
      files.set(args[1], png.slice()); calls.push({ args, resolve, reject });
    }) }
  });
  return { Subject, files, calls, io, directory, context: { cacheDir: '/cache' } };
}

describe('画布预览文件的发布所有权', () => {
  test('编码完成前后保留旧展示文件，接受新帧后只清理旧成品、不删除在途临时文件', async () => {
    const f = canvasFixture();
    const old = `${f.directory}/canvas-v1-100-1.png`;
    const pending = `${f.directory}/canvas-v3-300-3.tmp.png`;
    f.files.set(old, png); f.files.set(pending, png);
    const token = f.Subject.createToken(2);
    const promise = f.Subject.render(f.context, {}, 540, token);
    assert.equal(f.calls[0].args[4](), false, '取消检查传入真实导出链第五参数');
    f.calls[0].resolve();
    const result = await promise;
    assert.ok(f.files.has(old), '完成任务不代表页面已接受');
    f.Subject.retainPublishedPreview(f.context, result.uri);
    assert.equal(f.files.has(old), false);
    assert.ok(f.files.has(result.uri)); assert.ok(f.files.has(pending));
    f.Subject.discardUnpublishedPreview({ uri: '/documents/photo.png' });
    assert.ok(f.files.has(result.uri));
  });

  test('清缓存使在途任务失效；取消和过期完成都不重新发布缓存', async () => {
    for (const action of ['clear', 'cancel', 'replace']) {
      const f = canvasFixture();
      const token = f.Subject.createToken(1);
      const promise = f.Subject.render(f.context, {}, 540, token);
      if (action === 'clear') f.Subject.clearCache(f.context);
      else if (action === 'cancel') f.Subject.cancel(token);
      else f.Subject.createToken(2);
      assert.equal(f.calls[0].args[4](), true);
      f.calls[0].resolve();
      await assert.rejects(promise, (error) => ['CANCELLED', 'STALE_REQUEST'].includes(error.code));
      assert.equal([...f.files.keys()].filter((path) => path.endsWith('.png')).length, 0);
    }
  });

  test('目录创建失败进入标准渲染错误边界，不启动编码或留下半成品', async () => {
    const f = canvasFixture();
    f.files.delete(f.directory);
    f.io.mkdirSync = () => { throw new Error('injected directory failure'); };
    await assert.rejects(f.Subject.render(f.context, {}, 540, f.Subject.createToken(1)),
      (error) => error.code === 'RENDER_FAILED' && /injected directory/.test(error.message));
    assert.equal(f.calls.length, 0);
    assert.equal(f.files.size, 0);
  });

  test('渲染失败后的访问清理异常不替换主错误，另一候选仍尝试回收', async () => {
    const f = canvasFixture();
    const promise = f.Subject.render(f.context, {}, 540, f.Subject.createToken(1));
    const attempted = [];
    f.io.accessSync = (path) => { attempted.push(path); throw new Error('cleanup access failure'); };
    f.calls[0].reject(new Error('primary rendering failure'));
    await assert.rejects(promise,
      (error) => error.code === 'RENDER_FAILED' && error.message === 'primary rendering failure');
    assert.equal(attempted.length, 2);
    assert.match(attempted[0], /\.tmp\.png$/);
    assert.match(attempted[1], /-[0-9]+\.png$/);
  });

  for (const operation of ['accessSync', 'listFileSync', 'unlinkSync']) {
    test(`已发布帧的${operation}清理失败不倒置成功状态或删除当前画面`, () => {
      const f = canvasFixture();
      const current = `${f.directory}/canvas-v2-200-2.png`;
      f.files.set(current, png); f.files.set(`${f.directory}/canvas-v1-100-1.png`, png);
      f.io[operation] = () => { throw new Error(`injected ${operation}`); };
      assert.doesNotThrow(() => f.Subject.retainPublishedPreview(f.context, current));
      assert.ok(f.files.has(current));
    });
  }
});

describe('LUT与直方图新增I/O警告的失败传播', () => {
  test('LUT缓存文件检查失败在修改像素前拒绝，不降级成旧缓存成功；关闭LUT不读文件', async () => {
    const settings = { lutUri: '/file.cube', lutId: 'lut', fingerprint: 'abc', size: 2, strength: 1 };
    let accesses = 0;
    const Subject = load('services/render/CubeLutRenderService.ets', 'CubeLutRenderService', {
      fileIo: { accessSync() { accesses++; throw new Error('LUT storage unavailable'); } },
      CubeLutRepositoryService: { isValidLayerSettings: () => true },
      NativeAdjustmentRenderService: {
        applyCubeLut() { assert.fail('无法验证缓存文件时禁止改写像素'); }
      }
    });
    Subject.renderCache.set('/file.cube|lut|abc|2', {});
    const pixels = new Uint8Array([51, 100, 200, 255]);
    await assert.rejects(Subject.applyToPixels(pixels, 1, 1, settings), /LUT storage unavailable/);
    assert.deepEqual([...pixels], [51, 100, 200, 255]);
    await Subject.applyToPixels(pixels, 1, 1, { ...settings, strength: 0 });
    assert.equal(accesses, 1);
    assert.deepEqual([...pixels], [51, 100, 200, 255]);
  });

  test('直方图启动回收只触碰本服务生成的PNG，目录探测异常向启动捕获边界传播', () => {
    const removed = [];
    const io = {
      accessSync: () => true,
      listFileSync: () => ['lumen-shadow-warning-123-4.png', 'lumen-highlight-warning-123-4.png',
        'lumen-shadow-warning-notes.txt', 'lumen-highlight-warning-photo.png', '../keep.png'],
      unlinkSync: (path) => removed.push(path)
    };
    const Subject = load('services/render/EditorHistogramService.ets', 'EditorHistogramService', { fileIo: io });
    assert.equal(Subject.cleanupAbandonedWarningOverlays('/cache'), 2);
    assert.deepEqual(removed, ['/cache/lumen-shadow-warning-123-4.png', '/cache/lumen-highlight-warning-123-4.png']);
    for (const operation of ['accessSync', 'listFileSync']) {
      const actual = io[operation];
      io[operation] = () => { throw new Error(`injected ${operation}`); };
      assert.throws(() => Subject.cleanupAbandonedWarningOverlays('/cache'), new RegExp(`injected ${operation}`));
      assert.equal(removed.length, 2);
      io[operation] = actual;
    }
  });
});

function coordinatorFixture() {
  const calls = [], accepted = [], retained = [], discarded = [], timers = new Map();
  let id = 0;
  const Subject = load('services/render/EditorPreviewCoordinator.ets', 'EditorPreviewCoordinator', {
    hilog: { info() {}, warn() {}, error() {} },
    GROUP_LAYER_TYPE: 'group', ADJUSTMENT_LAYER_TYPE: 'adjustment',
    buildLayerHierarchy: () => ({}), collectEffectivelyVisibleLayerIndexes: () => [],
    EditorSessionService: { cloneSession: structuredClone },
    CanvasCompositePreviewService: {
      createToken: (version) => ({ version, cancelled: false }), cancel: (token) => { token.cancelled = true; },
      render: (_context, _session, _width, token) => new Promise((resolve, reject) => calls.push({ token, resolve, reject })),
      retainPublishedPreview: (_context, uri) => retained.push(uri),
      discardUnpublishedPreview: (result) => discarded.push(result.uri)
    },
    setTimeout: (callback) => { timers.set(++id, callback); return id; }, clearTimeout: (timer) => timers.delete(timer)
  });
  const subject = new Subject();
  const session = { document: { projectId: 'one', documentVersion: 1, layers: [{ type: 'group' }] } };
  const bridge = {
    getHostContext: () => ({}), getDeviceType: () => 'pc', getSession: () => session,
    onCanvasStale() {}, onCanvasStateChanged() {}, onStatusMessage() {},
    onCanvasPublished: (uri) => { assert.equal(retained.includes(uri), false); accepted.push(uri); }
  };
  const run = () => { const [key, callback] = timers.entries().next().value; timers.delete(key); callback(); };
  return { Subject, subject, session, bridge, calls, accepted, retained, discarded, timers, run };
}

describe('生产预览协调器的签名和过期结果', () => {
  test('风光效果的每个实际像素参数都参与精确帧签名', () => {
    const f = coordinatorFixture();
    const layer = { id: 'photo', assetUri: '/photo.png', glow: 0, highlightBloom: 0, gradientSmoothing: 0 };
    const initial = f.Subject.adjustmentSignature(layer, 1);
    for (const key of ['glow', 'highlightBloom', 'gradientSmoothing']) {
      assert.notEqual(f.Subject.adjustmentSignature({ ...layer, [key]: 20 }, 1), initial);
    }
    assert.equal(f.Subject.adjustmentSignature(layer, 2), initial, '保存版本不改变像素');
  });

  test('取消后相同文档可重试；旧完成清理自己的成品，不发布也不消费新请求', async () => {
    const f = coordinatorFixture();
    f.subject.requestCanvas(f.session, f.bridge, 0); f.run();
    f.subject.cancelCanvas(f.bridge, 'cancelled');
    f.subject.requestCanvas(f.session, f.bridge, 0); f.run();
    assert.equal(f.calls.length, 2);
    f.calls[0].resolve({ uri: '/old.png', version: 1 }); await flush();
    assert.deepEqual(f.discarded, ['/old.png']); assert.deepEqual(f.accepted, []);
    f.calls[1].resolve({ uri: '/current.png', version: 2 }); await flush();
    assert.deepEqual(f.accepted, ['/current.png']); assert.deepEqual(f.retained, ['/current.png']);
    f.subject.requestCanvas(f.session, f.bridge, 0);
    assert.equal(f.timers.size, 0, '已接受的同一版本仍可去重');
  });

  test('渲染失败不永久锁住文档签名，正常请求能够重试', async () => {
    const f = coordinatorFixture();
    f.subject.requestCanvas(f.session, f.bridge, 0); f.run();
    f.calls[0].reject(new Error('decode failed')); await flush();
    f.subject.requestCanvas(f.session, f.bridge, 0); f.run();
    assert.equal(f.calls.length, 2);
    f.calls[1].resolve({ uri: '/retry.png', version: 2 }); await flush();
    assert.deepEqual(f.accepted, ['/retry.png']);
  });

  test('自动保存只递增文档版本时不取消像素相同的在途合成，真实尺寸变化仍重算', async () => {
    const f = coordinatorFixture();
    f.subject.requestCanvas(f.session, f.bridge, 0); f.run();
    const saved = structuredClone(f.session);
    saved.document.documentVersion += 1;
    saved.document.projectName = '新名称';
    saved.document.selection = { kind: 'rectangle' };
    f.subject.requestCanvas(saved, f.bridge, 0);
    assert.equal(f.timers.size, 0); assert.equal(f.calls[0].token.cancelled, false);
    saved.document.width = 1500;
    f.subject.requestCanvas(saved, f.bridge, 0); f.run();
    assert.equal(f.calls.length, 2); assert.equal(f.calls[0].token.cancelled, true);
    f.calls[0].resolve({ uri: '/old.png', version: 1 }); await flush();
    f.calls[1].resolve({ uri: '/new.png', version: 2 }); await flush();
    assert.deepEqual(f.accepted, ['/new.png']);
  });
});

describe('风光光效代理与精确帧的接线契约', () => {
  const layerSource = readFileSync(new URL(
    '../entry/src/main/ets/components/LumenEditorCanvasLayer.ets', import.meta.url), 'utf8');
  const controllerSource = readFileSync(new URL(
    '../entry/src/main/ets/pages/EditorDocumentPageController.ets', import.meta.url), 'utf8');

  test('三个显示代理只读取活动交互值，不能回落到已经烘焙进精确帧的提交值', () => {
    for (const field of ['glow', 'highlightBloom', 'gradientSmoothing']) {
      const method = field === 'glow' ? 'glowProxyVisible'
        : field === 'highlightBloom' ? 'highlightBloomProxyVisible' : 'gradientSmoothingProxyVisible';
      assert.match(layerSource, new RegExp(
        `private ${method}\\(\\): boolean \\{[\\s\\S]{0,180}` +
        `this\\.interactiveApplies\\(\\)[\\s\\S]{0,100}this\\.interactiveState\\.${field}`
      ));
      assert.match(layerSource, new RegExp(`\\.visibility\\(this\\.${method}\\(\\)`));
    }
  });

  test('松手后的代理保持到新精确帧发布，发布后同一状态更新中撤下', () => {
    const settle = controllerSource.slice(
      controllerSource.indexOf('  settleInteractiveAdjustment('),
      controllerSource.indexOf('  private scheduleInteractiveHistogram(')
    );
    assert.match(settle, /interactiveAdjustmentSettling = true/);
    assert.doesNotMatch(settle, /live\.active = false/);

    const publish = controllerSource.slice(
      controllerSource.indexOf('  private publishAdjustmentPreview('),
      controllerSource.indexOf('  private publishAdjustmentPreviewRemoval(')
    );
    assert.ok(publish.indexOf('bridge.preview.adjustmentPreviews = retained') <
      publish.indexOf('this.clearInteractiveAdjustment(bridge)'),
    '必须先发布新精确帧，再撤下交互代理，避免松手闪回旧画面');
  });
});

describe('解码器构造失败的文件句柄所有权', () => {
  test('预览、直方图、导出三条实际打开路径均关闭失败描述符，成功句柄交给调用方', () => {
    const definitions = [
      ['AdjustmentPreviewService', 'openSource'], ['EditorHistogramService', 'open'], ['CanvasExportService', 'openSource']
    ];
    for (const [name, method] of definitions) for (const mode of ['throws', 'undefined', 'success']) {
      const closed = [];
      const source = { release() {} };
      const dependencies = {
        DEFAULT_OUTPUT_COLOR_PROFILE: 'sRGB',
        fileIo: { OpenMode: { READ_ONLY: 1 }, openSync: () => ({ fd: 7 }), closeSync: (file) => closed.push(file.fd) },
        image: { PropertyKey: {}, createImageSource: (input) => {
          if (typeof input === 'string' || mode === 'success') return source;
          if (mode === 'throws') throw new Error('decoder initialization failed');
          return undefined;
        } }
      };
      let body = readFileSync(new URL(`../entry/src/main/ets/services/render/${name}.ets`, import.meta.url), 'utf8')
        .replace(/^import[\s\S]*?;\n/gm, '').replace(/^export \{[\s\S]*?\} from .*;\n/gm, '')
        .replace(/export /g, '').replace(/@Concurrent\s*/g, '');
      const Subject = new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(body)};return ${name};`)
        (...Object.values(dependencies));
      const handle = Subject[method]('/photo.png');
      assert.equal(handle.source, source);
      assert.deepEqual(closed, mode === 'success' ? [] : [7], `${name}/${mode}`);
      assert.equal(handle.file?.fd, mode === 'success' ? 7 : undefined);
    }
  });
});

function histogramFixture() {
  const calls = [], removed = [], timers = new Map();
  let id = 0;
  class Coordinator {
    static selectedDisplayLayer(session) { return session.document.layers[0]; }
    static hasStructuredLayers(session) { return session.document.layers.some((layer) => layer.type === 'group'); }
    static requiresCompositeCanvas(session) { return Coordinator.hasStructuredLayers(session) ||
      session.document.colorPipeline?.mode === 'LINEAR_REC2020_F16'; }
    cancelAllAdjustments() {} cancelCanvas() {} requestCanvas() {}
  }
  const Subject = load('pages/EditorDocumentPageController.ets', 'EditorDocumentPageController', {
    EditorHistoryController: class { canUndo() { return false; } canRedo() { return false; } },
    MAX_EDITOR_HISTORY_STEPS: 50, EditorPreviewCoordinator: Coordinator,
    AdjustmentPipelineService: { isNeutral: () => true },
    EditorHistogramService: { create: () => new Promise((resolve) => calls.push({ resolve })) },
    ContinuationService: { publishActiveSession() {} },
    fileIo: { accessSync: () => true, unlinkSync: (path) => removed.push(path) },
    setTimeout: (callback) => { timers.set(++id, callback); return id; }, clearTimeout: (timer) => timers.delete(timer)
  });
  const session = (type, projectId = 'one') => ({ selectedLayerId: 'photo', dirty: false,
    document: { projectId, layers: type === 'empty' ? [] : [{ id: 'photo', type, assetUri: '/photo.png' }] } });
  let current = session('image');
  const bridge = { chrome: {}, preview: { histogramBins: [], histogramShadowWarningUri: '',
    histogramHighlightWarningUri: '', adjustmentPreviews: [], canvasInteractiveState: {} },
    getContext: () => ({}), getDeviceType: () => 'pc', getSession: () => current,
    setSession: (next) => { current = next; }, autoSaveSuppressed: () => true };
  const result = { bins: [100], redBins: [100], greenBins: [100], blueBins: [100],
    redMean: 0.5, greenMean: 0.5, blueMean: 0.5, shadowClippingRatio: 0.1, highlightClippingRatio: 0.2,
    shadowWarningUri: '/old-shadow.png', highlightWarningUri: '/old-highlight.png' };
  return { subject: new Subject(), bridge, calls, removed, session, result, timers };
}

describe('直方图异步结果与当前文档隔离', () => {
  test('切换 RAW 或空画布后旧结果不回填，并释放旧警告图', async () => {
    for (const type of ['RAW', 'empty']) {
      const f = histogramFixture();
      f.subject.requestHistogramForSession(f.bridge, f.session('image'));
      f.subject.requestHistogramForSession(f.bridge, f.session(type));
      f.calls[0].resolve(f.result); await flush();
      assert.deepEqual(f.bridge.preview.histogramBins, []);
      assert.equal(f.bridge.preview.histogramBusy, false);
      assert.deepEqual(f.removed.sort(), ['/old-highlight.png', '/old-shadow.png']);
      assert.equal(f.subject.neutralHistogramCache.size, 0);
    }
  });

  test('换项目时即使新项目等待整画布合成，也不会发布旧直方图或保留旧手势计时器', async () => {
    const f = histogramFixture();
    f.subject.requestHistogramForSession(f.bridge, f.session('image'));
    f.subject.scheduleHistogramForSession(f.bridge, f.session('image'), 100);
    f.subject.interactiveHistogramTimer = 200; f.timers.set(200, () => {});
    f.subject.interactiveSettleTimer = 201; f.timers.set(201, () => {});
    f.bridge.preview.interactiveAdjustmentActive = true;
    f.subject.update(f.bridge, f.session('group', 'two'), false);
    f.calls[0].resolve(f.result); await flush();
    assert.deepEqual(f.bridge.preview.histogramBins, []);
    assert.equal(f.bridge.preview.interactiveAdjustmentActive, false);
    assert.equal(f.timers.size, 0);
    assert.equal(f.subject.neutralHistogramCache.size, 0);
    assert.deepEqual(f.removed.sort(), ['/old-highlight.png', '/old-shadow.png']);
  });
});

describe('图库交付副本与系统服务异常', () => {
  test('图库服务构造抛错仍清理已准备的私有副本，不把失败报告成成功', async () => {
    const removed = [];
    const Subject = load('services/render/ExportDeliveryService.ets', 'ExportDeliveryService', {
      photoAccessHelper: { getPhotoAccessHelper: () => { throw new Error('service unavailable'); } },
      fileIo: { unlinkSync: (path) => removed.push(path) }
    });
    Subject.validateImage = async () => {};
    Subject.prepareGallerySource = async () => ({ uri: 'file://cache/a.png', cleanupPath: '/cache/a.png' });
    const result = await Subject.saveImageToGallery({}, '/source.png', 'PNG');
    assert.equal(result.status, '失败'); assert.deepEqual(removed, ['/cache/a.png']);
  });

  test('同毫秒并行副本互不覆盖，短复制会失败并只清理自己的半成品', async () => {
    const copies = [], removed = [], closed = [];
    let truncated = false;
    class DeliveryError extends Error { constructor(code, message) { super(message); this.code = code; } }
    const Subject = load('services/render/ExportDeliveryService.ets', 'ExportDeliveryService', {
      Date: { now: () => 12345 }, ExportDeliveryError: DeliveryError,
      fileUri: { getUriFromPath: (path) => `file://${path}` },
      fileIo: { OpenMode: { READ_ONLY: 1 }, accessSync: () => true, openSync: () => ({ fd: 5 }),
        statSync: () => ({ size: 100 }), copyFile: async (_fd, path) => copies.push(path),
        stat: async () => ({ size: truncated ? 99 : 100 }),
        closeSync: (file) => closed.push(file.fd), unlinkSync: (path) => removed.push(path) }
    });
    const context = { filesDir: '/files', cacheDir: '/cache' };
    const results = await Promise.all([
      Subject.prepareGallerySource(context, 'picker://source-a', 'PNG'),
      Subject.prepareGallerySource(context, 'picker://source-b', 'PNG')
    ]);
    assert.notEqual(results[0].cleanupPath, results[1].cleanupPath);
    assert.equal(new Set(copies).size, 2); assert.deepEqual(closed, [5, 5]);
    truncated = true;
    await assert.rejects(Subject.prepareGallerySource(context, 'picker://source-c', 'PNG'), /不完整/);
    assert.deepEqual(removed, [copies[2]]); assert.deepEqual(closed, [5, 5, 5]);
  });
});
