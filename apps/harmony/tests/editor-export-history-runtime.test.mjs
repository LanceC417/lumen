import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';

function load(path, name, dependencies = {}) {
  const source = readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
  const body = source.replace(/^import[\s\S]*?;\n/gm, '').replace(/export /g, '');
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(body)}; return ${name};`)(
    ...Object.values(dependencies));
}
function exportFixture(initialDestination = [91, 92, 93]) {
  const files = new Map([['source', [1, 2, 3, 4]], ['target', [...initialDestination]]]);
  const descriptors = new Map(), closed = [], truncated = [];
  let nextDescriptor = 1;
  let cancelled = false;
  let copyMode = 'success';
  const fileIo = {
    OpenMode: { READ_ONLY: 1, READ_WRITE: 2, CREATE: 4 },
    openSync(path) { const fd = nextDescriptor++; descriptors.set(fd, path); return { fd }; },
    statSync(fd) { return { size: files.get(descriptors.get(fd)).length }; },
    async copyFile(from, to) {
      files.set(descriptors.get(to), [...files.get(descriptors.get(from))]);
      if (copyMode === 'cancel') cancelled = true;
      if (copyMode === 'partial') { files.set(descriptors.get(to), [1]); throw new Error('disk write failed'); }
    },
    fsyncSync() {},
    truncateSync(fd, length) { truncated.push(descriptors.get(fd)); files.set(descriptors.get(fd), []); },
    closeSync(file) { closed.push(file.fd); }
  };
  const Controller = load('services/editor/EditorCanvasExportController.ets', 'EditorCanvasExportController', { fileIo });
  return { Controller, files, closed, truncated, setMode: mode => { copyMode = mode; },
    cancel: () => { cancelled = true; }, isCancelled: () => cancelled };
}

describe('编辑器导出目标所有权与历史恢复', () => {
  test('写入前发现既有目标必须完整保留，不能被 catch 清空', async () => {
    const fixture = exportFixture();
    await assert.rejects(fixture.Controller.copyVerifiedOutput('source', 'target', 4), /已存在内容/);
    assert.deepEqual(fixture.files.get('target'), [91, 92, 93]);
    assert.deepEqual(fixture.truncated, []);
    assert.equal(fixture.closed.length, 2);
  });
  test('本次新写入失败或复制期间取消会清空不完整目标，成功则验证长度并关闭句柄', async () => {
    for (const mode of ['success', 'partial', 'cancel']) {
      const fixture = exportFixture([]); fixture.setMode(mode);
      const copy = fixture.Controller.copyVerifiedOutput('source', 'target', 4, fixture.isCancelled);
      if (mode === 'success') { await copy; assert.deepEqual(fixture.files.get('target'), [1, 2, 3, 4]); }
      else { await assert.rejects(copy, /disk write failed|已取消/); assert.deepEqual(fixture.files.get('target'), []); }
      assert.equal(fixture.closed.length, 2);
    }
    const alreadyCancelled = exportFixture(); alreadyCancelled.cancel();
    await assert.rejects(alreadyCancelled.Controller.copyVerifiedOutput('source', 'target', 4,
      alreadyCancelled.isCancelled), /已取消/);
    assert.deepEqual(alreadyCancelled.files.get('target'), [91, 92, 93]);
    assert.deepEqual(alreadyCancelled.truncated, []);
  });

  test('裁去超限历史的头部时游标同步平移，当前快照不能替换错误节点', () => {
    const History = load('services/editor/EditorHistoryController.ets', 'EditorHistoryController', {
      EditorSessionService: { cloneSession: structuredClone }
    });
    const snapshots = Array.from({ length: 60 }, (_, index) => ({ document: { projectId: 'photo', index } }));
    const history = new History(50);
    history.replaceAll(snapshots, 25, { document: { projectId: 'photo', index: 25, current: true } });
    assert.equal(history.cursor(), 15);
    assert.equal(history.undo().session.document.index, 24);
    assert.equal(history.redo().session.document.current, true);
    assert.equal(history.redo().session.document.index, 26);
    assert.equal(snapshots[25].document.current, undefined);
    for (const index of [NaN, Infinity, -1, 0.5, 50]) assert.equal(history.restoreAt(index), undefined);
    const restored = history.restoreAt(0); restored.session.document.index = -123;
    assert.equal(history.restoreAt(0).session.document.index, 10, '恢复结果不应反向污染历史节点');
  });

  test('损坏的非整数历史游标不能落盘/恢复为稀疏数组属性', () => {
    const Repository = load('services/project/ProjectHistoryRepositoryService.ets', 'ProjectHistoryRepositoryService', {
      LUMEN_HISTORY_FILE_KIND: 'history', LUMEN_HISTORY_SCHEMA_VERSION: 1,
      fileIo: { accessSync: () => true }, EditorSessionService: { cloneSession: structuredClone }
    });
    const snapshots = [{ document: { projectId: 'photo', layers: [] } }];
    for (const cursor of [NaN, Infinity, 0.5, -1]) {
      assert.throws(() => Repository.save({ filesDir: '/app' }, 'photo', snapshots, cursor), /游标无效/);
      assert.equal(Repository.isValid({ kind: 'history', schemaVersion: 1, projectId: 'photo', cursor, snapshots }, 'photo'), false);
    }
    assert.equal(Repository.isValid({ kind: 'history', schemaVersion: 1, projectId: 'photo', cursor: 0, snapshots }, 'photo'), true);
  });
});
