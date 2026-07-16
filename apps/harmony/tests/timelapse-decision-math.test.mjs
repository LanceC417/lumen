import assert from 'node:assert/strict';
import { resolveTimelapseFrameInclusion } from
  '../entry/src/main/ets/services/workflow/TimelapseDecisionMath.ts';

const decisions = [
  { assetId: 'blurred', included: true },
  { assetId: 'flash', included: false }
];
assert.equal(resolveTimelapseFrameInclusion('blurred', false, decisions), true);
assert.equal(resolveTimelapseFrameInclusion('flash', true, decisions), false);
assert.equal(resolveTimelapseFrameInclusion('untouched', false, decisions), false);
assert.equal(resolveTimelapseFrameInclusion('untouched', true, undefined), true);

console.log('Timelapse decision math: PASS');
