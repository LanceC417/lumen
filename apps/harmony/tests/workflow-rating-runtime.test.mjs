import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import test, { describe } from 'node:test';

const code = readFileSync(new URL(
  '../entry/src/main/ets/services/workflow/WorkflowReviewController.ets', import.meta.url
), 'utf8');
const body = code.slice(code.indexOf('export class WorkflowReviewController')).replace('export class', 'class');
const Controller = new Function(`${stripTypeScriptTypes(body)}; return WorkflowReviewController;`)();

const asset = (id, rating) => ({
  assetId: id, sourceUri: `/source/${id}.jpg`, localUri: `/local/${id}.jpg`, displayName: id,
  extension: 'jpg', sizeBytes: 100, modifiedTimeSeconds: 1, pixelWidth: 100, pixelHeight: 80,
  isRaw: false, state: 'available', included: true, diagnostics: [], userRating: rating
});

describe('工作流选片星级', () => {
  test('评分限制在0至5星、再次点击清除，且不改变纳入状态或自动分析', () => {
    const source = [asset('a', 2), asset('b', undefined)];
    source[0].qualityAnalysis = { status: 'analyzed', qualityScore: 88, reasonCodes: [] };
    const five = Controller.setRating(source, 'a', 9, 'a');
    assert.equal(five.assets[0].userRating, 5);
    assert.equal(five.assets[0].included, true);
    assert.equal(five.assets[0].qualityAnalysis, source[0].qualityAnalysis);
    assert.equal(source[0].userRating, 2, '评分必须保持非破坏式状态复制');
    const cleared = Controller.setRating(five.assets, 'a', 5, 'a');
    assert.equal(cleared.assets[0].userRating, 0);
    assert.equal(cleared.referenceAssetId, 'a');
  });
});
