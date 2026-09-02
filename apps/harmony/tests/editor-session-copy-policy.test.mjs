import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';

const source = readFileSync(new URL(
  '../entry/src/main/ets/services/editor/EditorSessionService.ets', import.meta.url
), 'utf8');
const parameterSyncSource = readFileSync(new URL(
  '../entry/src/main/ets/services/editor/LayerParameterSyncService.ets', import.meta.url
), 'utf8');
const projectHistorySource = readFileSync(new URL(
  '../entry/src/main/ets/services/project/ProjectHistoryRepositoryService.ets', import.meta.url
), 'utf8');

function methodBody(startMarker, endMarker) {
  const start = source.indexOf(startMarker);
  const end = source.indexOf(endMarker, start + startMarker.length);
  assert.notEqual(start, -1, `缺少方法起点：${startMarker}`);
  assert.notEqual(end, -1, `缺少方法终点：${endMarker}`);
  return source.substring(start, end);
}

describe('编辑会话复制与尺寸完整性', () => {
  test('cloneSession 使用显式深复制而不是 JSON 往返', () => {
    const body = methodBody('static cloneSession(', 'static normalizeCanvasLayout(');
    assert.doesNotMatch(body, /JSON\.parse|JSON\.stringify/);
    assert.match(body, /copyImportedAsset/);
    assert.match(body, /copyLayer/);
    assert.match(body, /copyViewport/);
    assert.match(body, /copySelectedLayerIds/);
  });

  test('项目工作域只通过领域 helper 复制，新增字段不能在会话服务静默漏拷', () => {
    const body = methodBody('private static copyDocument(', 'private static copyParameterSyncSelection(');
    assert.match(body, /copyDocumentColorPipeline\(document\.colorPipeline\)/);
    assert.doesNotMatch(body, /sampleType:\s*document\.colorPipeline\.sampleType/);
  });

  test('RAW 替换不能留下零尺寸文档', () => {
    const body = methodBody('static upsertRawDevelopmentLayer(', '// 新建透明像素图层');
    assert.match(body, /source\.asset\.pixelWidth === undefined \|\| source\.asset\.pixelWidth <= 0/);
    assert.match(body, /source\.asset\.pixelHeight === undefined \|\| source\.asset\.pixelHeight <= 0/);
    assert.match(body, /不能创建零尺寸项目/);
  });

  test('同组参数同步复用显式会话复制，不能退回 JSON 深拷贝', () => {
    assert.match(parameterSyncSource, /EditorSessionService\.cloneSession\(session\)/);
    assert.doesNotMatch(
      parameterSyncSource,
      /JSON\.parse\(JSON\.stringify\(session\)\)/,
      '参数同步不能用 JSON 往返复制完整编辑会话'
    );
  });

  test('项目历史仓储逐份复制会话，不使用 JSON 往返伪造深拷贝', () => {
    assert.match(projectHistorySource, /EditorSessionService\.cloneSession\(snapshots\[index\]\)/);
    assert.match(projectHistorySource, /EditorSessionService\.cloneSession\(parsed\.snapshots\[index\]\)/);
    assert.doesNotMatch(
      projectHistorySource,
      /JSON\.parse\(JSON\.stringify\((snapshots|parsed\.snapshots)/,
      '撤销历史不能再用 JSON 往返复制完整编辑会话'
    );
  });
});
