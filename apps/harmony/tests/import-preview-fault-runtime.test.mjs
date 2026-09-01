import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import * as photoPolicy from '../entry/src/main/ets/services/import/PhotoImportPolicy.ts';
import * as rawPolicy from '../entry/src/main/ets/services/raw/RawFormatPolicy.ts';
import { resolveAnalyticsMediaFormat } from '../entry/src/main/ets/services/backend/AnalyticsEventMath.ts';
import { deferred, flush, production } from './helpers/data-safety-production.mjs';

const PNG = Uint8Array.from([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4, 5, 6]);
const ORIGINAL = '/outside/user-photo.png';
const UNRELATED = '/app/files/lumen-assets/unrelated.png';

// 完整运行 ImportPage.file → ImportService.createAsset → 有界复制/方向预览。
// 图片解码器是可注入故障的系统替身，不用于证明 PNG 解码质量或色彩准确性。
function fixture() {
  const files = new Map([[ORIGINAL, PNG.slice()], [UNRELATED, PNG.slice()]]), handles = new Map();
  const removed = [], resources = [], calls = [], timers = new Map(), published = [];
  const options = { fault: '', holdPacking: false, holdTransparency: false };
  let nextFd = 0, sequence = 0, currentView = 'projects';
  const packing = deferred(), transparency = deferred();
  const context = { filesDir: '/app/files' };
  const check = operation => { calls.push(operation); if (options.fault === operation) throw new Error(`injected ${operation}`); };
  const pathFor = value => typeof value === 'number' ? handles.get(value).path : value;
  const fileIo = {
    OpenMode: { READ_ONLY: 1, READ_WRITE: 2, CREATE: 4, TRUNC: 8 },
    accessSync(path) { return path === '/app/files/lumen-assets' || files.has(path); },
    mkdirSync() {},
    async stat(value) { return this.statSync(value); },
    statSync(value) { const bytes = files.get(pathFor(value)); if (!bytes) throw new Error('missing'); return { size: bytes.length, mtime: 1 }; },
    openSync(path, mode) {
      if (mode & 4) { check(path.includes('display-') ? 'preview-open' : 'copy-open'); files.set(path, new Uint8Array()); }
      if (!files.has(path)) throw new Error('missing');
      const fd = ++nextFd; handles.set(fd, { path, offset: 0 }); return { fd };
    },
    readSync(fd, buffer) {
      const handle = handles.get(fd), data = files.get(handle.path);
      const count = Math.min(buffer.byteLength, data.length - handle.offset);
      new Uint8Array(buffer).set(data.subarray(handle.offset, handle.offset + count)); handle.offset += count; return count;
    },
    async read(fd, buffer, { length }) {
      const handle = handles.get(fd), data = files.get(handle.path);
      const count = Math.min(length, data.length - handle.offset);
      new Uint8Array(buffer).set(data.subarray(handle.offset, handle.offset + count)); handle.offset += count; return count;
    },
    async write(fd, buffer) {
      check('copy-write'); const handle = handles.get(fd), before = files.get(handle.path);
      assert.notEqual(handle.path, ORIGINAL);
      const next = new Uint8Array(before.length + buffer.byteLength); next.set(before); next.set(new Uint8Array(buffer), before.length);
      files.set(handle.path, next); return buffer.byteLength;
    },
    fsyncSync(fd) { if (pathFor(fd).includes('display-')) check('preview-fsync'); },
    closeSync(file) { handles.delete(file.fd); },
    unlinkSync(path) { assert.notEqual(path, ORIGINAL); removed.push(path); files.delete(path); }
  };
  function resource(kind, methods) {
    const item = { kind, releases: 0 }; resources.push(item);
    return { ...methods, async release() { item.releases++; check(`${kind}-release`); } };
  }
  const image = {
    PixelMapFormat: { RGBA_8888: 1 }, PropertyKey: { ORIENTATION: 'orientation' },
    createImageSource(input) {
      const path = pathFor(input);
      if (path.includes('asset-')) check('preview-source');
      return resource('source', {
        async getImageInfo() { return { size: { width: 320, height: 240 } }; },
        async getImageProperty() { return '1'; },
        async createPixelMap({ desiredSize }) {
          if (path.includes('asset-')) check('preview-decode');
          return resource('pixel', {
            async getImageInfo() { return { size: desiredSize }; },
            async flip() {}, async rotate() {},
            async readPixelsToBuffer(buffer) {
              check('transparency-read');
              if (options.holdTransparency) await transparency.promise;
              new Uint8Array(buffer).fill(255);
            }
          });
        }
      });
    },
    createImagePacker() {
      check('packer-create');
      return resource('packer', {
        async packToFile(_map, fd) {
          files.set(pathFor(fd), PNG.slice()); check('preview-pack');
          if (options.holdPacking) await packing.promise;
        }
      });
    }
  };
  const Bounded = production('services/import/BoundedFileCopyService.ets', 'BoundedFileCopyService', { fileIo });
  const Import = production('services/import/ImportService.ets', 'ImportService', {
    ...photoPolicy, ...rawPolicy, fileIo, image, BoundedFileCopyService: Bounded,
    util: { generateRandomUUID: () => `copy-${++sequence}` }, statfs: { getFreeSize: async () => 100 * 1024 * 1024 },
    picker: { DocumentSelectOptions: class {}, DocumentViewPicker: class { async select() { return [ORIGINAL]; } } },
    toUserFacingErrorMessage: (message, fallback) => message || fallback
  });
  const Page = production('pages/ImportPageController.ets', 'ImportPageController', {
    ImportService: Import, resolveAnalyticsMediaFormat, EMPTY_RAW_RESULT: {},
    setTimeout(callback, delay) { const id = ++sequence; timers.set(id, { callback, delay }); return id; },
    clearTimeout(id) { timers.delete(id); }
  });
  const oldSession = { document: { projectId: 'previous', width: 600, height: 400 } };
  const bridge = { state: { activeImportAction: '', importStage: '', rawProbeRevision: 0 }, chrome: {},
    getContext: () => context, getSession: () => oldSession, canImport: () => true,
    getCurrentView: () => currentView, setCurrentView: value => { currentView = value; },
    createProjectFromAsset: asset => published.push(asset), appendAsset: asset => published.push(asset),
    applyPendingExternalImport() {}, track() {}, saveProject: async () => { throw new Error('unexpected save'); } };
  return { files, handles, resources, removed, calls, options, packing, transparency, timers, published,
    context, Import, page: new Page(), bridge, get view() { return currentView; } };
}

function assertProtected(h) {
  assert.deepEqual(h.files.get(ORIGINAL), PNG);
  assert.deepEqual(h.files.get(UNRELATED), PNG);
  assert.equal(h.handles.size, 0);
  assert.ok(h.resources.every(item => item.releases === 1), '每个已创建的解码器、像素图和编码器均释放一次');
  assert.equal(h.timers.size, 0);
  assert.equal(h.bridge.state.activeImportAction, '');
}

describe('导入失败与取消：真实页面、复制和方向预览事务', () => {
  test('正常 PNG 导入仅发布已复制且完整预览的素材，保留原片和旁路项目文件', async () => {
    const h = fixture(); await h.page.file(h.bridge);
    assert.equal(h.published.length, 1);
    const asset = h.published[0];
    assert.notEqual(asset.uri, ORIGINAL); assert.notEqual(asset.displayUri, asset.uri);
    assert.deepEqual(h.files.get(asset.uri), PNG); assert.deepEqual(h.files.get(asset.displayUri), PNG);
    assert.equal(asset.originalUri, ORIGINAL); assert.equal(asset.hasTransparency, false);
    assertProtected(h);
  });

  for (const fault of ['copy-open', 'copy-write', 'preview-source', 'preview-decode', 'preview-open',
    'packer-create', 'preview-pack', 'preview-fsync']) {
    test(`${fault}故障不创建项目，清理本次素材/预览并释放所有已持有资源`, async () => {
      const h = fixture(); h.options.fault = fault; await h.page.file(h.bridge);
      assert.equal(h.published.length, 0); assert.equal(h.view, 'projects');
      assert.match(h.bridge.state.importMessage, new RegExp(`injected ${fault}`));
      assert.deepEqual([...h.files.keys()].sort(), [ORIGINAL, UNRELATED].sort());
      assertProtected(h);
    });
  }

  for (const phase of ['packing', 'transparency']) {
    test(`${phase}异步完成前用户取消，迟到成功结果不得发布且两份临时资源均回收`, async () => {
      const h = fixture();
      h.options.holdPacking = phase === 'packing'; h.options.holdTransparency = phase === 'transparency';
      const run = h.page.file(h.bridge);
      // 让真实 await 链到达指定平台边界；没有真实等待、超时放宽或跳过断言。
      for (let index = 0; index < 10; index++) await flush();
      assert.ok(h.calls.includes(phase === 'packing' ? 'preview-pack' : 'transparency-read'));
      assert.equal(h.published.length, 0);
      h.page.cancelFile(h.bridge);
      h.packing.resolve(); h.transparency.resolve(); await run;
      assert.equal(h.published.length, 0); assert.equal(h.view, 'projects');
      assert.match(h.bridge.state.importMessage, /已取消/);
      assert.deepEqual([...h.files.keys()].sort(), [ORIGINAL, UNRELATED].sort());
      assertProtected(h);
    });
  }

  test('解码资源释放抛错仍尝试其余释放，不丢弃已经完整生成的导入结果', async () => {
    for (const fault of ['source-release', 'pixel-release', 'packer-release']) {
      const h = fixture(); h.options.fault = fault; await h.page.file(h.bridge);
      assert.equal(h.published.length, 1); assertProtected(h);
    }
  });
});
