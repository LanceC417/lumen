import assert from 'node:assert/strict';
import { resolveTimelapseFrameInclusion } from
  '../entry/src/main/ets/services/workflow/TimelapseDecisionMath.ts';
import test, { describe } from 'node:test';

describe('timelapse decision math', () => {
test('timelapse decision math 模块行为保持稳定', () => {
  const decisions = [
    { assetId: 'blurred', included: true },
    { assetId: 'flash', included: false }
  ];
  assert.equal(resolveTimelapseFrameInclusion('blurred', false, decisions), true);
  assert.equal(resolveTimelapseFrameInclusion('flash', true, decisions), false);
  assert.equal(resolveTimelapseFrameInclusion('untouched', false, decisions), false);
  assert.equal(resolveTimelapseFrameInclusion('untouched', true, undefined), true);
});
});
