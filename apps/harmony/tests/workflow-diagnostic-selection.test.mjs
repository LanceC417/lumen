import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import { describe, test } from 'node:test';

const source = readFileSync(new URL(
  '../entry/src/main/ets/services/editor/EditorSessionService.ets', import.meta.url
), 'utf8');

function subject() {
  const start = source.indexOf('  static appendAssetAsLayer(');
  const end = source.indexOf('  /** 为旧版已挂接的同一输出补写来源标识', start);
  assert.ok(start >= 0 && end > start, '提取真实的素材与工作流图层追加方法');
  const runtime = stripTypeScriptTypes(`class EditorSessionService {
    ${source.slice(start, end)}
    static createAssetLayer(asset, index) {
      return { id: 'layer-' + index, name: asset.fileName, type: '图片',
        assetUri: asset.uri, visible: true, locked: false };
    }
    static copyDocument(document) { return structuredClone(document); }
    static copyViewport(viewport) { return structuredClone(viewport); }
    static copyWorkflowResult(metadata) { return structuredClone(metadata); }
    static copySelectedLayerIds(session) { return session.selectedLayerIds.slice(); }
    static cloneSession(session) { return structuredClone(session); }
    static findLayerIndex(layers, layerId) { return layers.findIndex(layer => layer.id === layerId); }
  }
  EditorSessionService;`);
  return runInNewContext(runtime, { structuredClone });
}

function session() {
  return {
    document: { hasImportedAsset: true, importedAsset: { uri: '/source.png' }, layers: [
      { id: 'source', name: '原片', type: '图片', assetUri: '/source.png', visible: true, locked: false }
    ] },
    viewport: { zoom: 1, offsetX: 0, offsetY: 0, rotation: 0 },
    selectedLayerId: 'source', selectedLayerIds: ['source'],
    activeTool: 'adjust', activePanel: 'tone', dirty: false
  };
}

const asset = (id) => ({ uri: `/${id}.png`, fileName: `${id}.png` });
const freeze = (value) => {
  if (value !== null && typeof value === 'object') {
    Object.values(value).forEach(freeze);
    Object.freeze(value);
  }
  return value;
};

describe('工作流诊断图层不能抢走精调选择', () => {
  test('执行真实追加方法：可见主结果仍成为当前可编辑图层', () => {
    const Service = subject();
    const previous = freeze(session());
    const next = Service.appendWorkflowOutputLayer(previous, asset('result'), 'job', 'result', '银河成片');
    const result = next.document.layers.at(-1);
    assert.equal(next.selectedLayerId, result.id);
    assert.deepEqual(Array.from(next.selectedLayerIds), [result.id]);
    assert.equal(result.visible, true);
    assert.equal(result.locked, false);
    assert.equal(previous.document.layers.length, 1);
    assert.equal(previous.selectedLayerId, 'source');
  });

  test('银河主结果后连续挂接缩星、天空和边界诊断，始终保留主结果选择', () => {
    const Service = subject();
    let current = Service.appendWorkflowOutputLayer(session(), asset('result'), 'job', 'result', '银河成片');
    const primaryId = current.selectedLayerId;
    for (const role of ['star-reduction-mask', 'milky-way-sky-stack', 'milky-way-sky-boundary-mask']) {
      const previous = freeze(current);
      const before = JSON.stringify(previous);
      current = Service.appendWorkflowOutputLayer(previous, asset(role), 'job', role, role, undefined, false);
      assert.equal(current.selectedLayerId, primaryId);
      assert.deepEqual(Array.from(current.selectedLayerIds), [primaryId]);
      assert.equal(JSON.stringify(previous), before, '不得修改输入会话');
      const diagnostic = current.document.layers.at(-1);
      assert.equal(diagnostic.type, '工作流诊断');
      assert.equal(diagnostic.visible, false);
      assert.equal(diagnostic.locked, true);
      assert.equal(diagnostic.sourceWorkflowJobId, 'job');
      assert.equal(diagnostic.sourceArtifactId, role);
    }
  });

  test('保留多选和原有锁定状态，返回独立选择数组', () => {
    const Service = subject();
    const previous = session();
    previous.document.layers.push({ id: 'user-locked', visible: true, locked: true });
    previous.selectedLayerId = 'user-locked';
    previous.selectedLayerIds = ['source', 'user-locked'];
    freeze(previous);
    const next = Service.appendWorkflowOutputLayer(previous, asset('mask'), 'job', 'mask', '诊断', undefined, false);
    assert.equal(next.selectedLayerId, 'user-locked');
    assert.deepEqual(Array.from(next.selectedLayerIds), ['source', 'user-locked']);
    assert.notEqual(next.selectedLayerIds, previous.selectedLayerIds);
    assert.equal(next.document.layers[1].locked, true, '交付诊断不能顺便解锁用户图层');
    next.selectedLayerIds.push('another');
    assert.deepEqual(previous.selectedLayerIds, ['source', 'user-locked']);
  });

  test('未选中任何图层时诊断追加也不创造当前选择', () => {
    const Service = subject();
    const previous = session();
    previous.selectedLayerId = '';
    previous.selectedLayerIds = [];
    const next = Service.appendWorkflowOutputLayer(freeze(previous), asset('mask'), 'job', 'mask', '诊断', undefined, false);
    assert.equal(next.selectedLayerId, '');
    assert.equal(next.selectedLayerIds.length, 0);
  });

  test('同一诊断重复交付幂等且不会改变选择', () => {
    const Service = subject();
    const first = Service.appendWorkflowOutputLayer(session(), asset('mask'), 'job', 'mask', '诊断', undefined, false);
    const before = JSON.stringify(first);
    const second = Service.appendWorkflowOutputLayer(freeze(first), asset('mask'), 'job', 'mask', '诊断', undefined, false);
    assert.equal(second.document.layers.length, 2);
    assert.equal(JSON.stringify(second), before);
    assert.equal(second.selectedLayerId, 'source');
  });

  test('锁定检查仍生效且调整面板明确解释不能拖动的原因', () => {
    const panel = readFileSync(new URL(
      '../entry/src/main/ets/components/LumenEditorAdjustmentPanel.ets', import.meta.url
    ), 'utf8');
    assert.match(panel, /if \(this\.locked\)\s*\{\s*Text\(lumenText\('当前图层已锁定，请在「图层」中选择可编辑图层或解锁。', this\.language\)\)/);
    assert.match(panel, /Slider\(\{ value: this\.displayedSliderValue[\s\S]{0,180}\.enabled\(!this\.locked\)/);
  });
});
