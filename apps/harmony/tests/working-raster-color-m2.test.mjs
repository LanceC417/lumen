import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';
import { linearSrgbToLinearRec2020 } from
  '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';
import {
  LIBRAW_REC2020_LINEAR_PROFILE_ID,
  RAW_PREVIEW_COLOR_PIPELINE_ID
} from '../entry/src/main/ets/services/render/WorkingRasterColorContracts.ts';

function source(relativePath) {
  return readFileSync(new URL(relativePath, import.meta.url), 'utf8');
}

function parseLibRawRec2020Matrix() {
  const colorConstants = source('../../../third_party/libraw/src/tables/colorconst.cpp');
  const match = colorConstants.match(
    /rec2020_rgb\[3\]\[3\]\s*=\s*\{\s*\{([^}]+)\}\s*,\s*\{([^}]+)\}\s*,\s*\{([^}]+)\}/
  );
  assert.ok(match, 'fixed LibRaw Rec.2020 matrix must remain inspectable');
  return match.slice(1).map(row => row.split(',').map(value => Number(value.trim())));
}

describe('M2 RAW / raster Rec.2020 input boundary', () => {
  test('repository matrix is authoritative and fixed LibRaw approximation stays inside frozen tolerance', () => {
    const red = linearSrgbToLinearRec2020(1, 0, 0);
    const green = linearSrgbToLinearRec2020(0, 1, 0);
    const blue = linearSrgbToLinearRec2020(0, 0, 1);
    const repository = [
      [red[0], green[0], blue[0]],
      [red[1], green[1], blue[1]],
      [red[2], green[2], blue[2]]
    ];
    const libraw = parseLibRawRec2020Matrix();
    let maximumDifference = 0;
    for (let row = 0; row < 3; row += 1) {
      for (let column = 0; column < 3; column += 1) {
        maximumDifference = Math.max(
          maximumDifference,
          Math.abs(repository[row][column] - libraw[row][column])
        );
      }
    }
    assert.ok(maximumDifference <= 0.00006, `LibRaw matrix drifted by ${maximumDifference}`);
  });

  test('native output_color 8, generated ICC and ArkTS result identity stay one audited contract', () => {
    const native = source('../entry/src/main/cpp/lumen_raw.cpp');
    const declarations = source('../entry/src/main/cpp/types/liblumen_raw/index.d.ts');
    const librawConvert = source('../../../third_party/libraw/src/postprocessing/postprocessing_utils_dcrdefs.cpp');
    const librawWriter = source('../../../third_party/libraw/src/write/file_write.cpp');
    assert.match(native, /kLibRawOutputColorRec2020\s*=\s*8/);
    assert.match(native, /output_color\s*=\s*kLibRawOutputColorRec2020/);
    assert.match(native, new RegExp(LIBRAW_REC2020_LINEAR_PROFILE_ID));
    assert.match(declarations, /outputColor:\s*number/);
    assert.match(declarations, new RegExp(LIBRAW_REC2020_LINEAR_PROFILE_ID));
    assert.match(librawConvert, /dcip3d65_rgb,\s+LibRaw_constants::rec2020_rgb/);
    assert.match(librawConvert, /"DCI-P3 D65",\s+"Rec\. 2020"/);
    assert.match(librawConvert, /oprof\s*=\s*\(unsigned \*\)calloc/);
    assert.match(librawWriter, /tiff_set\(th,\s*&th->ntag,\s*34675,\s*7,\s*psize/);
    assert.match(librawWriter, /fwrite\(oprof,/);
  });

  test('ordinary raster conversion changes pixels through ImageKit and cancels without leaking late maps', () => {
    const profiles = source('../entry/src/main/ets/services/render/ImageColorProfileService.ets');
    const raster = source('../entry/src/main/ets/services/render/WorkingRasterImageService.ets');
    const raw = source('../entry/src/main/ets/services/raw/RawDevelopmentService.ets');
    assert.match(profiles, /ColorSpace\.LINEAR_BT2020/);
    assert.match(profiles, /assertLinearRec2020PixelMap/);
    assert.match(raster, /desiredPixelFormat:\s*image\.PixelMapFormat\.RGBA_F16/);
    assert.match(raster, /desiredColorSpace:\s*ImageColorProfileService\.workingLinearRec2020\(\)/);
    assert.match(raster, /assertLinearRec2020PixelMap\(pixelMap\)/);
    assert.doesNotMatch(raster, /\.setColorSpace\(/,
      'working raster adapter must convert pixels, never relabel an unknown buffer');
    assert.ok((raster.match(/assertNotCancelled\(/g) ?? []).length >= 4);
    assert.match(raster, /finally\s*\{[\s\S]*pixelMap\.release\(\)/);
    assert.match(raw, /WorkingRasterImageService\.decodeLinearRec2020F16/);
    assert.match(raw, /desiredColorSpace:\s*ImageColorProfileService\.workingSrgb\(\)/);
  });

  test('preview cache identity includes color pipeline version and cannot reuse a prior transform', async () => {
    const { createRawPreviewBaseIdentity, createRawPreviewCacheIdentity } = await import(
      '../entry/src/main/ets/services/raw/RawPreviewMath.ts'
    );
    const adjustments = {
      exposureEv: 0,
      temperatureKelvin: 6500,
      tint: 0,
      highlightProtection: 0
    };
    const currentBase = createRawPreviewBaseIdentity('/cache', 'raw|1', 'a.cr3', 1500);
    const oldBase = createRawPreviewBaseIdentity('/cache', 'raw|1', 'a.cr3', 1500, 'legacy-srgb-v1');
    const current = createRawPreviewCacheIdentity('/cache', 'raw|1', 'a.cr3', adjustments, 1500);
    const old = createRawPreviewCacheIdentity(
      '/cache', 'raw|1', 'a.cr3', adjustments, 1500, 'legacy-srgb-v1'
    );
    assert.match(currentBase.canonicalKey, new RegExp(RAW_PREVIEW_COLOR_PIPELINE_ID));
    assert.match(current.canonicalKey, new RegExp(RAW_PREVIEW_COLOR_PIPELINE_ID));
    assert.notEqual(currentBase.canonicalKey, oldBase.canonicalKey);
    assert.notEqual(current.canonicalKey, old.canonicalKey);
    assert.notEqual(current.fileKey, old.fileKey);
  });
});
