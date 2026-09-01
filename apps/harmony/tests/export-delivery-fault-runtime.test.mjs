import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { deferred, flush, production } from './helpers/data-safety-production.mjs';

const PNG = Uint8Array.from([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4]);
const ExportDeliveryError = production('models/ExportDeliveryContracts.ets', 'ExportDeliveryError');

function fixture() {
  const files = new Map([['picker://source.png', PNG.slice()], ['/app/files/owned.png', PNG.slice()]]);
  const handles = new Map(), removed = [], shares = [], galleryCalls = [], views = [];
  const options = { gallery: 'success', share: 'pending', failOperation: '', shortCopy: false };
  const context = { filesDir: '/app/files', cacheDir: '/app/cache', async startAbility(want) { views.push(want); } };
  let nextFd = 0, helperReleases = 0, helperCreates = 0;
  const check = operation => { if (options.failOperation === operation) throw new Error(`injected ${operation}`); };
  const fileIo = {
    OpenMode: { READ_ONLY: 1 },
    async stat(path) { check('stat'); if (!files.has(path)) throw new Error('missing'); return { size: files.get(path).length }; },
    statSync(fd) { check('statSync'); return { size: files.get(handles.get(fd)).length }; },
    openSync(path) { check('open'); if (!files.has(path)) throw new Error('missing'); const fd = ++nextFd; handles.set(fd, path); return { fd }; },
    readSync(fd, buffer) {
      check('read'); const data = files.get(handles.get(fd));
      const count = Math.min(buffer.byteLength, data.length); new Uint8Array(buffer).set(data.subarray(0, count)); return count;
    },
    closeSync(file) { handles.delete(file.fd); check('close'); },
    accessSync(path) { return path.endsWith('/lumen-delivery') || files.has(path); },
    mkdirSync() { check('mkdir'); },
    async copyFile(fd, target) {
      files.set(target, files.get(handles.get(fd)).slice(0, options.shortCopy ? 3 : undefined)); check('copy');
    },
    unlinkSync(path) { removed.push(path); files.delete(path); check('unlink'); }
  };
  class ShareController {
    constructor(data) { this.data = data; this.listeners = new Map(); this.saved = new Map(); this.completion = deferred(); shares.push(this); }
    on(event, callback) {
      if (options.share === 'registration-throws' && event === 'dismiss') throw new Error('listener registration failed');
      this.listeners.set(event, callback); this.saved.set(event, callback);
    }
    off(event) { this.listeners.delete(event); }
    show() {
      if (options.share === 'show-throws') throw new Error('show failed synchronously');
      if (options.share === 'reject') return Promise.reject(Object.assign(new Error('denied'), { code: 201 }));
      return this.completion.promise;
    }
    emit(event, value) { this.saved.get(event)?.(value); }
  }
  const photoAccessHelper = {
    PhotoType: { IMAGE: 1 },
    getPhotoAccessHelper() {
      helperCreates++; check('helper');
      return {
        async showAssetsCreationDialog(uris, configs) {
          galleryCalls.push({ uris, configs });
          if (options.gallery === 'cancel') return [];
          if (options.gallery === 'denied') throw Object.assign(new Error('denied'), { code: 201 });
          if (options.gallery === 'error') throw new Error('gallery unavailable');
          if (options.gallery === 'deferred') { const pending = deferred(); galleryCalls.at(-1).pending = pending; return pending.promise; }
          return ['photo://created-copy'];
        },
        async release() { helperReleases++; check('helper-release'); }
      };
    }
  };
  const Service = production('services/render/ExportDeliveryService.ets', 'ExportDeliveryService', {
    fileIo, photoAccessHelper, ExportDeliveryError,
    fileUri: { getUriFromPath: path => `file://${path}` },
    wantConstant: { Flags: { FLAG_AUTH_READ_URI_PERMISSION: 1 } },
    uniformTypeDescriptor: { UniformDataType: { PNG: 'general.png', JPEG: 'general.jpeg', TIFF: 'general.tiff' } },
    systemShare: { ShareController, SharedData: class { constructor(record) { this.record = record; } },
      SelectionMode: { SINGLE: 1 }, SharePreviewMode: { DETAIL: 1 } }
  });
  return { Service, context, files, handles, removed, shares, galleryCalls, views, options,
    get helperReleases() { return helperReleases; }, get helperCreates() { return helperCreates; } };
}

describe('系统导出交付：真实格式校验、临时副本与平台故障', () => {
  test('格式错误/空文件/失去读取权限不得调用图库或分享，也不能修改原导出文件', async () => {
    for (const fault of ['wrong-format', 'empty', 'stat', 'open', 'read']) {
      const h = fixture();
      if (fault === 'wrong-format') h.files.set('picker://source.png', Uint8Array.of(1, 2, 3, 4));
      else if (fault === 'empty') h.files.set('picker://source.png', new Uint8Array());
      else h.options.failOperation = fault;
      const before = h.files.get('picker://source.png').slice();
      await assert.rejects(h.Service.saveImageToGallery(h.context, 'picker://source.png', 'PNG'));
      await assert.rejects(h.Service.shareImage(h.context, 'picker://source.png', 'PNG'));
      assert.equal(h.helperCreates, 0); assert.equal(h.shares.length, 0);
      assert.equal(h.handles.size, 0); assert.deepEqual(h.removed, []);
      assert.deepEqual(h.files.get('picker://source.png'), before);
    }
  });

  for (const state of ['success', 'cancel', 'denied', 'error', 'helper', 'helper-release']) {
    test(`图库${state}：仅清理本次临时副本，原片和完整导出始终保留`, async () => {
      const h = fixture();
      if (state.startsWith('helper')) h.options.failOperation = state;
      else h.options.gallery = state;
      const result = await h.Service.saveImageToGallery(h.context, 'picker://source.png', 'PNG', '用户照片');
      const expected = state === 'success' || state === 'helper-release' ? '完成' :
        state === 'cancel' ? '已取消' : state === 'denied' ? '权限被拒绝' : '失败';
      assert.equal(result.status, expected);
      assert.deepEqual(h.files.get('picker://source.png'), PNG);
      assert.deepEqual(h.files.get('/app/files/owned.png'), PNG);
      assert.equal(h.removed.length, 1);
      assert.match(h.removed[0], /^\/app\/cache\/lumen-delivery\/delivery-.*\.png$/);
      assert.equal(h.handles.size, 0);
      assert.equal(h.helperReleases, state === 'helper' ? 0 : 1);
      if (expected === '完成') assert.equal(result.destinationUri, 'photo://created-copy');
      else assert.equal(result.destinationUri, undefined);
    });
  }

  test('复制失败或短复制不会进入图库，清理半成品且关闭源句柄', async () => {
    for (const fault of ['copy', 'short-copy']) {
      const h = fixture();
      h.options.failOperation = fault; h.options.shortCopy = fault === 'short-copy';
      await assert.rejects(h.Service.saveImageToGallery(h.context, 'picker://source.png', 'PNG'), /无法准备|副本不完整/);
      assert.equal(h.helperCreates, 0); assert.equal(h.handles.size, 0);
      assert.equal(h.removed.length, 1);
      assert.deepEqual([...h.files.keys()], ['picker://source.png', '/app/files/owned.png']);
      assert.deepEqual(h.files.get('picker://source.png'), PNG);
    }
  });

  test('两个并行图库确认各自占有副本，先取消一项不能删掉另一项仍使用的文件', async () => {
    const h = fixture(); h.options.gallery = 'deferred';
    const a = h.Service.saveImageToGallery(h.context, 'picker://source.png', 'PNG');
    const b = h.Service.saveImageToGallery(h.context, 'picker://source.png', 'PNG');
    await flush();
    assert.equal(h.galleryCalls.length, 2);
    const [first, second] = h.galleryCalls.map(call => call.uris[0].replace('file://', ''));
    assert.notEqual(first, second); assert.ok(h.files.has(first)); assert.ok(h.files.has(second));
    h.galleryCalls[0].pending.resolve([]);
    assert.equal((await a).status, '已取消');
    assert.equal(h.files.has(first), false); assert.equal(h.files.has(second), true);
    h.galleryCalls[1].pending.resolve(['photo://second']);
    assert.equal((await b).destinationUri, 'photo://second');
    assert.equal(h.files.has(second), false); assert.equal(h.helperReleases, 2);
  });

  test('已有本地完整导出直接交付时不删除源文件，查看器只得到读权限', async () => {
    const h = fixture();
    assert.equal((await h.Service.saveImageToGallery(h.context, '/app/files/owned.png', 'PNG')).status, '完成');
    assert.deepEqual(h.removed, []);
    await h.Service.viewImage(h.context, '/app/files/owned.png', 'PNG');
    assert.deepEqual(h.views, [{ action: 'ohos.want.action.viewData', uri: 'file:///app/files/owned.png',
      type: 'image/png', flags: 1 }]);
    assert.deepEqual(h.files.get('/app/files/owned.png'), PNG);
  });
});

describe('系统分享：真实监听注册、确认回调与失败清理', () => {
  test('仅显示面板不等于分享成功，完成/关闭/迟到错误竞争只结算一次并解除监听', async () => {
    for (const first of ['shareCompleted', 'dismiss']) {
      const h = fixture(); let settled = false;
      const pending = h.Service.shareImage(h.context, 'picker://source.png', 'PNG').then(value => { settled = true; return value; });
      await flush(); const controller = h.shares[0];
      controller.completion.resolve(); await flush();
      assert.equal(settled, false, 'show() 返回成功仅表示面板已经打开');
      controller.emit(first, { targetAbilityInfo: { name: '用户选择的目标' } });
      const result = await pending;
      controller.emit(first === 'dismiss' ? 'shareCompleted' : 'dismiss', { targetAbilityInfo: { name: '迟到目标' } });
      assert.equal(result.status, first === 'dismiss' ? '已取消' : '完成');
      assert.equal(controller.listeners.size, 0);
      assert.deepEqual(h.removed, []); assert.deepEqual(h.files.get('picker://source.png'), PNG);
    }
  });

  test('平台异步拒绝显示面板返回失败状态并解除全部监听', async () => {
    const h = fixture(); h.options.share = 'reject';
    const result = await h.Service.shareImage(h.context, 'picker://source.png', 'PNG');
    assert.equal(result.status, '权限被拒绝');
    assert.equal(h.shares[0].listeners.size, 0); assert.equal(h.handles.size, 0);
  });

  for (const fault of ['registration-throws', 'show-throws']) {
    test(`${fault}同步异常也必须解除已注册监听，不能泄露当前分享会话`, async () => {
      const h = fixture(); h.options.share = fault;
      const outcome = await h.Service.shareImage(h.context, 'picker://source.png', 'PNG')
        .then(value => ({ value }), error => ({ error }));
      assert.ok(outcome.error !== undefined || outcome.value.status === '失败');
      assert.equal(h.shares[0].listeners.size, 0, '同步平台异常必须走同一个清理出口');
      assert.deepEqual(h.removed, []); assert.equal(h.handles.size, 0);
    });
  }
});
