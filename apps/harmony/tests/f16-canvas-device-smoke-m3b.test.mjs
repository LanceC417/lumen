import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';

describe('M3B target-device evidence contract', () => {
  test('32MP geometry and 50MP identity cases use the production executor and bounded BMP writer', () => {
    const source = readFileSync(new URL(
      '../entry/src/main/ets/services/dev/F16CanvasDeviceSmokeService.ets', import.meta.url
    ), 'utf8');
    assert.match(source, /'geometry-32mp', 8000, 4000, true/);
    assert.match(source, /'identity-50mp', 8000, 6250, false/);
    assert.match(source, /F16CanvasPlatformExecutor\.render/);
    assert.match(source, /writeBmp/);
    assert.match(source, /const row = new Uint8Array\(stride\)/,
      'the 50MP input fixture must be streamed one row at a time');
    assert.doesNotMatch(source, /new Uint8Array\(width \* height \* [34]\)/);
    assert.match(source, /outputFnv1a32/);
  });

  test('cache second-pass identity and cancellation are hard pass criteria', () => {
    const source = readFileSync(new URL(
      '../entry/src/main/ets/services/dev/F16CanvasDeviceSmokeService.ets', import.meta.url
    ), 'utf8');
    assert.match(source, /second\.cacheHits/);
    assert.match(source, /fnv1a32\(first\.pixels\)[\s\S]*fnv1a32\(second\.pixels\)/);
    assert.match(source, /onTile:[\s\S]*cancel = true/);
    assert.match(source, /cache\.hits <= 0 \|\| !cache\.hashStable \|\| !cache\.cancelled/);
    assert.match(source, /fileIo\.unlinkSync\(path\)/, 'large temporary fixtures must have an owner and cleanup');
  });

  test('EXIF 1/3/6/8 use tagged TIFFs and production output must match an exact pixel permutation', () => {
    const source = readFileSync(new URL(
      '../entry/src/main/ets/services/dev/F16CanvasDeviceSmokeService.ets', import.meta.url
    ), 'utf8');
    assert.match(source, /const orientations: number\[\] = \[1, 3, 6, 8\]/);
    assert.match(source, /createRec2020LinearTiffFixture\(orientation\)/);
    assert.match(source, /F16CanvasPlatformExecutor\.render/);
    assert.match(source, /assertDistinctExifReference/);
    assert.match(source, /assertExifPermutation/);
    assert.match(source, /exifOrientationsPassed/);
    assert.match(source, /fileIo\.unlinkSync\(path\)/);
  });
});
