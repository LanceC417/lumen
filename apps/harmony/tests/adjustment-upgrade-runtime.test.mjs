import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { describe, test } from 'node:test';
import * as colors from '../entry/src/main/ets/services/render/AdjustmentColorMath.ts';
import * as tone from '../entry/src/main/ets/services/render/PhotographicToneMath.ts';
import * as curves from '../entry/src/main/ets/services/render/PhotographicCurveMath.ts';
import * as spatial from '../entry/src/main/ets/services/render/AdjustmentSpatialMath.ts';
import * as tile from '../entry/src/main/ets/services/render/AdjustmentTileMath.ts';
import * as landscape from '../entry/src/main/ets/services/render/LandscapeEffectMath.ts';
import * as layout from '../entry/src/main/ets/services/editor/LayerLayoutMath.ts';
import * as structure from '../entry/src/main/ets/services/editor/LayerStructureMath.ts';
import { copyLayerMaskGradientEdit } from '../entry/src/main/ets/models/LayerMaskGradientEditMath.ts';
import {
  copyDocumentColorPipeline,
  isValidDocumentColorPipeline
} from '../entry/src/main/ets/models/DocumentColorPipeline.ts';
import { LUMEN_EDITOR_TRANSLATIONS } from '../entry/src/main/ets/constants/LumenEditorTranslations.ts';

const read = path => readFileSync(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');
function production(path, name, dependencies = {}) {
  const body = read(path).replace(/^import[\s\S]*?;\n/gm, '').replace(/export /g, '');
  return new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(body)}\nreturn ${name};`)(...Object.values(dependencies));
}
const Pipeline = production('services/render/AdjustmentPipelineService.ets', 'AdjustmentPipelineService', {
  ...colors, ...tone, ...curves, ...spatial, ...tile, ...landscape,
  CubeLutRenderService: { isEnabled: () => false }
});
const Editor = production('services/editor/EditorSessionService.ets', 'EditorSessionService', {
  ...layout, ...structure, AdjustmentPipelineService: Pipeline,
  CubeLutRepositoryService: { copyLayerSettings: structuredClone }, copyDocumentColorPipeline,
  copyLayerMaskGradientEdit
});
const Query = production('pages/EditorPageQuery.ets', 'EditorPageQuery', { ...structure, EditorSessionService: Editor });
const History = production('services/editor/EditorHistoryController.ets', 'EditorHistoryController', { EditorSessionService: Editor });

function fixture(versions = [2, 1, 1]) {
  const asset = { source: '文件', uri: '/original.jpg', fileName: '原片.jpg', extension: 'jpg', isRawCandidate: false,
    sizeText: '1 KB', sizeBytes: 1024, modifiedTimeText: '', isOriginalPhoto: true, pixelWidth: 320, pixelHeight: 240 };
  let session = Editor.createSessionFromAsset(asset);
  session = Editor.appendAssetAsLayer(session, { ...asset, uri: '/second.jpg', fileName: '第二张.jpg' });
  session.document.projectId = 'explicit-upgrade';
  session.selectedLayerId = session.document.layers[0].id;
  session.selectedLayerIds = [session.selectedLayerId];
  const layer = session.document.layers[0];
  layer.adjustments = Pipeline.defaultAdjustments(versions[0], versions[1], versions[2]);
  layer.adjustments.contrast = 30; layer.adjustments.texture = 55; layer.adjustments.noiseReduction = 45;
  layer.adjustments.hsl.blue.hue = 25; layer.adjustments.hsl.blue.luminance = 18;
  layer.adjustments.rgbCurves.red = [{ input: 0, output: 0 }, { input: 0.5, output: 0.7 }, { input: 1, output: 1 }];
  if (versions[0] === 1) layer.adjustments.toneCurve = [{ input: 0, output: 0 }, { input: 0.25, output: 0.7 },
    { input: 0.5, output: 0.5 }, { input: 1, output: 1 }];
  layer.geometry = { rotationDegrees: 2 };
  session.document.layers[1].adjustments = Pipeline.defaultAdjustments(1, 1, 1);
  const history = new History(50); history.reset(session);
  const calls = { updates: [], timers: [], previews: 0 };
  const Page = production('pages/EditorAdjustmentPageController.ets', 'EditorAdjustmentPageController', {
    ...curves, EditorSessionService: Editor, EditorPageQuery: Query,
    setTimeout: callback => { calls.timers.push(callback); }
  });
  const bridge = {
    chrome: { editorAdjustmentUiNonce: 0 }, getSession: () => session,
    updateSession(next, recordHistory) { calls.updates.push(recordHistory); session = next; },
    pushHistory() { history.push(session); }, requestFinalPreview() { calls.previews++; }
  };
  return { page: new Page(), bridge, history, calls, get session() { return session; }, set session(next) { session = next; } };
}

// 实际项目仓储执行完整校验、规范化、原子写入与 loadProject；只用内存替换 FileIO/最近打开索引。
function memoryRepository() {
  const files = new Map(), directories = new Set(), handles = new Map(); let fd = 1;
  const fileIo = {
    OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
    accessSync(path) { return files.has(path) || directories.has(path); },
    mkdirSync(path) { directories.add(path); },
    readTextSync(path) { if (!files.has(path)) throw new Error('missing fixture'); return files.get(path); },
    openSync(path) { files.set(path, ''); const file = { fd: fd++ }; handles.set(file.fd, path); return file; },
    writeSync(handle, bytes) { files.set(handles.get(handle), new TextDecoder().decode(bytes)); return bytes.byteLength; },
    fsyncSync() {}, closeSync(file) { handles.delete(file.fd); },
    moveFileSync(from, to) { files.set(to, files.get(from)); files.delete(from); },
    unlinkSync(path) { files.delete(path); }
  };
  const Repository = production('services/project/ProjectRepositoryService.ets', 'ProjectRepositoryService', {
    ...structure, fileIo, EditorSessionService: Editor, AdjustmentPipelineService: Pipeline,
    isValidDocumentColorPipeline,
    LUMEN_PROJECT_FILE_KIND: 'lumen-project', LUMEN_PROJECT_SCHEMA_VERSION: 1,
    util: { TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value); } } },
    ProjectRecencyRepositoryService: { load: () => [], resolve: (_entries, _id, fallback) => fallback, set() {}, touch() {} }
  });
  return { Repository, files, handles, context: { filesDir: '/memory' } };
}

const versionTriple = session => {
  const a = Editor.getLayerAdjustments(session, session.selectedLayerId);
  return [a.toneModelVersion, a.spatialModelVersion, a.hslModelVersion];
};

describe('旧项目显式使用新版调整：真实控制器/历史/项目仓储', () => {
  test('任一旧处理方式均可选择更新三项，恰好一次历史；全新设置不重复提交', () => {
    for (const toneVersion of [1, 2]) for (const spatialVersion of [1, 2]) for (const hslVersion of [1, 2]) {
      const f = fixture([toneVersion, spatialVersion, hslVersion]);
      const untouched = f.session;
      const original = JSON.stringify(f.session);
      const other = structuredClone(f.session.document.layers[1]);
      const selected = Editor.getLayerAdjustments(f.session, f.session.selectedLayerId);
      const needsUpgrade = toneVersion !== 2 || spatialVersion !== 2 || hslVersion !== 2;
      assert.equal(f.page.hasLegacyAdjustments(f.bridge), needsUpgrade);
      assert.equal(JSON.stringify(f.session), original, '入口状态查询不得迁移旧项目');
      f.page.upgradeToneModel(f.bridge);
      assert.equal(JSON.stringify(untouched), original, '显式升级也不能修改旧会话引用');
      assert.deepEqual(versionTriple(f.session), [2, 2, 2]);
      assert.equal(f.history.length(), needsUpgrade ? 2 : 1);
      assert.deepEqual(f.calls.updates, needsUpgrade ? [false] : []);
      if (needsUpgrade) {
        assert.deepEqual(f.session.document.layers[1], other, '其他图层不能一起升级');
        const a = f.session.document.layers[0].adjustments;
        assert.equal(a.texture, selected.texture); assert.equal(a.noiseReduction, selected.noiseReduction);
        assert.deepEqual(a.hsl, selected.hsl); assert.deepEqual(a.rgbCurves, selected.rgbCurves);
        if (toneVersion === 2) assert.deepEqual(a.toneCurve, selected.toneCurve);
        assert.match(f.bridge.chrome.editorStatusMessage, /当前图层.*可撤销/);
        assert.equal(f.bridge.chrome.editorAdjustmentUiNonce, 1);
      }
      f.page.upgradeToneModel(f.bridge);
      assert.equal(f.history.length(), needsUpgrade ? 2 : 1);
      f.calls.timers.forEach(callback => callback());
      assert.equal(f.calls.previews, needsUpgrade ? 1 : 0);
    }
  });

  test('一次真实Undo完整恢复旧参数/三版本，再Redo恢复新版；缺失版本和扁平旧图层也可更新', () => {
    for (const kind of ['old-tone2', 'missing-versions', 'flat-legacy']) {
      const f = fixture([2, 1, 1]);
      const layer = f.session.document.layers[0];
      if (kind === 'missing-versions') {
        delete layer.adjustments.spatialModelVersion; delete layer.adjustments.hslModelVersion;
      }
      if (kind === 'flat-legacy') { layer.adjustments = undefined; layer.contrast = 35; layer.saturation = -12; }
      f.history.reset(f.session);
      const old = Editor.cloneSession(f.session);
      const oldRecipe = Editor.getLayerAdjustments(old, old.selectedLayerId);
      assert.equal(f.page.hasLegacyAdjustments(f.bridge), true);
      f.page.upgradeToneModel(f.bridge);
      assert.deepEqual(versionTriple(f.session), [2, 2, 2]);
      f.session = f.history.undo().session;
      assert.deepEqual(f.session, old);
      assert.deepEqual(Editor.getLayerAdjustments(f.session, f.session.selectedLayerId), oldRecipe);
      assert.equal(f.page.hasLegacyAdjustments(f.bridge), true);
      f.session = f.history.redo().session;
      assert.deepEqual(versionTriple(f.session), [2, 2, 2]);
      assert.equal(f.page.hasLegacyAdjustments(f.bridge), false);
    }
  });

  test('真实项目保存/重开保持用户选择；未点入口及撤销后保存仍保留旧处理', () => {
    const f = fixture([2, 1, 1]);
    const storage = memoryRepository();
    // 几何不是本测试目标，使用生产可校验的未设几何状态。
    f.session.document.layers[0].geometry = undefined;
    storage.Repository.saveProject(storage.context, f.session);
    const path = '/memory/lumen-projects/explicit-upgrade.lumen.json';
    const originalFile = storage.files.get(path);
    f.session = storage.Repository.loadProject(storage.context, 'explicit-upgrade');
    assert.ok(f.session);
    assert.deepEqual(versionTriple(f.session), [2, 1, 1]);
    assert.equal(storage.files.get(path), originalFile, '只打开项目不得重写用户内容');
    f.history.reset(f.session);
    f.page.upgradeToneModel(f.bridge);
    storage.Repository.saveProject(storage.context, f.session);
    const saved = JSON.parse(storage.files.get(path));
    assert.deepEqual(versionTriple(saved.session), [2, 2, 2]);
    assert.deepEqual(versionTriple(storage.Repository.loadProject(storage.context, 'explicit-upgrade')), [2, 2, 2]);
    f.session = f.history.undo().session;
    storage.Repository.saveProject(storage.context, f.session);
    assert.deepEqual(versionTriple(storage.Repository.loadProject(storage.context, 'explicit-upgrade')), [2, 1, 1]);
    assert.equal(storage.handles.size, 0);
  });

  test('直接锁定/祖先锁定/无选中图层均不能写参数或插入历史', () => {
    for (const kind of ['self', 'ancestor', 'none', 'missing']) {
      const f = fixture();
      if (kind === 'self') f.session.document.layers[0].locked = true;
      if (kind === 'ancestor') {
        const parent = f.session.document.layers[1]; parent.locked = true;
        f.session.document.layers[0].parentGroupId = parent.id;
      }
      if (kind === 'none') f.session.selectedLayerId = '';
      if (kind === 'missing') f.session.selectedLayerId = 'not-a-layer';
      const before = JSON.stringify(f.session);
      f.page.upgradeToneModel(f.bridge);
      assert.equal(JSON.stringify(f.session), before);
      assert.equal(f.history.length(), 1); assert.equal(f.calls.updates.length, 0);
      assert.equal(f.calls.timers.length, 0);
    }
  });

  test('入口在光线/色彩/细节公共区域，44px锁定保护，中英文明确外观变化且无工程版本名', () => {
    const panel = read('components/LumenEditorAdjustmentPanel.ets');
    const builder = panel.slice(panel.indexOf('  private adjustmentUpgrade()'), panel.indexOf('  private toneControls()'));
    assert.match(builder, /使用新版调整.*\.height\(44\)/);
    assert.match(builder, /可能改变外观；仅作用于当前图层，可撤销/);
    assert.match(builder, /\.enabled\(!this\.locked\)/);
    assert.match(builder, /\.onClick\(\(\) => this\.onUpgradeToneModel\(\)\)/);
    assert.match(panel, /if \(this\.hasLegacyAdjustments && !this\.basicOnly\) this\.adjustmentUpgrade\(\)/);
    assert.doesNotMatch(builder, /ModelVersion|引擎|v[12]/);
    const index = read('pages/Index.ets');
    assert.match(index, /hasLegacyAdjustments: this\.editorAdjustmentPageController\.hasLegacyAdjustments/);
    assert.match(index, /onUpgradeToneModel: \(\) => this\.editorAdjustmentPageController\.upgradeToneModel/);
    for (const match of builder.matchAll(/lumenText\('([^']+)'/g)) assert.ok(LUMEN_EDITOR_TRANSLATIONS[match[1]]);
    assert.match(LUMEN_EDITOR_TRANSLATIONS['当前照片保留原有调整效果。使用新版光线、色彩与细节处理可能改变外观；仅作用于当前图层，可撤销。'], /may change.*current layer.*undone/);
  });
});
