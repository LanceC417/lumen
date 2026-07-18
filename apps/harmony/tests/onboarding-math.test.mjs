import assert from 'node:assert/strict';
import {
  isValidOnboardingRecord,
  normalizeCompletedOnboardingVersion,
  shouldPresentOnboarding
} from '../entry/src/main/ets/services/onboarding/OnboardingMath.ts';
import test, { describe } from 'node:test';

describe('onboarding math', () => {
test('onboarding math 模块行为保持稳定', () => {
  assert.equal(normalizeCompletedOnboardingVersion(undefined), 0);
  assert.equal(normalizeCompletedOnboardingVersion(-1), 0);
  assert.equal(normalizeCompletedOnboardingVersion(2.9), 2);
  assert.equal(shouldPresentOnboarding(undefined, 2), true);
  assert.equal(shouldPresentOnboarding(1, 2), true);
  assert.equal(shouldPresentOnboarding(2, 2), false);
  assert.equal(shouldPresentOnboarding(3, 2), false);
  assert.equal(isValidOnboardingRecord({ completedVersion: 2, completedAt: '2026-07-15T00:00:00.000Z' }), true);
  assert.equal(isValidOnboardingRecord({ completedVersion: 1.5, completedAt: '' }), false);
});
});
