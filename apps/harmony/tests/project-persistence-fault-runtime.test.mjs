import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { Editor, History, projectStorage, session } from './helpers/data-safety-production.mjs';

// 连续执行生产 Library → ProjectRepository/HistoryRepository/RecencyRepository，
// 不替换 readAndValidate、引用扫描或原子提交，故障只来自 FileIO 边界。
describe('项目与撤销历史持久化：真实仓储故障注入', () => {
  for (const failure of ['open', 'short-write', 'fsync', 'move']) {
    test(`${failure}发生在项目原子替换前：旧正文/历史完整，内存仍脏，可重试`, () => {
      const h = projectStorage(), original = session();
      h.Library.save(h.context, { session: original, historySnapshots: [original], historyCursor: 0 });
      const body = h.files.get(h.path('A')), history = h.files.get(h.historyPath('A'));
      const next = Editor.cloneSession(original);
      next.document.projectName = '修改后'; next.dirty = true;
      const before = JSON.stringify(next);
      h.setFault((operation, path, bytes) => {
        if (!path?.includes('A.lumen.json.tmp-')) return;
        if (failure === 'short-write' && operation === 'write') return bytes - 1;
        if (operation === failure) throw new Error(`injected ${failure}`);
      });
      assert.throws(() => h.Library.save(h.context,
        { session: next, historySnapshots: [original, next], historyCursor: 1 }), /injected|未完整写入/);
      assert.equal(h.files.get(h.path('A')), body);
      assert.equal(h.files.get(h.historyPath('A')), history);
      assert.equal(JSON.stringify(next), before);
      assert.equal(h.handles.size, 0);
      assert.equal([...h.files.keys()].some(path => path.includes('.tmp-')), false);
      h.setFault(() => undefined);
      const result = h.Library.save(h.context,
        { session: next, historySnapshots: [original, next], historyCursor: 1 });
      assert.equal(result.session.dirty, false);
      assert.equal(result.historySaved, true);
      assert.equal(h.Repository.loadProject(h.context, 'A').document.projectName, '修改后');
      const restored = h.HistoryRepository.load(h.context, 'A');
      assert.equal(restored.cursor, 1);
      assert.equal(restored.snapshots[1].dirty, false);
      assert.equal(restored.snapshots[0].document.projectName, '项目 A');
      assert.equal(h.handles.size, 0);
    });
  }

  test('历史写入失败不回滚已经安全提交的正文，也不覆盖上次可恢复历史', () => {
    const h = projectStorage(), first = session(), history = new History(50);
    history.reset(first);
    h.Library.save(h.context, { session: first, historySnapshots: history.snapshotsForPersistence(), historyCursor: 0 });
    const priorHistory = h.files.get(h.historyPath('A'));
    const next = Editor.cloneSession(first); next.document.projectName = '已经提交'; next.dirty = true;
    history.push(next);
    const originalNodes = JSON.stringify(history.snapshotsForPersistence());
    h.setFault((operation, path) => {
      if (operation === 'fsync' && path?.includes('A.history.json.tmp-')) throw new Error('history volume unavailable');
    });
    const result = h.Library.save(h.context,
      { session: next, historySnapshots: history.snapshotsForPersistence(), historyCursor: history.cursor() });
    assert.equal(result.historySaved, false);
    assert.equal(result.session.dirty, false);
    assert.equal(h.files.get(h.historyPath('A')), priorHistory);
    assert.equal(JSON.parse(h.files.get(h.path('A'))).session.document.projectName, '已经提交');
    assert.equal(JSON.stringify(history.snapshotsForPersistence()), originalNodes);
    assert.equal(next.dirty, true);
    assert.equal(h.handles.size, 0);
  });

  test('正式文件写后不可读时不报告保存成功，不提交新历史，原内存仍可恢复', () => {
    const h = projectStorage(), first = session();
    h.Library.save(h.context, { session: first, historySnapshots: [first], historyCursor: 0 });
    const oldHistory = h.files.get(h.historyPath('A'));
    let committed = false;
    h.setFault((operation, path, to) => {
      if (operation === 'move' && to === h.path('A')) committed = true;
      if (operation === 'read' && path === h.path('A') && committed) throw new Error('temporary read failure');
    });
    const next = Editor.cloneSession(first); next.dirty = true; next.document.projectName = '尚待确认';
    assert.throws(() => h.Library.save(h.context,
      { session: next, historySnapshots: [first, next], historyCursor: 1 }), /校验失败|temporary read failure/);
    assert.equal(next.dirty, true);
    assert.equal(h.files.get(h.historyPath('A')), oldHistory);
    assert.equal(h.handles.size, 0);
    h.setFault(() => undefined);
    assert.equal(h.Repository.loadProject(h.context, 'A').document.projectName, '尚待确认');
  });

  test('跨项目历史、非法项目路径在打开写句柄前拒绝，不污染任何已有文件', () => {
    const h = projectStorage(), a = session('A'), b = session('B');
    h.HistoryRepository.save(h.context, 'A', [a], 0);
    const before = new Map(h.files);
    h.calls.length = 0;
    assert.throws(() => h.HistoryRepository.save(h.context, 'A', [a, b], 1), /其他项目/);
    for (const id of ['../A', '/outside', 'A/B', '.', '..']) {
      assert.throws(() => h.HistoryRepository.save(h.context, id, [a], 0), /ID 无效/);
      assert.throws(() => h.Repository.deleteProject(h.context, id), /ID 无效/);
    }
    assert.deepEqual(h.files, before);
    assert.equal(h.calls.some(call => call.operation === 'open' || call.operation === 'unlink'), false);
  });
});

function sharedAssetsFixture() {
  const h = projectStorage(), shared = '/app/files/lumen-assets/shared.jpg';
  const currentOnly = '/app/files/lumen-assets/current-B.jpg';
  h.files.set(shared, '原始共享像素'); h.files.set(currentOnly, 'B 当前像素');
  h.files.set('/outside/original.jpg', '外部原片');
  const a = session('A', shared), previousB = session('B', shared), currentB = session('B', currentOnly);
  h.Library.save(h.context, { session: a, historySnapshots: [a], historyCursor: 0 });
  h.Library.save(h.context, { session: currentB, historySnapshots: [previousB, currentB], historyCursor: 1 });
  // 级联删除会先删除 A 自身历史；本用例模拟该前置步骤，随后调用真实项目删除与引用回收。
  h.HistoryRepository.delete(h.context, 'A');
  return { ...h, shared, currentOnly };
}

describe('项目删除后的共享素材回收：真实正文与历史引用扫描', () => {
  for (const kind of ['project', 'history']) {
    test(`${kind}损坏文件已被实际加载入口隔离后，仍保留其可能恢复的共享素材`, () => {
      const h = sharedAssetsFixture();
      if (kind === 'project') {
        h.files.set(h.path('B'), '{损坏项目');
        h.HistoryRepository.delete(h.context, 'B');
        assert.equal(h.Repository.loadProject(h.context, 'B'), undefined);
      } else {
        h.files.set(h.historyPath('B'), '{损坏历史');
        assert.equal(h.HistoryRepository.load(h.context, 'B'), undefined);
      }
      assert.ok([...h.files.keys()].some(path => path.endsWith('.corrupt')));
      assert.equal(h.Repository.deleteProject(h.context, 'A'), true);
      assert.equal(h.files.get(h.shared), '原始共享像素');
    });
  }

  test('完整引用图明确无主时仍正常回收，而不是永久禁用所有清理', () => {
    const h = sharedAssetsFixture();
    const b = session('B', h.currentOnly);
    h.HistoryRepository.save(h.context, 'B', [b], 0);
    assert.equal(h.Repository.deleteProject(h.context, 'A'), true);
    assert.equal(h.files.has(h.shared), false);
    assert.equal(h.files.get(h.currentOnly), 'B 当前像素');
    assert.equal(h.files.get('/outside/original.jpg'), '外部原片');
  });

  test('另一项目只在撤销节点引用的素材不能回收，历史仍能恢复', () => {
    const h = sharedAssetsFixture();
    assert.equal(h.Repository.deleteProject(h.context, 'A'), true);
    assert.equal(h.files.get(h.shared), '原始共享像素');
    const recovered = h.HistoryRepository.load(h.context, 'B');
    assert.equal(recovered.snapshots[0].document.importedAsset.uri, h.shared);
    assert.equal(h.files.get(h.currentOnly), 'B 当前像素');
    assert.equal(h.files.get('/outside/original.jpg'), '外部原片');
  });

  for (const failure of ['history-read', 'history-corrupt', 'project-read']) {
    test(`${failure}导致引用全集不确定时延迟回收，不误删可能仍被恢复的素材`, () => {
      const h = sharedAssetsFixture();
      if (failure === 'history-corrupt') h.files.set(h.historyPath('B'), '{截断的历史');
      h.setFault((operation, path) => {
        if (operation === 'read' && path ===
          (failure === 'project-read' ? h.path('B') : h.historyPath('B')) && failure !== 'history-corrupt') {
          throw new Error('temporary read denied');
        }
      });
      assert.equal(h.Repository.deleteProject(h.context, 'A'), true);
      assert.equal(h.files.get(h.shared), '原始共享像素', '不完整引用扫描绝不能证明素材无主');
      assert.equal(h.files.get(h.currentOnly), 'B 当前像素');
      assert.equal(h.files.get('/outside/original.jpg'), '外部原片');
    });
  }

  test('正文可读性预检通过后，第二次读取失败仍不能把该项目当作无引用', () => {
    const h = sharedAssetsFixture();
    const b = session('B', h.shared);
    h.Repository.saveProject(h.context, b);
    h.HistoryRepository.delete(h.context, 'B');
    let reads = 0;
    h.setFault((operation, path) => {
      if (operation === 'read' && path === h.path('B') && ++reads === 2) throw new Error('second read failed');
    });
    assert.equal(h.Repository.deleteProject(h.context, 'A'), true);
    assert.equal(reads, 2);
    assert.equal(h.files.get(h.shared), '原始共享像素');
  });
});
