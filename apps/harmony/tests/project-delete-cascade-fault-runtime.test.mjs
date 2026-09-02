import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import * as outputMath from '../entry/src/main/ets/services/workflow/WorkflowOutputDeliveryMath.ts';
import { Editor, History, Pipeline, deferred, flush, production, projectStorage, session }
  from './helpers/data-safety-production.mjs';

// 文件故障只注入 FileIO；实际页面、自动保存、项目/历史仓储和删除日志连续执行。
function fixture() {
  const h = projectStorage(), timers = new Map(), events = [], begin = deferred();
  const a = session('A'), b = session('B', '/app/files/lumen-assets/B.jpg');
  h.files.set(a.document.importedAsset.uri, 'A 原片'); h.files.set(b.document.importedAsset.uri, 'B 原片');
  let current = h.Library.save(h.context, { session: a, historySnapshots: [a], historyCursor: 0 }).session;
  h.Library.save(h.context, { session: b, historySnapshots: [b], historyCursor: 0 });
  let holdDeletion = false, now = 0, nextTimer = 0;
  const lifecycle = production('services/project/ProjectWorkflowLifecycleService.ets',
    '({ ProjectWorkflowLifecycleService, ProjectWorkflowDeletionError })', {
      ...h, ...outputMath, ProjectRepositoryService: h.Repository, ProjectHistoryRepositoryService: h.HistoryRepository,
      LUMEN_PROJECT_WORKFLOW_DELETION_FILE_KIND: 'lumen-project-workflow-deletion',
      LUMEN_PROJECT_WORKFLOW_DELETION_SCHEMA_VERSION: 1,
      WorkflowJobService: {
        collectProjectRecords: (_context, projectId) => ({ projectId, taskIds: ['taskA'], jobIds: ['jobA'],
          assetSetIds: [], outputs: [], hasActiveExecution: false }),
        deleteRecordFiles: () => events.push('records-deleted'), collectOutputUris: () => []
      },
      WorkflowResultDeliveryService: {
        beginProjectDeletion: () => holdDeletion ? begin.promise : Promise.resolve(),
        endProjectDeletion: () => events.push('deletion-ended'),
        deleteReceiptsForJobs: () => events.push('receipts-deleted')
      }, AssetSetRepositoryService: {}
    });
  const Library = production('services/project/ProjectLibraryController.ets', 'ProjectLibraryController', {
    EditorSessionService: Editor, ProjectRepositoryService: h.Repository,
    ProjectHistoryRepositoryService: h.HistoryRepository, ...lifecycle
  });
  const clock = {
    setTimeout(callback, delay) { const id = ++nextTimer; timers.set(id, { callback, due: now + delay }); return id; },
    clearTimeout: id => timers.delete(id)
  };
  class PreviewBoundary {
    static hasStructuredLayers() { return true; }
    static requiresCompositeCanvas() { return true; }
    static selectedDisplayLayer() { return undefined; }
    cancelAllAdjustments() {} cancelCanvas() {} requestCanvas() {} requestFinalAdjustment() {} dispose() {}
  }
  const Document = production('pages/EditorDocumentPageController.ets', 'EditorDocumentPageController', {
    ...clock, fileIo: h.fileIo, EditorHistoryController: History, EditorSessionService: Editor,
    AdjustmentPipelineService: Pipeline, MAX_EDITOR_HISTORY_STEPS: 50, EditorPreviewCoordinator: PreviewBoundary,
    ContinuationService: { publishActiveSession() {} }
  });
  const Page = production('pages/ProjectPageController.ets', 'ProjectPageController', {
    ...clock, ...lifecycle, EditorSessionService: Editor, ProjectLibraryController: Library,
    EMPTY_RAW_RESULT: { status: '尚未读取照片信息' }, CrashRecoveryService: { load: () => undefined, clear() {} }
  });
  const document = new Document(), page = new Page(), chrome = {}, shell = {};
  const state = { undoDeleteProjectId: '', undoDeleteProjectName: '', projectDeleteBusy: false,
    pendingDeleteProjectId: '', projectSummaries: Library.list(h.context), rawProbeRevision: 0,
    hasImportedAsset: true, importedAsset: current.document.importedAsset };
  const documentBridge = { chrome, getSession: () => current, setSession: value => { current = value; },
    getContext: () => h.context, getDeviceType: () => 'pad', autoSaveSuppressed: () => false,
    saveSilently: () => page.save(bridge, true), preview: { histogramBins: [], adjustmentPreviews: [],
      histogramShadowWarningUri: '', histogramHighlightWarningUri: '', canvasInteractiveState: {} } };
  const bridge = { state, chrome, shell, getSession: () => current, getContext: () => h.context,
    historySnapshots: () => document.historySnapshots(), historyCursor: () => document.historyCursor(),
    updateSession: (next, record) => document.update(documentBridge, next, record),
    replaceCurrentHistory: next => document.replaceCurrentHistory(next),
    updateHistoryState: () => document.updateHistoryState(documentBridge),
    resetHistory: next => document.resetHistory(documentBridge, next),
    syncSelectedLayerDraft: next => events.push(['draft', next.document.projectId]),
    refreshWorkflowJobs: () => events.push('jobs-refreshed'), requestPreview: () => {},
    openFailure: (...args) => events.push(['failure', ...args]) };
  document.resetHistory(documentBridge, current);
  async function advance(ms) {
    now += ms;
    for (;;) {
      const ready = [...timers].filter(([, timer]) => timer.due <= now).sort((a, b) => a[1].due - b[1].due);
      if (!ready.length) break;
      const [id, timer] = ready[0]; timers.delete(id); timer.callback(); await flush();
    }
  }
  const journalPath = '/app/files/lumen-workflows/project-deletions/A.project-deletion.json';
  return { ...h, ...lifecycle, Library, page, document, bridge, documentBridge, state, chrome, shell, events,
    a, b, journalPath, advance, begin, get current() { return current; },
    setCurrent(next) { document.update(documentBridge, next, false); document.resetHistory(documentBridge, next); },
    set holdDeletion(value) { holdDeletion = value; },
    async startDelete() { await page.deleteCascade(bridge, 'A'); await advance(8000); }
  };
}

describe('级联删除的部分失败：真实日志、会话与自动保存一致性', () => {
  test('兄弟历史不可读时正文已删：收起当前A，保留素材/日志；排队自动保存不能重建A', async () => {
    const h = fixture(); h.holdDeletion = true;
    h.files.set(h.historyPath('B'), '{broken history');
    await h.startDelete();
    const pendingEdit = Editor.cloneSession(h.current); pendingEdit.dirty = true;
    h.document.update(h.documentBridge, pendingEdit);
    h.begin.resolve(); await flush();
    assert.equal(h.files.has(h.path('A')), false);
    assert.equal(h.files.has(h.journalPath), true);
    assert.equal(h.files.get(h.a.document.importedAsset.uri), 'A 原片');
    assert.notEqual(h.current.document.projectId, 'A', h.state.importMessage);
    assert.equal(h.current.document.hasImportedAsset, false); assert.equal(h.document.historyLength(), 1);
    assert.equal(h.state.hasImportedAsset, false);
    assert.match(h.state.importMessage, /项目已删除.*清理.*重试/);
    await h.advance(1200);
    assert.equal(h.files.has(h.path('A')), false, '原先排队的自动保存不可重建已删项目');
    h.HistoryRepository.save(h.context, 'B', [h.b], 0);
    const report = await h.ProjectWorkflowLifecycleService.reconcilePendingProjectDeletions(h.context);
    assert.equal(report.completedCount, 1); assert.deepEqual(report.issues, []);
    assert.equal(h.files.has(h.journalPath), false); assert.equal(h.files.has(h.path('A')), false);
  });

  test('正文unlink之后最近索引写失败，也识别为部分删除而不是保留A会话', async () => {
    const h = fixture();
    h.setFault((operation, path) => {
      if (operation === 'fsync' && path?.includes('.lumen-project-recency.json.tmp-')) throw new Error('index fsync failed');
    });
    await h.startDelete();
    assert.equal(h.files.has(h.path('A')), false); assert.equal(h.files.has(h.journalPath), true);
    assert.notEqual(h.current.document.projectId, 'A');
    assert.match(h.state.importMessage, /项目已删除.*清理.*重试/);
  });

  test('正文unlink前失败：不清空现有会话，日志仍待重试，手动/自动保存不能覆盖删除请求', async () => {
    const h = fixture(), original = h.current;
    h.setFault((operation, path) => {
      if (operation === 'unlink' && path === h.path('A')) throw new Error('body unlink denied');
    });
    await h.startDelete();
    assert.equal(h.current, original); assert.equal(h.files.has(h.path('A')), true);
    assert.equal(h.files.has(h.journalPath), true);
    const before = h.files.get(h.path('A'));
    assert.match(h.state.importMessage, /项目正文仍保留.*重试/);
    const edited = Editor.cloneSession(h.current); edited.document.projectName = '删除失败后的修改'; edited.dirty = true;
    h.document.update(h.documentBridge, edited); await h.advance(1200);
    assert.equal(h.files.get(h.path('A')), before); assert.equal(h.chrome.projectSavePhase, 'failed');
    await h.page.save(h.bridge);
    assert.equal(h.files.get(h.path('A')), before); assert.equal(h.current, edited);
    assert.match(h.shell.sessionRecoveredMessage, /删除.*保存/);
    assert.equal(h.chrome.editorStatusMessage, h.shell.sessionRecoveredMessage);
  });

  for (const nextId of ['B', 'unsaved-C']) {
    test(`删除A在等待阶段切到${nextId}：部分失败不清空新会话，保存新项目仍允许`, async () => {
      const h = fixture(); h.holdDeletion = true;
      h.files.set(h.historyPath('B'), '{broken history');
      await h.startDelete(); assert.equal(h.state.projectDeleteBusy, true);
      const next = session(nextId, `/app/files/lumen-assets/${nextId}.jpg`); next.dirty = true;
      h.setCurrent(next); h.state.importedAsset = next.document.importedAsset;
      h.begin.resolve(); await flush();
      assert.equal(h.current, next); assert.equal(h.state.importedAsset, next.document.importedAsset);
      assert.equal(h.document.historyLength(), 1);
      assert.equal(h.files.has(h.path('A')), false); assert.equal(h.files.has(h.journalPath), true);
      await h.page.save(h.bridge, true);
      assert.equal(h.chrome.projectSavePhase, 'saved');
      assert.equal(h.Repository.loadProjectSnapshot(h.context, nextId).document.projectId, nextId);
      assert.equal(h.files.has(h.path('A')), false);
    });
  }

  test('等待删除屏障时禁止保存A；删除日志已存在时旧异步快照重入也不能重建A', async () => {
    const h = fixture(); h.holdDeletion = true;
    h.files.set(h.historyPath('B'), '{broken history');
    await h.startDelete();
    const before = h.files.get(h.path('A'));
    const stale = Editor.cloneSession(h.current); stale.document.projectName = '旧异步回调'; stale.dirty = true;
    h.setCurrent(stale); await h.page.save(h.bridge, true);
    assert.equal(h.files.get(h.path('A')), before); assert.equal(h.chrome.projectSavePhase, 'failed');
    h.begin.resolve(); await flush();
    h.setCurrent(stale); await h.advance(1200);
    assert.equal(h.files.has(h.path('A')), false); assert.equal(h.files.has(h.journalPath), true);
    assert.equal(h.chrome.projectSavePhase, 'failed'); assert.equal(h.current, stale);
  });

  test('删除日志提交前失败：正文/历史均未删，原会话可继续保存，不冒充部分删除', async () => {
    const h = fixture(), original = h.current;
    const body = h.files.get(h.path('A')), history = h.files.get(h.historyPath('A'));
    h.setFault((operation, path) => {
      if (operation === 'fsync' && path?.includes('.project-deletion.json.tmp-')) throw new Error('journal fsync denied');
    });
    await h.startDelete();
    assert.equal(h.current, original); assert.equal(h.files.get(h.path('A')), body);
    assert.equal(h.files.get(h.historyPath('A')), history); assert.equal(h.files.has(h.journalPath), false);
    assert.match(h.state.importMessage, /项目删除失败/); assert.doesNotMatch(h.state.importMessage, /项目已删除/);
    await h.page.save(h.bridge, true);
    assert.equal(h.chrome.projectSavePhase, 'saved'); assert.equal(h.current.document.projectId, 'A');
  });

  test('无法确认正文存在性时保留会话并暂停保存；不能把读取异常当作已删除', async () => {
    const h = fixture(), original = h.current;
    h.setFault((operation, path) => {
      if (operation === 'access' && path === h.path('A')) throw new Error('stat permission denied');
    });
    await h.startDelete();
    assert.equal(h.current, original); assert.equal(h.files.has(h.path('A')), true);
    assert.equal(h.files.has(h.journalPath), true);
    assert.match(h.state.importMessage, /删除状态暂时无法确认/);
    await h.page.save(h.bridge, true);
    assert.equal(h.chrome.projectSavePhase, 'failed'); assert.equal(h.current, original);
    h.setFault(() => undefined);
    const result = await h.ProjectWorkflowLifecycleService.reconcilePendingProjectDeletions(h.context);
    assert.equal(result.completedCount, 1); assert.equal(h.files.has(h.journalPath), false);
  });

  test('损坏但仍存在的正文不是“已不存在”：真实级联仍删除其正文，保持可重复执行', async () => {
    const h = fixture(); h.files.set(h.path('A'), '{corrupt but present');
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A'), undefined);
    assert.equal(h.Repository.projectExists(h.context, 'A'), true);
    const result = await h.ProjectWorkflowLifecycleService.deleteProjectCascade(h.context, 'A');
    assert.equal(result.projectExisted, true); assert.equal(h.files.has(h.path('A')), false);
    assert.equal(h.files.has(h.journalPath), false);
    assert.equal((await h.ProjectWorkflowLifecycleService.deleteProjectCascade(h.context, 'A')).projectExisted, false);
  });

  test('检查删除日志本身发生I/O错误时失败关闭，不触碰项目/历史；存储恢复后正常保存', async () => {
    const h = fixture();
    const body = h.files.get(h.path('A')), history = h.files.get(h.historyPath('A'));
    const edited = Editor.cloneSession(h.current); edited.document.projectName = '检查日志时失败'; edited.dirty = true;
    h.setCurrent(edited);
    h.setFault((operation, path) => {
      if (operation === 'access' && path === h.journalPath) throw new Error('deletion journal access denied');
    });
    await h.advance(1200);
    assert.equal(h.files.get(h.path('A')), body); assert.equal(h.files.get(h.historyPath('A')), history);
    assert.equal(h.chrome.projectSavePhase, 'failed'); assert.equal(h.current, edited);
    assert.match(h.shell.sessionRecoveredMessage, /deletion journal access denied/);
    h.setFault(() => undefined); await h.page.save(h.bridge, true);
    assert.equal(h.chrome.projectSavePhase, 'saved');
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '检查日志时失败');
  });

  test('无法解析的删除日志仍阻止保存，不能以“无有效日志”放行覆盖项目', async () => {
    const h = fixture(), body = h.files.get(h.path('A'));
    h.files.set(h.journalPath, '{corrupt deletion journal');
    await h.page.save(h.bridge, true);
    assert.equal(h.files.get(h.path('A')), body); assert.equal(h.chrome.projectSavePhase, 'failed');
    assert.equal(h.files.get(h.journalPath), '{corrupt deletion journal');
  });

  test('删除A等待屏障时并发保存B和新建C均允许，A完成后仍不改当前C会话', async () => {
    const h = fixture(); h.holdDeletion = true; await h.startDelete();
    for (const id of ['B', 'unsaved-C']) {
      const other = session(id, `/app/files/lumen-assets/${id}.jpg`); other.dirty = true;
      h.setCurrent(other); await h.page.save(h.bridge, true);
      assert.equal(h.chrome.projectSavePhase, 'saved');
      assert.equal(h.Repository.loadProjectSnapshot(h.context, id).document.projectId, id);
      assert.equal(h.state.projectDeleteBusy, true);
    }
    const current = h.current; h.begin.resolve(); await flush();
    assert.equal(h.current, current); assert.equal(h.files.has(h.path('A')), false);
    assert.equal(h.state.projectDeleteBusy, false);
  });

  test('同进程恢复完成并移除日志后，先前保留的A会话和迟到回调不能再次创建A', async () => {
    const h = fixture();
    h.setFault((operation, path) => {
      if (operation === 'unlink' && path === h.path('A')) throw new Error('temporarily busy');
    });
    await h.startDelete(); assert.equal(h.current.document.projectId, 'A');
    h.setFault(() => undefined);
    const report = await h.ProjectWorkflowLifecycleService.reconcilePendingProjectDeletions(h.context);
    assert.equal(report.completedCount, 1); assert.equal(h.files.has(h.journalPath), false);
    assert.equal(h.files.has(h.path('A')), false);
    const late = Editor.cloneSession(h.current); late.document.projectName = '删除后返回的旧调整'; late.dirty = true;
    h.setCurrent(late); await h.advance(1200);
    assert.equal(h.files.has(h.path('A')), false);
    assert.equal(h.chrome.projectSavePhase, 'failed');
    await h.page.save(h.bridge);
    assert.equal(h.files.has(h.path('A')), false); assert.equal(h.current, late);
  });
});
