import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import {
  bestWorkflowReviewReferenceId,
  nextWorkflowMilkyWayRole,
  workflowReviewCanStart,
  workflowReviewIncludedIds,
  workflowReviewQualityLabel,
  workflowReviewRecommendedGroupDecision
} from '../entry/src/main/ets/services/workflow/WorkflowReviewMath.ts';

function asset(id, overrides = {}) {
  return {
    assetId: id,
    displayName: `${id}.DNG`,
    state: 'available',
    included: true,
    qualityAnalysis: {
      status: 'analyzed', qualityScore: id === 'b' ? 90 : 60, sharpness: 0.8,
      noiseLevel: 0.1, shadowClippingRatio: 0.01, highlightClippingRatio: 0.02
    },
    ...overrides
  };
}

describe('workflow review math', () => {
test('审阅只收集可用且被保留的素材', () => {
  assert.deepEqual(workflowReviewIncludedIds([
    asset('a'), asset('b', { included: false }), asset('c', { state: 'missing' })
  ]), ['a']);
});

test('推荐组同时决定参与素材和最高质量参考帧', () => {
  const assets = [
    asset('a', { groupingRecommendation: { groupId: 'g1', groupNumber: 1 } }),
    asset('b', { groupingRecommendation: { groupId: 'g1', groupNumber: 1 } }),
    asset('c', { groupingRecommendation: { groupId: 'g2', groupNumber: 2 } })
  ];
  assert.deepEqual(workflowReviewRecommendedGroupDecision(assets, 'g1'), {
    includedIds: ['a', 'b'], referenceAssetId: 'b'
  });
  assert.equal(bestWorkflowReviewReferenceId(assets, ['a', 'b']), 'b');
});

test('质量说明保留可解释评分和风险原因', () => {
  const label = workflowReviewQualityLabel(asset('a', {
    qualityAnalysis: {
      status: 'analyzed', qualityScore: 71, sharpness: 0.63, noiseLevel: 0.2,
      shadowClippingRatio: 0.1, highlightClippingRatio: 0.05,
      reasonCodes: ['low-sharpness', 'highlight-clipping']
    }
  }));
  assert.match(label, /评分 71/);
  assert.match(label, /清晰度偏低、存在剪切/);
});

test('银河审阅要求天地素材齐全且参考帧为天地角色', () => {
  const assets = [asset('sky', { milkyWayRole: 'sky' }), asset('ground', { milkyWayRole: 'ground' })];
  assert.equal(workflowReviewCanStart(assets, 'sky', 2, 8, true), false);
  assets[0].milkyWayRole = 'both';
  assert.equal(workflowReviewCanStart(assets, 'sky', 2, 8, true), true);
  assert.equal(nextWorkflowMilkyWayRole('sky'), 'ground');
  assert.equal(nextWorkflowMilkyWayRole('ground'), 'both');
});
});
