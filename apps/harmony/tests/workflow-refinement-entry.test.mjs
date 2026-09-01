import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';
import { findWorkflowOutputLayerId } from '../entry/src/main/ets/services/workflow/WorkflowOutputDeliveryMath.ts';
import { primaryWorkflowImageArtifact } from '../entry/src/main/ets/services/workflow/WorkflowPresentationMath.ts';

const source = (name) => readFileSync(new URL(`../entry/src/main/ets/pages/${name}.ets`, import.meta.url), 'utf8');
function methods(name, start, end) {
  const code = source(name);
  const begin = code.indexOf(start);
  assert.ok(begin >= 0 && code.indexOf(end, begin) > begin);
  return code.slice(begin, code.indexOf(end, begin));
}
function compile(name, code, dependencies) {
  return runInNewContext(stripTypeScriptTypes(`class ${name} {\n${code}\n}\n${name};`), dependencies);
}
const artifact = (id, role) => ({ artifactId: id, role, mimeType: 'image/png', uri: `/${id}.png`, sizeBytes: 10 });
const layer = (id, job, output, locked = false) => ({ id, type: locked ? '工作流诊断' : '图片',
  sourceWorkflowJobId: job, sourceArtifactId: output, locked, visible: !locked,
  assetUri: `/${output}.png`, displayAssetUri: `/${output}.png` });
const job = { jobId: 'galaxy', taskId: 'galaxy-task', status: 'succeeded', outputs: [
  artifact('galaxy-main', 'star-reduction-result'), artifact('galaxy-mask', 'star-reduction-mask')
] };

// 调用真实 Home→Lifecycle→Project.restore 方法，只替换项目存储和平台预览边界。
function fixture({ history = false, omitResult = false, lockedResult = false } = {}) {
  const stored = { selectedLayerId: 'galaxy-diagnostic', selectedLayerIds: ['galaxy-diagnostic'], dirty: false,
    document: { projectId: 'project', projectName: '银河', hasImportedAsset: true,
      importedAsset: { fileName: 'source.png' }, layers: [
        ...(omitResult ? [] : [layer('galaxy-result', 'galaxy', 'galaxy-main', lockedResult)]),
        layer('galaxy-diagnostic', 'galaxy', 'galaxy-mask', true),
        layer('other-result', 'other-job', 'other-main'),
        layer('other-diagnostic', 'other-job', 'other-mask', true)
      ] } };
  const before = JSON.stringify(stored);
  let current = { selectedLayerId: 'previous' };
  let view = 'home';
  const events = [];
  const state = { workflowWorkbenchJobId: job.jobId, workflowWorkbenchAssets: [], workflowWorkbenchFeedback: '' };
  const shell = {};
  const chrome = {};
  const project = { projectSummaries: [{ projectId: 'project' }] };
  const selectionSource = readFileSync(new URL('../entry/src/main/ets/services/editor/EditorSessionService.ets', import.meta.url), 'utf8');
  const start = selectionSource.indexOf('  static updateSelectedLayer(');
  const end = selectionSource.indexOf('  static getSelectedLayerIds(', start);
  const EditorSessionService = compile('EditorSessionService', selectionSource.slice(start, end), {});
  EditorSessionService.copyDocument = structuredClone;
  EditorSessionService.copyViewport = structuredClone;
  const ProjectPageController = compile('ProjectPageController',
    methods('ProjectPageController', '  restore(', '  duplicate('), {
      EditorSessionService, GROUP_LAYER_TYPE: '图层组', ProjectLibraryController: {
        restore: () => ({ session: structuredClone(stored),
          history: history ? { snapshots: [structuredClone(stored)], cursor: 0 } : undefined,
          presentationRepaired: false })
      }
    });
  const projectController = new ProjectPageController();
  projectController.refresh = () => {};
  const pageBridge = { state: project, shell, chrome, getContext: () => ({}),
    updateSession: (next) => { current = next; },
    syncSelectedLayerDraft: (next) => events.push(['draft', next.selectedLayerId]),
    resetHistory: () => events.push(['history', 'reset']),
    replaceHistory: (_snapshots, _cursor, session) => events.push(['history', session.selectedLayerId]),
    updateHistoryState: () => {},
    requestPreview: () => events.push(['preview', current.selectedLayerId]), openFailure: () => {} };
  const Lifecycle = compile('EditorProjectLifecycleController',
    methods('EditorProjectLifecycleController', '  openProject(', '  private async repairDisplayProxy('), {
      EditorPageQuery: { layer: (session, id) => session.document.layers.find((item) => item.id === id) }
    });
  const lifecycle = new Lifecycle();
  lifecycle.repairDisplayProxy = async () => {};
  const lifecycleBridge = { chrome, project,
    restoreProject: (id, preferred) => projectController.restore(pageBridge, id, preferred),
    getSession: () => current, getView: () => view, setView: (next) => { view = next; } };
  const Home = compile('WorkflowHomePageController',
    methods('WorkflowHomePageController', '  private openProject(', '  private menu('), {
      WorkflowJobService: { loadTask: () => ({ projectId: 'project' }), formatError: (error) => error.message },
      ProjectRepositoryService: { loadProjectSnapshot: () => structuredClone(stored) },
      primaryWorkflowImageArtifact, findWorkflowOutputLayerId,
      WorkflowWorkbenchPageController: {
        close: () => { state.workflowWorkbenchJobId = ''; events.push(['close']); },
        feedback: (_state, id, message) => { if (state.workflowWorkbenchJobId === id) state.workflowWorkbenchFeedback = message; }
      }
    });
  const home = new Home();
  const homeBridge = { state, getContext: () => ({}),
    openProject: (id, preferred) => lifecycle.openProject(lifecycleBridge, id, preferred) };
  return { state, stored, before, events, current: () => current, view: () => view,
    refine: (selectedJob = job) => home.openProject(homeBridge, selectedJob),
    ordinaryOpen: () => lifecycle.openProject(lifecycleBridge, 'project'),
    explicitRestore: (id) => projectController.restore(pageBridge, 'project', id) };
}

describe('工作台继续精调定位当前任务主成片', () => {
  for (const history of [false, true]) {
    test(`存量项目选中锁定诊断图时修正目标，history=${history}`, () => {
      const state = fixture({ history });
      state.refine();
      assert.equal(state.current().selectedLayerId, 'galaxy-result');
      assert.deepEqual(Array.from(state.current().selectedLayerIds), ['galaxy-result']);
      assert.equal(state.current().document.layers.find((item) => item.id === 'galaxy-result').locked, false);
      assert.equal(state.current().document.layers.find((item) => item.id === 'galaxy-diagnostic').locked, true);
      assert.equal(state.current().dirty, false, '仅改变选中对象，不伪造编辑');
      assert.equal(state.view(), 'editor');
      assert.ok(state.events.some((event) => event[0] === 'draft' && event[1] === 'galaxy-result'));
      assert.ok(state.events.some((event) => event[0] === 'preview' && event[1] === 'galaxy-result'));
      assert.equal(JSON.stringify(state.stored), state.before, '不改写持久化项目与诊断属性');
      assert.equal(state.state.workflowWorkbenchJobId, '');
    });
  }
  test('同一项目多个任务只定位点开的任务，不选最后一张图', () => {
    const state = fixture();
    state.refine({ ...job, jobId: 'other-job', outputs: [artifact('other-main', 'hdr-result')] });
    assert.equal(state.current().selectedLayerId, 'other-result');
  });
  test('普通打开项目保留用户原有选择，不强制解锁任何图层', () => {
    const state = fixture();
    state.ordinaryOpen();
    assert.equal(state.current().selectedLayerId, 'galaxy-diagnostic');
    assert.equal(state.current().document.layers[1].locked, true);
  });
  test('用户主动锁定的成片不会被精调入口偷偷解锁', () => {
    const state = fixture({ lockedResult: true });
    state.refine();
    assert.equal(state.current().selectedLayerId, 'galaxy-result');
    assert.equal(state.current().document.layers[0].locked, true);
  });
  test('主成片未挂接时保留工作台并说明恢复动作，不打开错误图层', () => {
    const state = fixture({ omitResult: true });
    state.refine();
    assert.equal(state.current().selectedLayerId, 'previous');
    assert.equal(state.view(), 'home');
    assert.equal(state.state.workflowWorkbenchJobId, 'galaxy');
    assert.match(state.state.workflowWorkbenchFeedback, /核对并重新加入项目/);
  });
  test('恢复前目标图层消失时不替换当前会话', () => {
    const state = fixture();
    assert.equal(state.explicitRestore('deleted-result'), false);
    assert.equal(state.current().selectedLayerId, 'previous');
  });
  test('页面显式透传目标，只有打开成功后才关闭工作台', () => {
    const page = source('Index');
    assert.match(page, /openProject: \(projectId: string, preferredLayerId\?: string\): boolean =>/);
    assert.match(page, /restore\(this\.projectPageBridge\(\), projectId, preferredLayerId\)/);
    assert.doesNotMatch(source('WorkflowRunPageSection'), /if \(id === 'open-project'\) WorkflowWorkbenchPageController\.close/);
  });
});
