import assert from 'node:assert/strict';
import { describe, test } from 'node:test';
import {
  M4_DEFAULT_ENABLEMENT_REVIEW_VERSION,
  evaluateM4DefaultEnablement
} from '../entry/src/main/ets/models/M4DefaultEnablementMath.ts';
import { M4_NEW_PROJECT_F16_DEFAULT_ENABLED } from
  '../entry/src/main/ets/models/DocumentColorMigrationMath.ts';

function complete(overrides = {}) {
  return {
    gitCommit: 'a'.repeat(40), targetDeviceModel: 'MatePad Pro fixture',
    f16CanvasPassed: true, rec2020ConversionPassed: true,
    exifOrientationsPassed: [1, 3, 6, 8], geometry32MpPassed: true,
    identity50MpPassed: true, cachePassed: true, cancellationPassed: true,
    peakMemoryMeasured: true, energyMeasured: true, hilogSha256: 'b'.repeat(64),
    sampleCategoriesPassed: ['COLORCHECKER', 'SUNSET', 'BLUE_SKY', 'NEON', 'SNOW',
      'GLOW_BLOOM', 'TRANSPARENT_EDGE'],
    historicalProjectCount: 1, blockingDifferenceCount: 0, ...overrides
  };
}

describe('M4 default enablement evidence gate', () => {
  test('complete device, EXIF, sample and history evidence only makes the build eligible for review', () => {
    const review = evaluateM4DefaultEnablement(complete());
    assert.equal(review.version, M4_DEFAULT_ENABLEMENT_REVIEW_VERSION);
    assert.equal(review.eligibleForProductReview, true);
    assert.deepEqual(review.blockers, []);
    assert.equal(M4_NEW_PROJECT_F16_DEFAULT_ENABLED, false,
      'automated evidence must not silently make new projects F16');
  });

  test('missing one EXIF direction, device metric, sample class or history comparison blocks review', () => {
    const review = evaluateM4DefaultEnablement(complete({
      exifOrientationsPassed: [1, 3, 6], energyMeasured: false,
      sampleCategoriesPassed: ['COLORCHECKER'], historicalProjectCount: 0,
      blockingDifferenceCount: 1
    }));
    assert.equal(review.eligibleForProductReview, false);
    assert.ok(review.blockers.some(value => value.includes('EXIF 8')));
    assert.ok(review.blockers.some(value => value.includes('能耗')));
    assert.ok(review.blockers.some(value => value.includes('SUNSET')));
    assert.ok(review.blockers.some(value => value.includes('历史项目')));
    assert.ok(review.blockers.some(value => value.includes('阻断差异')));
  });

  test('blank device identity and non-reproducible log fingerprints fail closed', () => {
    const review = evaluateM4DefaultEnablement(complete({
      gitCommit: 'working-tree', targetDeviceModel: '', hilogSha256: ''
    }));
    assert.equal(review.eligibleForProductReview, false);
    assert.equal(review.blockers.length, 3);
  });
});
