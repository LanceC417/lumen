import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test, { describe } from 'node:test';
import { linearRec2020ToLinearSrgb, linearSrgbToLinearRec2020 } from
  '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';
import {
  LIBRAW_REC2020_LINEAR_PROFILE_ID,
  RAW_PREVIEW_COLOR_PIPELINE_ID
} from '../entry/src/main/ets/services/render/WorkingRasterColorContracts.ts';
import {
  REC2020_FIXTURE_EXPECTED_SRGB_RGBA,
  REC2020_FIXTURE_HEIGHT,
  REC2020_FIXTURE_ICC_LENGTH,
  REC2020_FIXTURE_ICC_OFFSET,
  REC2020_FIXTURE_LINEAR_RGB,
  REC2020_FIXTURE_PIXEL_OFFSET,
  REC2020_FIXTURE_RELABEL_MINIMUM_DELTA,
  REC2020_FIXTURE_RELABELLED_RGBA,
  REC2020_FIXTURE_SRGB_TOLERANCE,
  REC2020_FIXTURE_WIDTH,
  createRec2020LinearTiffFixture,
  verifyRec2020LinearToSrgbFixture
} from '../entry/src/main/ets/services/dev/WorkingRasterColorDeviceFixtureMath.ts';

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

function encodeSrgbByte(value) {
  const linear = Math.max(0, Math.min(1, value));
  const encoded = linear <= 0.0031308 ? linear * 12.92 : 1.055 * Math.pow(linear, 1 / 2.4) - 0.055;
  return Math.round(encoded * 255);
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
    assert.match(raster, /desiredColorSpace:\s*targetProfile/);
    assert.match(raster, /assertLinearRec2020PixelMap\(pixelMap\)/);
    assert.match(raster, /decodeSrgbRgba8888/);
    assert.match(raster, /desiredPixelFormat:\s*image\.PixelMapFormat\.RGBA_8888/);
    assert.match(raster, /assertPixelMapProfile\(pixelMap, 'sRGB'\)/);
    assert.doesNotMatch(raster, /\.setColorSpace\(/,
      'working raster adapter must convert pixels, never relabel an unknown buffer');
    assert.ok((raster.match(/assertNotCancelled\(/g) ?? []).length >= 4);
    assert.match(raster, /finally\s*\{[\s\S]*WorkingRasterImageService\.release\(pixelMap\)/);
    assert.match(raw, /WorkingRasterImageService\.decodeLinearRec2020F16/);
    assert.ok((raw.match(/WorkingRasterImageService\.decodeSrgbRgba8888/g) ?? []).length >= 2);
    assert.match(raw, /describeF16Fallback/);
    assert.match(raw, /error\.stage/);
    assert.match(raw, /F16 未采用原因/);
  });

  test('bundled LibRaw-style TIFF has ICC and known pixels; the gate rejects relabel-only output', () => {
    const bytes = Buffer.from(createRec2020LinearTiffFixture());
    assert.equal(bytes.subarray(0, 4).toString('hex'), '49492a00');
    const ifdOffset = bytes.readUInt32LE(4);
    const entryCount = bytes.readUInt16LE(ifdOffset);
    const entries = new Map();
    for (let index = 0; index < entryCount; index += 1) {
      const offset = ifdOffset + 2 + index * 12;
      entries.set(bytes.readUInt16LE(offset), {
        type: bytes.readUInt16LE(offset + 2),
        count: bytes.readUInt32LE(offset + 4),
        value: bytes.readUInt32LE(offset + 8)
      });
    }
    assert.deepEqual(entries.get(34675), {
      type: 7, count: REC2020_FIXTURE_ICC_LENGTH, value: REC2020_FIXTURE_ICC_OFFSET
    });
    assert.deepEqual(entries.get(274), { type: 3, count: 1, value: 1 });
    assert.match(bytes.subarray(REC2020_FIXTURE_ICC_OFFSET, REC2020_FIXTURE_PIXEL_OFFSET)
      .toString('latin1'), /Rec\. 2020 gamma 1 toe slope 1/);
    assert.equal(entries.get(273).value, REC2020_FIXTURE_PIXEL_OFFSET);
    assert.equal(entries.get(279).value, 24);
    for (let pixel = 0; pixel < REC2020_FIXTURE_LINEAR_RGB.length; pixel += 1) {
      for (let channel = 0; channel < 3; channel += 1) {
        assert.equal(bytes.readUInt16LE(REC2020_FIXTURE_PIXEL_OFFSET + (pixel * 3 + channel) * 2),
          Math.round(REC2020_FIXTURE_LINEAR_RGB[pixel][channel] * 65535));
      }
    }
    const computed = REC2020_FIXTURE_LINEAR_RGB.flatMap((rgb) => [
      ...linearRec2020ToLinearSrgb(...rgb).map(encodeSrgbByte), 255
    ]);
    assert.deepEqual(REC2020_FIXTURE_EXPECTED_SRGB_RGBA, computed);
    const designMargin = REC2020_FIXTURE_EXPECTED_SRGB_RGBA.reduce((minimum, value, index) =>
      index % 4 === 3 ? minimum : Math.min(minimum,
        Math.abs(value - REC2020_FIXTURE_RELABELLED_RGBA[index])), 255);
    assert.equal(designMargin, 26);
    assert.ok(designMargin >= REC2020_FIXTURE_SRGB_TOLERANCE +
      REC2020_FIXTURE_RELABEL_MINIMUM_DELTA,
    'fixture tolerance and relabel rejection threshold must remain simultaneously satisfiable');
    const evidence = verifyRec2020LinearToSrgbFixture(
      Uint8Array.from(REC2020_FIXTURE_EXPECTED_SRGB_RGBA),
      REC2020_FIXTURE_WIDTH, REC2020_FIXTURE_HEIGHT, true
    );
    assert.equal(evidence.maximumExpectedDelta, 0);
    assert.ok(evidence.minimumRgbDeltaFromRelabelledSource >= 20);
    assert.throws(() => verifyRec2020LinearToSrgbFixture(
      Uint8Array.from(REC2020_FIXTURE_RELABELLED_RGBA),
      REC2020_FIXTURE_WIDTH, REC2020_FIXTURE_HEIGHT, true
    ), /Rec\.2020→sRGB 像素转换失败/);
    for (const orientation of [3, 6, 8]) {
      const oriented = Buffer.from(createRec2020LinearTiffFixture(orientation));
      const offset = oriented.readUInt32LE(4);
      const count = oriented.readUInt16LE(offset);
      let storedOrientation = 0;
      for (let index = 0; index < count; index += 1) {
        const entry = offset + 2 + index * 12;
        if (oriented.readUInt16LE(entry) === 274) storedOrientation = oriented.readUInt16LE(entry + 8);
      }
      assert.equal(storedOrientation, orientation);
    }
  });

  test('default device smoke executes the production sRGB converter and publishes pixel evidence', () => {
    const smoke = source('../entry/src/main/ets/services/dev/WorkingRasterColorDeviceSmokeService.ets');
    const adjustment = source('../entry/src/main/ets/services/dev/AdjustmentPreviewNativeSmokeService.ets');
    const workflow = source('../../../.github/workflows/harmony-device.yml');
    assert.match(smoke, /WorkingRasterImageService\.decodeSrgbRgba8888/);
    assert.match(smoke, /readPixelsToBuffer/);
    assert.match(smoke, /verifyRec2020LinearToSrgbFixture/);
    assert.match(smoke, /finally\s*\{[\s\S]*converted\.pixelMap\.release/);
    assert.match(smoke, /fileIo\.unlinkSync\(path\)/);
    assert.match(adjustment,
      /summary\.colorConversion\s*=\s*await WorkingRasterColorDeviceSmokeService\.run/);
    assert.match(adjustment, /COLOR_CONVERSION/);
    assert.match(workflow, /default:\s*adjustment-preview/);
    assert.match(workflow, /Rec\.2020/);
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
