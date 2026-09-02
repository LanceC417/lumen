import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import { normalizeLayerSelection } from '../entry/src/main/ets/services/editor/LayerLayoutMath.ts';
import { resolveAnalyticsMediaFormat } from '../entry/src/main/ets/services/backend/AnalyticsEventMath.ts';
import { resolveEditorBackAction } from '../entry/src/main/ets/services/editor/EditorBackNavigationMath.ts';
import { copyDocumentColorPipeline } from '../entry/src/main/ets/models/DocumentColorPipeline.ts';
import { copyLayerMaskGradientEdit } from '../entry/src/main/ets/models/LayerMaskGradientEditMath.ts';

// 执行真实控制器；只替换页面桥接、项目存储与平台预览，不复制限量/过滤/返回规则。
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
const Query = production('pages/EditorPageQuery.ets', 'EditorPageQuery');
const Library = production('services/project/ProjectLibraryController.ets', 'ProjectLibraryController');
const Home = production('pages/HomePageController.ets', 'HomePageController', {
  EditorPageQuery: Query, ProjectLibraryController: Library
});
const Lifecycle = production('pages/EditorProjectLifecycleController.ets', 'EditorProjectLifecycleController', {
  EditorPageQuery: Query, EditorSessionService: Editor,
  EMPTY_IMPORTED_ASSET: Editor.createBlankSession().document.importedAsset,
  EMPTY_RAW_RESULT: { status: '尚未读取照片信息', imageInfo: '尚未读取', previewStatus: '尚未读取', exifItems: [] }
});

function homeFixture(count = 19) {
  const projects = Array.from({ length: count }, (_, index) => ({ projectId: `project-${index}`,
    name: index >= 8 ? `Galaxy ${index}` : `山峰 ${index}`, updatedAt: `2026-08-${31 - index}T08:00:00Z`,
    coverAssetUri: index % 2 ? `/original/${index}.jpg` : '', isRaw: index % 3 === 0, layerCount: index + 1 }));
  const events = [];
  const bridge = {
    projects: () => projects, formatProjectDate: value => `date:${value}`,
    renameProject: (...args) => events.push(['rename', ...args]),
    duplicateProject: (...args) => events.push(['duplicate', ...args]),
    requestDeleteProject: (...args) => events.push(['delete', ...args]),
    openProjects: () => events.push(['projects']), openRecent: () => events.push(['recent']),
    openBatchExport: () => events.push(['batch'])
  };
  return { home: new Home(), bridge, projects, events };
}

function navigationFixture(origin = 'home') {
  const snapshots = new Map();
  for (const id of ['A', 'B']) {
    const saved = Editor.createBlankSession(320, 240);
    saved.document.projectId = id;
    saved.document.projectName = `项目 ${id}`;
    snapshots.set(id, saved);
  }
  let session = snapshots.get('A'), view = origin;
  const events = [], options = { saveFails: false, canCreate: true, canAppend: true };
  const bridge = {
    project: { hasLocalProject: true, projectSummaries: [{ projectId: 'A' }, { projectId: 'B' }],
      projectSearchQuery: 'Galaxy', projectReturnView: 'home' }, shell: {}, chrome: {},
    getSession: () => session, getContext: () => undefined, getView: () => view,
    setView(next) { events.push(['view', next]); view = next; },
    updateSession(next, recordHistory) { events.push(['session', recordHistory]); session = next; },
    resetHistory(next) { events.push(['history', next.document.projectId]); },
    syncDraft(next) { events.push(['draft', next.document.projectId]); },
    trackProjectCreate(...args) { events.push(['create', ...args]); },
    refreshProjects(silent) { events.push(['refresh', silent]); },
    async repairRawCovers() { events.push(['covers']); },
    restoreProject(id, preferredLayerId) {
      events.push(['restore', id, preferredLayerId]);
      if (!snapshots.has(id)) return false;
      session = structuredClone(snapshots.get(id));
      return true;
    },
    async saveProject() {
      events.push(['save', session.document.projectId]);
      if (!options.saveFails) {
        session = { ...session, dirty: false };
        snapshots.set(session.document.projectId, structuredClone(session));
      }
    },
    gateCreateProject() { events.push(['create-gate']); return options.canCreate; },
    gateAddLayer() { events.push(['append-gate']); return options.canAppend; }
  };
  return { page: new Lifecycle(), bridge, events, options, snapshots,
    get session() { return session; }, set session(next) { session = next; },
    get view() { return view; }, set view(next) { view = next; } };
}

describe('首页最近项目与完整项目库：真实展示控制器', () => {
  test('首页默认只展示最近8项，不截断、重排或重命名仓储数组', () => {
    for (const count of [0, 1, 8, 9, 19]) {
      const f = homeFixture(count), before = JSON.stringify(f.projects);
      const result = f.home.projects(f.bridge);
      assert.equal(result.length, Math.min(count, 8));
      assert.deepEqual(result.map(item => item.projectId), f.projects.slice(0, 8).map(item => item.projectId));
      assert.deepEqual(result.map(item => item.projectName), f.projects.slice(0, 8).map(item => item.name));
      assert.equal(JSON.stringify(f.projects), before);
    }
  });

  test('项目库过滤全部摘要而非首页8项，空查询完整展示；库查询不污染下次首页', () => {
    const f = homeFixture(), before = JSON.stringify(f.projects);
    const matches = f.home.projects(f.bridge, 0, '  gALaXy  ');
    assert.equal(matches.length, 11);
    assert.equal(matches[0].projectId, 'project-8');
    assert.equal(matches.at(-1).projectId, 'project-18');
    assert.equal(f.home.projects(f.bridge, 0, 'missing').length, 0);
    assert.equal(f.home.projects(f.bridge, 0, '   ').length, 19);
    assert.equal(f.home.projects(f.bridge, -1).length, 19);
    assert.deepEqual(f.home.projects(f.bridge, 2, 'Galaxy').map(item => item.projectId), ['project-8', 'project-9']);
    assert.equal(f.home.projects(f.bridge)[0].projectId, 'project-0');
    assert.equal(f.home.projects(f.bridge).length, 8);
    assert.equal(JSON.stringify(f.projects), before);
  });

  test('完整库逐项菜单持有正确项目ID，入口分发区分项目库/继续最近/批量导出', () => {
    const f = homeFixture();
    const rows = f.home.projects(f.bridge, 0);
    rows[18].onRename('用户的新名称'); rows[8].onDuplicate(); rows[17].onRequestDelete();
    assert.equal(rows[17].coverAssetUri, 'file:///original/17.jpg');
    assert.equal(rows[17].updatedLabel, `date:${f.projects[17].updatedAt}`);
    assert.equal(rows[18].raw, true);
    f.home.handle(f.bridge, 'projects'); f.home.handle(f.bridge, 'recent'); f.home.handle(f.bridge, 'batch-export');
    assert.deepEqual(f.events, [['rename', 'project-18', '用户的新名称'], ['duplicate', 'project-8'],
      ['delete', 'project-17'], ['projects'], ['recent'], ['batch']]);
  });
});

describe('项目库与编辑器返回：真实生命周期控制器', () => {
  test('打开完整库不加载/改写编辑会话或搜索；从库打开项目后返回库，从首页进入则返回首页', () => {
    for (const origin of ['home', 'projects']) {
      const f = navigationFixture();
      const originalSession = f.session;
      if (origin === 'projects') {
        f.page.openProjects(f.bridge);
        assert.equal(f.view, 'projects');
        assert.equal(f.session, originalSession);
        assert.equal(f.bridge.project.projectSearchQuery, 'Galaxy');
        assert.deepEqual(f.events, [['view', 'projects'], ['refresh', undefined]]);
      }
      assert.equal(f.page.openProject(f.bridge, 'B'), true);
      assert.equal(f.view, 'editor');
      assert.equal(f.bridge.project.projectReturnView, origin);
      assert.equal(f.session.document.projectId, 'B');
      const openedSession = f.session;
      f.page.openHome(f.bridge);
      assert.equal(f.view, origin);
      assert.equal(f.session, openedSession);
      assert.equal(f.bridge.project.projectSearchQuery, 'Galaxy');
    }
  });

  test('损坏项目打开失败不改变页面、返回来源或当前会话，编辑器内部打开不覆盖原来源', () => {
    const f = navigationFixture('projects');
    const original = f.session;
    assert.equal(f.page.openProject(f.bridge, 'missing'), false);
    assert.equal(f.view, 'projects'); assert.equal(f.session, original);
    assert.equal(f.bridge.project.projectReturnView, 'home');
    assert.match(f.bridge.project.importMessage, /无法打开/);
    assert.equal(f.page.openProject(f.bridge, 'A'), true);
    assert.equal(f.page.openProject(f.bridge, 'B'), true);
    assert.equal(f.bridge.project.projectReturnView, 'projects');
    f.page.openHome(f.bridge);
    assert.equal(f.view, 'projects');
  });

  test('未保存更改仍先确认，保存失败不离开；成功保存或明确丢弃才回到原项目库', async () => {
    for (const origin of ['home', 'projects']) {
      for (const choice of ['save', 'discard']) {
        const f = navigationFixture(origin);
        f.page.openProject(f.bridge, 'B');
        f.session = { ...f.session, dirty: true,
          document: { ...f.session.document, projectName: '尚未保存的名称' } };
        const dirty = f.session;
        f.page.openHome(f.bridge);
        assert.equal(f.view, 'editor'); assert.equal(f.session, dirty);
        assert.equal(f.bridge.shell.showLeaveProjectDialog, true);
        if (choice === 'save') {
          f.options.saveFails = true;
          await f.page.saveAndOpenHome(f.bridge);
          assert.equal(f.view, 'editor'); assert.equal(f.session, dirty);
          assert.equal(f.bridge.shell.showLeaveProjectDialog, true);
          f.options.saveFails = false;
          await f.page.saveAndOpenHome(f.bridge);
          assert.equal(f.session.document.projectName, '尚未保存的名称');
        } else {
          f.page.discardAndOpenHome(f.bridge);
          assert.equal(f.session.document.projectName, '项目 B');
        }
        assert.equal(f.view, origin); assert.equal(f.session.dirty, false);
        assert.equal(f.bridge.shell.showLeaveProjectDialog, false);
      }
    }
  });

  test('项目库导入使用新建项目权限，不绕过限制或误按追加图层处理', () => {
    const f = navigationFixture('projects');
    f.options.canCreate = false;
    assert.equal(f.page.canImport(f.bridge), false);
    assert.deepEqual(f.events, [['create-gate']]);
    f.options.canCreate = true;
    assert.equal(f.page.canImport(f.bridge), true);
    f.view = 'editor'; f.options.canAppend = false;
    assert.equal(f.page.canImport(f.bridge), false);
    assert.deepEqual(f.events.at(-1), ['append-gate']);
  });

  test('新建画布/导入新项目刷新返回来源，不继承上一个项目的库或首页来源', async () => {
    for (const origin of ['home', 'projects']) for (const mode of ['blank', 'import']) {
      const f = navigationFixture(origin);
      f.bridge.project.projectReturnView = origin === 'home' ? 'projects' : 'home';
      if (mode === 'blank') f.page.createBlank(f.bridge, 320, 240, 'sRGB');
      else f.page.createFromAsset(f.bridge, { source: '文件', uri: '/test/source.png', fileName: '新照片.png',
        extension: 'png', isRawCandidate: false, sizeText: '1 KB', sizeBytes: 1024, modifiedTimeText: '',
        isOriginalPhoto: true, pixelWidth: 320, pixelHeight: 240 });
      await Promise.resolve();
      assert.equal(f.view, 'editor');
      assert.equal(f.bridge.project.projectReturnView, origin);
      assert.equal(f.session.document.hasImportedAsset, mode === 'import');
      f.page.openHome(f.bridge);
      assert.equal(f.view, origin);
    }
  });
});

function importFixture(origin) {
  const nav = navigationFixture(origin), timers = new Map(), pending = [], discarded = [], tracked = [];
  let timerId = 0;
  const Page = production('pages/ImportPageController.ets', 'ImportPageController', {
    resolveAnalyticsMediaFormat, EMPTY_RAW_RESULT: { status: '尚未读取照片信息' },
    ImportService: {
      pickFromFile: (_context, onStage, cancelled) => new Promise((resolve, reject) => {
        pending.push({ onStage, cancelled, resolve, reject });
      }),
      discardManagedAsset: asset => discarded.push(asset), formatImportError: error => error.message
    },
    setTimeout(callback, delay) { timers.set(++timerId, { callback, delay }); return timerId; },
    clearTimeout: id => timers.delete(id)
  });
  Object.assign(nav.bridge.project, { activeImportAction: '', importStage: '', rawProbeRevision: 0 });
  const imports = [];
  const bridge = { state: nav.bridge.project, chrome: nav.bridge.chrome,
    getContext: () => ({}), getCurrentView: () => nav.view, setCurrentView: value => { nav.view = value; },
    getSession: () => nav.session, canImport: () => nav.page.canImport(nav.bridge),
    createProjectFromAsset(asset) { imports.push(['create', asset]); nav.page.createFromAsset(nav.bridge, asset); },
    appendAsset(asset) { imports.push(['append', asset]); nav.page.appendAsset(nav.bridge, asset); },
    prepareRawAsset: async asset => ({ ...asset, displayUri: '/managed/raw-preview.png' }),
    saveProject: () => nav.bridge.saveProject(), applyPendingExternalImport: () => imports.push(['pending']),
    track: (name, properties) => tracked.push({ name, properties }) };
  const asset = { source: '文件', uri: '/managed/new-photo.png', fileName: '新照片.png', extension: 'png',
    isRawCandidate: false, sizeText: '1 KB', sizeBytes: 1024, modifiedTimeText: '',
    isOriginalPhoto: true, pixelWidth: 320, pixelHeight: 240 };
  return { nav, page: new Page(), bridge, asset, pending, timers, discarded, imports, tracked };
}

describe('文件导入临时画布与最终归属：真实Import→Lifecycle链', () => {
  test('home/projects借用editor显示处理进度后仍新建项目，editor来源才追加当前图层', async () => {
    for (const origin of ['home', 'projects', 'editor']) for (const stages of [false, true]) {
      const f = importFixture(origin), original = f.nav.session;
      const promise = f.page.file(f.bridge);
      assert.equal(f.pending.length, 1);
      if (stages) {
        f.pending[0].onStage('正在生成预览');
        assert.equal(f.nav.view, 'editor');
        assert.equal(f.nav.session, original, '展示进度不能提前覆盖旧项目');
        assert.deepEqual([...f.timers.values()].map(timer => timer.delay), [5000, 15000]);
      }
      f.pending[0].resolve(f.asset); await promise;
      assert.deepEqual(f.imports.map(item => item[0]), [origin === 'editor' ? 'append' : 'create', 'pending']);
      assert.equal(f.nav.view, 'editor');
      if (origin === 'editor') assert.equal(f.nav.session.document.projectId, original.document.projectId);
      else {
        assert.notEqual(f.nav.session.document.projectId, original.document.projectId);
        assert.equal(f.nav.bridge.project.projectReturnView, origin);
        f.nav.page.openHome(f.nav.bridge); assert.equal(f.nav.view, origin);
      }
      assert.equal(f.bridge.state.activeImportAction, ''); assert.equal(f.bridge.state.importStage, '');
      assert.equal(f.timers.size, 0); assert.equal(f.discarded.length, 0);
      assert.equal(f.tracked[0].name, 'image_import');
      assert.equal(f.tracked[0].properties.createdProject, origin !== 'editor');
      assert.equal(f.tracked.filter(event => event.name === 'project_create').length, origin === 'editor' ? 0 : 1);
    }
  });

  test('用户取消/选择器取消/处理失败均恢复实际来源，不创建、追加或保存旧项目', async () => {
    for (const origin of ['home', 'projects', 'editor']) for (const outcome of ['cancel', 'picker-cancel', 'failure']) {
      const f = importFixture(origin), original = f.nav.session;
      const promise = f.page.file(f.bridge);
      f.pending[0].onStage('正在复制照片');
      if (outcome === 'cancel') {
        f.page.cancelFile(f.bridge);
        assert.equal(f.pending[0].cancelled(), true);
        // 底层已完成、但取消通知先到：迟到素材仍必须清理，不能创建项目。
        f.pending[0].resolve(f.asset);
      } else if (outcome === 'picker-cancel') f.pending[0].resolve(undefined);
      else f.pending[0].reject(new Error('injected import failure'));
      await promise;
      assert.equal(f.nav.view, origin); assert.equal(f.nav.session, original);
      assert.deepEqual(f.imports, [['pending']]); assert.equal(f.tracked.length, 0);
      assert.equal(f.nav.events.some(event => event[0] === 'save'), false);
      assert.equal(f.bridge.state.activeImportAction, ''); assert.equal(f.bridge.state.importStage, '');
      assert.equal(f.timers.size, 0);
      assert.deepEqual(f.discarded, outcome === 'cancel' ? [f.asset] : []);
      assert.match(f.bridge.state.importMessage, outcome === 'failure' ? /injected import failure/ : /取消/);
    }
  });

  test('直接发布已导入照片与RAW先准备代理，再按home/projects新建或editor追加', async () => {
    for (const origin of ['home', 'projects', 'editor']) for (const raw of [false, true]) {
      const f = importFixture(origin);
      const source = raw ? { ...f.asset, isRawCandidate: true, extension: 'dng', fileName: '照片.dng' } : f.asset;
      await f.page.publishResult(f.bridge, source, '已取消', 'file_picker');
      assert.equal(f.imports[0][0], origin === 'editor' ? 'append' : 'create');
      assert.equal(f.imports[0][1].displayUri, raw ? '/managed/raw-preview.png' : undefined);
      assert.equal(f.bridge.state.importedAsset, f.imports[0][1]);
      assert.equal(f.tracked[0].name, raw ? 'raw_import' : 'image_import');
      assert.equal(f.bridge.state.rawProbeRevision, 1);
    }
  });
});

describe('完整项目库硬件返回：执行Index实际处理方法', () => {
  test('先关删除/批量导出弹窗且保留库与当前会话，再回首页；关闭弹窗不取消后台队列', () => {
    const code = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
    const method = code.slice(code.indexOf('  onBackPress()'), code.indexOf('  private activeGlobalDialog()'));
    const back = new Function('resolveEditorBackAction', `return ${stripTypeScriptTypes(`function ${method.trim()}`)};`)
      (resolveEditorBackAction);
    for (const dialog of ['delete', 'batch']) {
      const session = { document: { projectId: 'keep', layers: [{ id: 'layer' }] }, dirty: true };
      const queues = [{ queueId: 'running', state: 'running', finished: 3 }];
      const page = { currentView: 'projects', editorSession: session, shellState: {}, feedbackState: {},
        rawState: {}, exportState: {}, projectState: { pendingDeleteProjectId: dialog === 'delete' ? 'target' : '',
          projectSearchQuery: 'Galaxy' }, batchState: { showBatchExportDialog: dialog === 'batch',
          batchExportRunningQueueId: 'running', batchExportQueues: queues, batchExportBusy: true },
        maskState: {}, selectionState: {}, repairState: {}, sourceFrameState: {}, chromeState: { editorHistoryVisible: true },
        workflowState: { selectedWorkflowKind: '', workflowWorkbenchJobId: '' },
        layerCreationState: { generalLayerDialogMode: '' } };
      assert.equal(back.call(page), true);
      assert.equal(page.currentView, 'projects');
      assert.equal(page.projectState.pendingDeleteProjectId, '');
      assert.equal(page.batchState.showBatchExportDialog, false);
      assert.equal(page.batchState.batchExportRunningQueueId, 'running');
      assert.equal(page.batchState.batchExportQueues, queues); assert.equal(page.batchState.batchExportBusy, true);
      assert.equal(page.editorSession, session); assert.equal(page.chromeState.editorHistoryVisible, true);
      assert.equal(back.call(page), true); assert.equal(page.currentView, 'home');
      assert.equal(page.projectState.projectSearchQuery, 'Galaxy'); assert.equal(page.editorSession, session);
      assert.equal(back.call(page), false, '首页无弹窗时才交给系统处理退出');
    }
  });
});
