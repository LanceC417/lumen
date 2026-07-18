import assert from 'node:assert/strict';
import {
  alignedLineX,
  createArrowGeometry,
  measureSpacedLine,
  normalizeGeneralTextStyle
} from '../entry/src/main/ets/services/editor/GeneralLayerMath.ts';
import test, { describe } from 'node:test';

describe('general layer math', () => {
test('general layer math 模块行为保持稳定', () => {
  assert.deepEqual(normalizeGeneralTextStyle('unexpected', 'other', 99, 0.2, 88, -90, 90), {
    fontWeight: 'regular',
    alignment: 'left',
    letterSpacing: 40,
    lineHeight: 0.8,
    shadowBlur: 40,
    shadowOffsetX: -50,
    shadowOffsetY: 50
  });
  assert.equal(measureSpacedLine([10, 20, 5], 2), 39);
  assert.equal(measureSpacedLine([], 20), 0);
  assert.equal(alignedLineX('left', 100, 40, 10), 10);
  assert.equal(alignedLineX('center', 100, 40, 10), 40);
  assert.equal(alignedLineX('right', 100, 40, 10), 70);

  const arrow = createArrowGeometry(200, 80, 8);
  assert.ok(arrow.startX < arrow.endX);
  assert.equal(arrow.startY, arrow.endY);
  assert.ok(arrow.headLeftY < arrow.endY);
  assert.ok(arrow.headRightY > arrow.endY);
});
});
