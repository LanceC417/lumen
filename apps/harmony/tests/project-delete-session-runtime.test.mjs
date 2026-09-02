import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import { normalizeLayerSelection } from '../entry/src/main/ets/services/editor/LayerLayoutMath.ts';
import { copyDocumentColorPipeline } from '../entry/src/main/ets/models/DocumentColorPipeline.ts';
import { copyLayerMaskGradientEdit } from '../entry/src/main/ets/models/LayerMaskGradientEditMath.ts';

function production(path, name, dependencies = {}) {
  const body = readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8')
    .replace(/^import[\s\S]*?;\n/gm, '').replace(/export /g, '');
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(body)}\nreturn ${name};`)
    (...Object.values(dependencies));
}
const Pipeline = production('services/render/AdjustmentPipelineService.ets', 'AdjustmentPipelineService');
const Editor = production('services/editor/EditorSessionService.ets', 'EditorSessionService', {
  AdjustmentPipelineService: Pipeline, normalizeLayerSelection, copyDocumentColorPipeline, copyLayerMaskGradientEdit
});
const ProjectWorkflowDeletionError = production('services/project/ProjectWorkflowLifecycleService.ets',
  'ProjectWorkflowDeletionError');
const flush = async () => { for (let index = 0; index < 12; index++) await Promise.resolve(); };

// 真实8秒撤销→级联删除→刷新/会话发布；只用手动时钟和延迟仓储替换平台边界。
function fixture(storedIds = ['A', 'B']) {
  let session = { document: { projectId: 'A', projectName: '项目 A', hasImportedAsset: true,
    importedAsset: { fileName: 'A.raw' } }, dirty: false };
  const stored = new Map(storedIds.map(projectId => [projectId, { projectId, name: `项目 ${projectId}` }]));
  const events = [], timers = new Map(), pending = []; let timerId = 0;
  const emptyRaw = { status: '尚未读取照片信息', imageInfo: '尚未读取', previewStatus: '尚未读取', exifItems: [] };
  const Page = production('pages/ProjectPageController.ets', 'ProjectPageController', {
    EditorSessionService: Editor, EMPTY_RAW_RESULT: emptyRaw, ProjectWorkflowDeletionError,
    CrashRecoveryService: { load: () => undefined },
    ProjectLibraryController: {
      list: () => [...stored.values()], formatError: error => error.message,
      deleteCascade: (_context, projectId) => new Promise((resolve, reject) => {
        events.push(['delete', projectId]);
        pending.push({ resolve() { stored.delete(projectId); resolve({ deletedJobCount: 1,
          deletedAssetSetCount: 1, deletedOutputCount: 1 }); }, reject });
      })
    },
    setTimeout(callback, delay) { assert.equal(delay, 8000); timers.set(++timerId, callback); return timerId; },
    clearTimeout: id => timers.delete(id)
  });
  const bridge = { state: { projectSummaries: [...stored.values()], pendingDeleteProjectId: 'A',
    undoDeleteProjectId: '', undoDeleteProjectName: '', projectDeleteBusy: false,
    hasLocalProject: stored.size > 0, hasImportedAsset: true, importedAsset: session.document.importedAsset,
    rawProbeResult: { status: '已读取 A.raw' }, rawProbeMessage: 'A.raw', rawProbeRevision: 7 }, shell: {}, chrome: {},
    getContext: () => ({}), getSession: () => session,
    updateSession(next, recordHistory) { events.push(['session', next.document.projectId, recordHistory]); session = next; },
    resetHistory: next => events.push(['history', next.document.projectId]),
    syncSelectedLayerDraft: next => events.push(['draft', next.document.projectId]),
    requestPreview: delay => events.push(['preview', delay]), refreshWorkflowJobs: () => events.push(['jobs']),
    openFailure: (...args) => events.push(['failure', ...args]) };
  const page = new Page();
  return { page, bridge, events, stored, timers, pending, emptyRaw,
    get session() { return session; }, set session(next) { session = next; },
    tick() { for (const [id, callback] of [...timers]) { timers.delete(id); callback(); } } };
}

describe('项目延迟删除：会话所有权与撤销窗口的真实执行', () => {
  test('删除当前A，即使库中仍有B也清空已删会话、历史和旧素材状态', async () => {
    const f = fixture();
    await f.page.deleteCascade(f.bridge, 'A');
    assert.deepEqual(f.bridge.state.projectSummaries.map(p => p.projectId), ['B']);
    assert.equal(f.session.document.projectId, 'A');
    f.tick(); assert.equal(f.bridge.state.projectDeleteBusy, true);
    f.pending[0].resolve(); await flush();
    assert.notEqual(f.session.document.projectId, 'A', f.bridge.state.importMessage);
    assert.equal(f.session.document.hasImportedAsset, false);
    assert.equal(f.bridge.state.hasImportedAsset, false);
    assert.equal(f.bridge.state.importedAsset.uri, '');
    assert.equal(f.bridge.state.rawProbeResult, f.emptyRaw);
    assert.equal(f.bridge.state.rawProbeRevision, 8);
    assert.equal(f.bridge.state.hasLocalProject, true);
    assert.equal(f.bridge.state.projectDeleteBusy, false);
    const id = f.session.document.projectId;
    assert.deepEqual(f.events, [['delete', 'A'], ['jobs'], ['session', id, false],
      ['history', id], ['draft', id], ['preview', 0]]);
  });

  test('删除A等待时切到B/新建未保存C，完成后不重置新会话、历史或素材，即使库已空', async () => {
    for (const phase of ['undo-window', 'storage-await']) for (const newId of ['B', 'unsaved-C']) {
      const f = fixture(newId === 'B' ? ['A', 'B'] : ['A']);
      await f.page.deleteCascade(f.bridge, 'A');
      if (phase === 'storage-await') f.tick();
      const newSession = { document: { projectId: newId, projectName: newId }, dirty: newId === 'unsaved-C' };
      const newAsset = { uri: `/original/${newId}.raw` }, raw = { status: newId };
      f.session = newSession; f.bridge.state.importedAsset = newAsset; f.bridge.state.rawProbeResult = raw;
      if (phase === 'undo-window') f.tick();
      f.pending[0].resolve(); await flush();
      assert.equal(f.session, newSession); assert.equal(f.bridge.state.importedAsset, newAsset);
      assert.equal(f.bridge.state.rawProbeResult, raw); assert.equal(f.bridge.state.rawProbeRevision, 7);
      assert.deepEqual(f.events, [['delete', 'A'], ['jobs']]);
      assert.equal(f.bridge.state.hasLocalProject, newId === 'B');
    }
  });

  test('窗口内撤销不删文件、不动会话；窗口结束后不能伪报撤销或并发开启第二次删除', async () => {
    const before = fixture(), original = before.session;
    await before.page.deleteCascade(before.bridge, 'A');
    before.page.undoDelete(before.bridge); before.tick();
    assert.equal(before.session, original); assert.equal(before.stored.has('A'), true);
    assert.equal(before.timers.size, 0); assert.equal(before.pending.length, 0);
    assert.match(before.bridge.state.importMessage, /已撤销删除/);
    const during = fixture(); await during.page.deleteCascade(during.bridge, 'A'); during.tick();
    const message = during.bridge.state.importMessage;
    during.page.undoDelete(during.bridge);
    await during.page.deleteCascade(during.bridge, 'B');
    assert.equal(during.bridge.state.undoDeleteProjectId, 'A');
    assert.equal(during.bridge.state.importMessage, message);
    assert.equal(during.timers.size, 0); assert.equal(during.pending.length, 1);
    during.pending[0].resolve(); await flush();
    assert.equal(during.stored.has('B'), true);
  });

  test('删除失败恢复库可见性并保留当前会话/历史；不把失败当成功清空', async () => {
    const f = fixture(), original = f.session;
    await f.page.deleteCascade(f.bridge, 'A'); f.tick();
    f.pending[0].reject(new Error('injected storage failure')); await flush();
    assert.equal(f.session, original); assert.equal(f.bridge.state.projectDeleteBusy, false);
    assert.equal(f.bridge.state.undoDeleteProjectId, '');
    assert.deepEqual(f.bridge.state.projectSummaries.map(p => p.projectId), ['A', 'B']);
    assert.deepEqual(f.events, [['delete', 'A']]);
    assert.match(f.bridge.state.importMessage, /项目删除失败.*injected storage failure/);
  });

  test('错误携带不同项目ID时不能据此清空当前A会话', async () => {
    const f = fixture(), original = f.session;
    await f.page.deleteCascade(f.bridge, 'A'); f.tick();
    f.pending[0].reject(new ProjectWorkflowDeletionError('B', 'deleted', '不属于A的失败'));
    await flush();
    assert.equal(f.session, original); assert.equal(f.stored.has('A'), true);
    assert.deepEqual(f.events, [['delete', 'A']]);
  });
});
