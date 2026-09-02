import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';
import {
  LENS_PROFILE_APPLICATION_VERSION,
  LENS_PROFILE_SCHEMA_VERSION,
  applyLensProfileToGeometry,
  assessLensDataLicense,
  createLensProfileBundleManifest,
  buildLensProfileIndex,
  buildLensProfilePickerModel,
  interpolateLensProfiles,
  matchLensProfiles,
  normalizeLensIdentifier,
  validateLensProfile
} from '../entry/src/main/ets/services/render/LensProfileMath.ts';

function profile(overrides = {}) {
  return {
    id: 'canon-rf24-70-24mm', familyId: 'canon-rf24-70', schemaVersion: 1,
    dataVersion: '2026.09.02', make: 'Canon', model: 'EOS R5', lensModel: 'RF 24-70mm F2.8 L IS USM',
    mount: 'RF', sensorCropFactor: 1, focalLengthMm: { min: 24, max: 70 },
    apertureFNumber: { min: 2.8, max: 22 }, focusDistanceM: { min: 0.38, max: 1000 },
    calibrationFocalLengthMm: 24, calibrationApertureFNumber: 2.8,
    coefficients: {
      distortion: { k1: 0.12, k2: -0.04, k3: 0.01, p1: 0.002, p2: -0.001 },
      chromatic: { redScale: 1.0008, blueScale: 0.9992 }, vignette: { amount: 0.22, falloff: 2.4 }
    },
    calibrationMethod: 'checkerboard + star field', evidenceIds: ['grid-24mm'], verifiedCommit: 'a'.repeat(40),
    source: { kind: 'FACTORY_CALIBRATION', identifier: 'internal-calibration-2026', licenseId: 'INTERNAL',
      metadataFingerprint: 'b'.repeat(64), attribution: 'Lumen calibration lab' }, ...overrides
  };
}

describe('L1-L3 lens profile contracts', () => {
  test('schema validates coefficients, ranges, provenance and rejects malformed records', () => {
    assert.deepEqual(validateLensProfile(profile()), []);
    assert.equal(normalizeLensIdentifier('Canon / EOS R5 — RF 24-70mm'), 'canoneosr5rf2470mm');
    assert.throws(() => buildLensProfileIndex([profile(), profile()]), /ID 重复/);
    assert.throws(() => buildLensProfileIndex([profile({ coefficients: undefined })]), /校正系数缺失/);
  });

  test('EXIF matching is deterministic, exact IDs may apply, ambiguity and camera correction fail closed', () => {
    const second = profile({ id: 'canon-rf24-70-50mm', calibrationFocalLengthMm: 50,
      coefficients: { ...profile().coefficients, distortion: { k1: 0.2, k2: -0.08, k3: 0.02, p1: 0.003, p2: -0.002 } } });
    const exact = matchLensProfiles([profile(), second], { profileId: profile().id });
    assert.equal(exact.status, 'MATCHED');
    assert.equal(exact.autoApply, true);
    const ambiguous = matchLensProfiles([profile(), second], {
      make: 'Canon', model: 'EOS R5', lensModel: 'RF 24-70mm F2.8 L IS USM', mount: 'RF', focalLengthMm: 40, apertureFNumber: 4
    });
    assert.equal(ambiguous.status, 'AMBIGUOUS');
    assert.equal(ambiguous.autoApply, false);
    assert.equal(matchLensProfiles([profile()], { make: 'Nikon', model: 'Z8' }).status, 'NO_MATCH');
    assert.equal(matchLensProfiles([profile()], { make: 'Canon', inCameraCorrectionApplied: true }).status,
      'BLOCKED_IN_CAMERA_CORRECTED');
    assert.equal(matchLensProfiles([profile()], {}).status, 'NO_MATCH');
  });

  test('interpolation stays inside one family and never extrapolates or crosses mount', () => {
    const left = profile();
    const right = profile({ id: 'canon-rf24-70-70mm', calibrationFocalLengthMm: 70,
      coefficients: { ...left.coefficients, distortion: { k1: 0.32, k2: -0.14, k3: 0.04, p1: 0.006, p2: -0.004 } } });
    const resolved = interpolateLensProfiles(left, right, 47, 4, 1);
    assert.equal(resolved.familyId, left.familyId);
    assert.equal(resolved.coefficients.distortion.k1, 0.22);
    assert.equal(resolved.provenance.applicationVersion, LENS_PROFILE_APPLICATION_VERSION);
    assert.deepEqual(resolved.interpolatedFrom, [left.id, right.id]);
    assert.throws(() => interpolateLensProfiles(left, right, 80, 4, 1), /禁止超出/);
    assert.throws(() => interpolateLensProfiles(left, { ...right, mount: 'EF' }, 47, 4, 1), /同一档案族/);
  });

  test('picker and non-destructive application preserve resolved coefficients and reopen identity', () => {
    const match = matchLensProfiles([profile()], { make: 'Canon', model: 'EOS R5', lensModel: profile().lensModel,
      mount: 'RF', focalLengthMm: 35, apertureFNumber: 4 });
    const picker = buildLensProfilePickerModel(match);
    assert.equal(picker.canApply, true);
    const resolved = interpolateLensProfiles(profile(), profile({ id: 'canon-rf24-70-70mm', calibrationFocalLengthMm: 70 }), 35, 4, 1);
    const base = { rotationDegrees: 2, crop: { left: 0.1 } };
    const applied = applyLensProfileToGeometry(base, resolved);
    assert.equal(base.lens, undefined);
    assert.equal(applied.lensProfile.profileId, resolved.provenance.profileId);
    assert.deepEqual(JSON.parse(JSON.stringify(applied)), applied);
  });

  test('production persistence and sync copy the profile provenance instead of dropping it', () => {
    const sessionService = readFileSync(new URL(
      '../entry/src/main/ets/services/editor/EditorSessionService.ets', import.meta.url
    ), 'utf8');
    const syncService = readFileSync(new URL(
      '../entry/src/main/ets/services/editor/LayerParameterSyncService.ets', import.meta.url
    ), 'utf8');
    const repository = readFileSync(new URL(
      '../entry/src/main/ets/services/project/ProjectRepositoryService.ets', import.meta.url
    ), 'utf8');
    assert.match(sessionService, /lensProfile: geometry\.lensProfile/);
    assert.match(syncService, /nextGeometry\.lensProfile = sourceGeometry\?\.lensProfile/);
    assert.match(repository, /isValidLensProfileProvenance/);
  });

  test('L2 blocks unreviewed Lensfun-style share-alike data and only approved data can produce a bundle manifest', () => {
    const blocked = assessLensDataLicense({ licenseId: 'CC-BY-SA-3.0', sourceIdentifier: 'lensfun',
      licenseUrl: 'https://example.invalid/lensfun', attribution: 'Lensfun', redistributionAllowed: true,
      derivativeDatabaseAllowed: true, shareAlikeRequired: true, reviewedBy: '', reviewCommit: '' });
    assert.equal(blocked.approvedForClosedAppBundle, false);
    assert.ok(blocked.blockers.some(value => value.includes('ShareAlike')));
    const approved = assessLensDataLicense({ licenseId: 'INTERNAL-CALIBRATION', sourceIdentifier: 'lab',
      licenseUrl: 'https://example.invalid/lab', attribution: 'Lumen lab', redistributionAllowed: true,
      derivativeDatabaseAllowed: true, shareAlikeRequired: false, reviewedBy: 'legal', reviewCommit: 'c'.repeat(40) });
    const manifest = createLensProfileBundleManifest([profile()], approved, 'lab', 'd'.repeat(64), 'e'.repeat(40), 'THIRD_PARTY_NOTICES.md');
    assert.equal(manifest.profileIds[0], profile().id);
    assert.equal(LENS_PROFILE_SCHEMA_VERSION, 1);
    assert.throws(() => createLensProfileBundleManifest([profile()], blocked, 'lensfun', 'd'.repeat(64), 'e'.repeat(40), 'NOTICE'), /许可尚未批准/);
  });
});
