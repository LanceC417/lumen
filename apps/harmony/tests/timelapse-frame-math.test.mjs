import assert from 'node:assert/strict';
import {
  resolveEvenVideoSize,
  sortTimelapseFrames
} from '../entry/src/main/ets/services/workflow/TimelapseFrameMath.ts';
import test, { describe } from 'node:test';

describe('timelapse frame math', () => {
test('timelapse frame math 模块行为保持稳定', () => {
  const frames = [
    { uri: '/frames/10.png', displayName: 'frame10.png', originalIndex: 0 },
    { uri: '/frames/2.png', displayName: 'frame2.png', originalIndex: 1 },
    { uri: '/frames/1.png', displayName: 'frame1.png', originalIndex: 2 }
  ];
  assert.deepEqual(
    sortTimelapseFrames(frames, 'FILE_NAME').map((frame) => frame.displayName),
    ['frame1.png', 'frame2.png', 'frame10.png']
  );
  assert.deepEqual(frames.map((frame) => frame.displayName), ['frame10.png', 'frame2.png', 'frame1.png']);

  const sequenced = [
    { uri: 'c', displayName: 'c', sequence: 3, originalIndex: 0 },
    { uri: 'a', displayName: 'a', sequence: 1, originalIndex: 1 },
    { uri: 'b', displayName: 'b', sequence: 2, originalIndex: 2 }
  ];
  assert.deepEqual(sortTimelapseFrames(sequenced, 'AUTO').map((frame) => frame.uri), ['a', 'b', 'c']);
  assert.throws(
    () => sortTimelapseFrames([
      { uri: 'a', displayName: 'a', sequence: 1, originalIndex: 0 },
      { uri: 'b', displayName: 'b', sequence: 1, originalIndex: 1 }
    ], 'SEQUENCE'),
    /unique/
  );
  assert.throws(
    () => sortTimelapseFrames([
      { uri: 'a', displayName: 'a', originalIndex: 0 },
      { uri: 'b', displayName: 'b', originalIndex: 1 }
    ], 'CAPTURE_TIME'),
    /capture timestamp/
  );

  assert.deepEqual(resolveEvenVideoSize({ width: 4033, height: 3025 }), { width: 4032, height: 3024 });
  assert.deepEqual(
    resolveEvenVideoSize({ width: 4032, height: 3024 }, { width: 1920, height: 1080 }),
    { width: 1920, height: 1080 }
  );
  assert.throws(() => resolveEvenVideoSize({ width: 20_000, height: 100 }), /bounded/);
});
});
