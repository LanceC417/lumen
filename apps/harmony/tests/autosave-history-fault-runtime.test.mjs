import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import { Editor, History, Pipeline, flush, production, projectStorage } from './helpers/data-safety-production.mjs';

// 实际文档控制器、页面保存控制器、历史控制器及三份持久化仓储串联。
// 只替换平台时钟、像素预览/接续服务和 FileIO；不替换保存、撤销或延迟调度方法。
function fixture() {
  const storage = projectStorage(), timers = new Map(), failures = [], continuation = [];
  let now = 0, nextId = 0, suppressed = false, current = Editor.createBlankSession(320, 240);
  current.document.projectId = 'A'; current.document.projectName = '初始项目'; current.dirty = false;
  const saved = storage.Library.save(storage.context, { session: current, historySnapshots: [current], historyCursor: 0 });
  current = saved.session;
  class PreviewPlatform {
    static hasStructuredLayers() { return true; }
    static requiresCompositeCanvas() { return true; }
    static selectedDisplayLayer() { return undefined; }
    cancelAllAdjustments() {} cancelCanvas() {} requestCanvas() {} requestFinalAdjustment() {} dispose() {}
  }
  const Document = production('pages/EditorDocumentPageController.ets', 'EditorDocumentPageController', {
    EditorHistoryController: History, EditorSessionService: Editor, AdjustmentPipelineService: Pipeline,
    MAX_EDITOR_HISTORY_STEPS: 50, EditorPreviewCoordinator: PreviewPlatform,
    ContinuationService: { publishActiveSession(value) { continuation.push(value.document.projectId); } },
    fileIo: storage.fileIo,
    setTimeout(callback, delay) { const id = ++nextId; timers.set(id, { callback, due: now + delay }); return id; },
    clearTimeout(id) { timers.delete(id); }
  });
  const ProjectPage = production('pages/ProjectPageController.ets', 'ProjectPageController', {
    EditorSessionService: Editor, ProjectLibraryController: storage.Library,
    ProjectWorkflowLifecycleService: production('services/project/ProjectWorkflowLifecycleService.ets',
      'ProjectWorkflowLifecycleService', storage),
    CrashRecoveryService: { load: () => undefined, clear() {} }
  });
  const document = new Document(), page = new ProjectPage();
  const chrome = {}, shell = {}, state = { undoDeleteProjectId: '', projectSummaries: [], hasLocalProject: true };
  const preview = { histogramBins: [], adjustmentPreviews: [], histogramShadowWarningUri: '',
    histogramHighlightWarningUri: '', canvasInteractiveState: {} };
  const documentBridge = { chrome, preview, getSession: () => current, setSession(value) { current = value; },
    getContext: () => storage.context, getDeviceType: () => 'pad', autoSaveSuppressed: () => suppressed,
    saveSilently: () => page.save(projectBridge, true) };
  const projectBridge = { state, chrome, shell, getContext: () => storage.context, getSession: () => current,
    historySnapshots: () => document.historySnapshots(), historyCursor: () => document.historyCursor(),
    updateSession: (value, record) => document.update(documentBridge, value, record),
    replaceCurrentHistory: value => document.replaceCurrentHistory(value),
    updateHistoryState: () => document.updateHistoryState(documentBridge),
    openFailure: (...args) => failures.push(args) };
  document.resetHistory(documentBridge, current);
  async function advance(ms) {
    now += ms;
    for (;;) {
      const ready = [...timers].filter(([, timer]) => timer.due <= now).sort((a, b) => a[1].due - b[1].due);
      if (!ready.length) break;
      const [id, timer] = ready[0]; timers.delete(id); timer.callback(); await flush();
    }
  }
  function change(name, record = true) {
    const next = Editor.cloneSession(current); next.document.projectName = name; next.dirty = true;
    document.update(documentBridge, next, record); return next;
  }
  return { ...storage, document, page, documentBridge, projectBridge, chrome, shell, state, timers, failures,
    continuation, advance, change, get current() { return current; }, set suppressed(value) { suppressed = value; } };
}

describe('自动保存与历史交叉状态：真实页面到持久化链路', () => {
  test('快速连续编辑只保存最终提交状态，不改写调用方快照或额外插入保存历史', async () => {
    const h = fixture();
    const first = h.change('第一笔'); await h.advance(700);
    const second = h.change('第二笔'); const originalSecond = JSON.stringify(second);
    await h.advance(1199);
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '初始项目');
    assert.equal(h.timers.size, 1); assert.equal(h.document.historyLength(), 3);
    await h.advance(1);
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '第二笔');
    assert.equal(h.current.dirty, false); assert.equal(h.chrome.projectSavePhase, 'saved');
    assert.equal(h.document.historyLength(), 3); assert.equal(h.document.historyCursor(), 2);
    assert.equal(h.HistoryRepository.load(h.context, 'A').snapshots[2].dirty, false);
    assert.equal(first.dirty, true); assert.equal(JSON.stringify(second), originalSecond);
    assert.equal(h.timers.size, 0); assert.equal(h.handles.size, 0);
  });

  test('撤销到先前已保存节点仍必须重新标脏并落盘，随后重做可恢复未来节点', async () => {
    const h = fixture(); h.change('第一次'); await h.advance(1200); h.change('第二次'); await h.advance(1200);
    h.document.undo(h.documentBridge);
    assert.equal(h.current.document.projectName, '第一次'); assert.equal(h.current.dirty, true);
    assert.equal(h.chrome.projectSavePhase, 'dirty'); assert.equal(h.chrome.canRedo, true);
    await h.advance(1200);
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '第一次');
    const stored = h.HistoryRepository.load(h.context, 'A');
    assert.equal(stored.cursor, 1); assert.equal(stored.snapshots[2].document.projectName, '第二次');
    h.document.redo(h.documentBridge); assert.equal(h.current.dirty, true); await h.advance(1200);
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '第二次');
    assert.equal(h.HistoryRepository.load(h.context, 'A').cursor, 2);
  });

  test('确认从旧节点继续后只删除未来分支，保存和重开历史游标一致', async () => {
    const h = fixture(); h.change('第一步'); h.change('第二步'); h.change('第三步');
    h.document.restoreHistoryAt(h.documentBridge, 1);
    h.document.confirmHistoryBranch(h.documentBridge);
    assert.equal(h.document.historyLength(), 2); assert.equal(h.chrome.canRedo, false);
    h.change('新的第二步'); await h.advance(1200);
    const stored = h.HistoryRepository.load(h.context, 'A');
    assert.equal(stored.cursor, 2);
    assert.deepEqual(stored.snapshots.map(value => value.document.projectName), ['初始项目', '第一步', '新的第二步']);
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '新的第二步');
  });

  test('已排队自动保存遇到裁切草稿必须暂停，提交后才保存且不新增历史节点', async () => {
    const h = fixture(); h.change('待提交调整'); h.suppressed = true;
    await h.advance(1200);
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '初始项目');
    assert.equal(h.current.dirty, true); assert.equal(h.document.historyLength(), 2);
    h.suppressed = false;
    h.document.update(h.documentBridge, Editor.cloneSession(h.current), false);
    await h.advance(1200);
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '待提交调整');
    assert.equal(h.document.historyLength(), 2);
  });

  test('自动保存 I/O 失败保留当前编辑与历史，不弹打断式对话框；下一次编辑可成功重试', async () => {
    const h = fixture(); h.change('未写成功');
    h.setFault((operation, path) => {
      if (operation === 'fsync' && path?.includes('A.lumen.json.tmp-')) throw new Error('disk full');
    });
    await h.advance(1200);
    assert.equal(h.current.document.projectName, '未写成功'); assert.equal(h.current.dirty, true);
    assert.equal(h.chrome.projectSavePhase, 'failed'); assert.equal(h.document.historyLength(), 2);
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '初始项目');
    assert.deepEqual(h.failures, []); assert.equal(h.handles.size, 0);
    h.setFault(() => undefined); h.change('重试后的修改'); await h.advance(1200);
    assert.equal(h.chrome.projectSavePhase, 'saved'); assert.equal(h.current.dirty, false);
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '重试后的修改');
    assert.equal(h.document.historyLength(), 3);
  });

  test('手动保存失败只报告失败、不清空用户编辑和历史，也不伪装成功', async () => {
    const h = fixture(); const dirty = h.change('手动保存失败');
    h.setFault((operation, path) => {
      if (operation === 'move' && path?.includes('A.lumen.json.tmp-')) throw new Error('volume readonly');
    });
    await h.page.save(h.projectBridge);
    assert.equal(h.current, dirty); assert.equal(h.current.dirty, true);
    assert.equal(h.chrome.projectSavePhase, 'failed'); assert.equal(h.failures.length, 1);
    assert.match(h.failures[0][0], /保存失败/);
    assert.equal(h.document.historyLength(), 2);
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '初始项目');
  });

  test('切换到已保存的其他项目后，旧计时器不能把旧项目参数写到新项目', async () => {
    const h = fixture(); h.change('A 未提交');
    const b = Editor.createBlankSession(640, 480); b.document.projectId = 'B'; b.document.projectName = '项目 B';
    const savedB = h.Library.save(h.context, { session: b, historySnapshots: [b], historyCursor: 0 }).session;
    const beforeB = h.files.get(h.path('B'));
    h.document.update(h.documentBridge, savedB, false); h.document.resetHistory(h.documentBridge, savedB);
    await h.advance(1200);
    assert.equal(h.current.document.projectId, 'B'); assert.equal(h.files.get(h.path('B')), beforeB);
    assert.equal(h.Repository.loadProjectSnapshot(h.context, 'A').document.projectName, '初始项目');
    assert.equal(h.document.historyLength(), 1);
  });

  test('退出控制器释放延迟任务，清理后不能再写入已离开的项目', async () => {
    const h = fixture(); h.change('离开前未提交');
    const before = h.files.get(h.path('A'));
    assert.equal(h.timers.size, 1);
    h.document.dispose(h.documentBridge); await h.advance(5000);
    assert.equal(h.timers.size, 0); assert.equal(h.files.get(h.path('A')), before);
  });
});
