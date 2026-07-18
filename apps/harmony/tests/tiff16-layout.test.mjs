import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { buildTiff16Layout } from '../entry/src/main/ets/services/render/Tiff16Layout.ts';
import { createSrgbIccProfile } from '../entry/src/main/ets/services/render/SrgbIccProfile.ts';
import test, { describe } from 'node:test';

describe('tiff16 layout', () => {
test('tiff16 layout 模块行为保持稳定', () => {
  function parseEntries(buffer) {
    const view = new DataView(buffer);
    assert.equal(String.fromCharCode(view.getUint8(0), view.getUint8(1)), 'II');
    assert.equal(view.getUint16(2, true), 42);
    const ifdOffset = view.getUint32(4, true);
    const count = view.getUint16(ifdOffset, true);
    const entries = new Map();
    for (let index = 0; index < count; index += 1) {
      const offset = ifdOffset + 2 + index * 12;
      entries.set(view.getUint16(offset, true), {
        type: view.getUint16(offset + 2, true),
        count: view.getUint32(offset + 4, true),
        value: view.getUint32(offset + 8, true),
        valueOffset: offset + 8
      });
    }
    assert.equal(view.getUint32(ifdOffset + 2 + count * 12, true), 0);
    return { view, entries };
  }

  function shortArray(parsed, tag) {
    const entry = parsed.entries.get(tag);
    assert.ok(entry, `missing TIFF tag ${tag}`);
    const byteCount = entry.count * 2;
    const offset = byteCount <= 4 ? entry.valueOffset : entry.value;
    const values = [];
    for (let index = 0; index < entry.count; index += 1) {
      values.push(parsed.view.getUint16(offset + index * 2, true));
    }
    return values;
  }

  const srgbIcc = createSrgbIccProfile();
  const rgba = buildTiff16Layout(2, 1, true, {
    make: 'Lumen Camera',
    model: 'Landscape One',
    dateTime: '2026:07:15 12:00:00',
    exposureTime: '1/4',
    fNumber: '8',
    iso: '100',
    focalLength: '24 mm',
    lensModel: '24mm',
    artist: 'Lumen',
    copyright: 'Copyright Lumen'
  }, srgbIcc);
  const rgbaParsed = parseEntries(rgba.header);
  assert.equal(rgbaParsed.entries.get(256).value, 2);
  assert.equal(rgbaParsed.entries.get(257).value, 1);
  assert.deepEqual(shortArray(rgbaParsed, 258), [16, 16, 16, 16]);
  assert.equal(rgbaParsed.entries.get(259).value, 1);
  assert.equal(rgbaParsed.entries.get(262).value, 2);
  assert.equal(rgbaParsed.entries.get(273).value, rgba.pixelOffset);
  assert.equal(rgbaParsed.entries.get(277).value, 4);
  assert.equal(rgbaParsed.entries.get(278).value, 1);
  assert.equal(rgbaParsed.entries.get(279).value, 16);
  assert.equal(rgbaParsed.entries.get(284).value, 1);
  assert.equal(rgbaParsed.entries.get(338).value, 2);
  assert.deepEqual(shortArray(rgbaParsed, 339), [1, 1, 1, 1]);
  const iccEntry = rgbaParsed.entries.get(34675);
  assert.ok(iccEntry, 'missing embedded ICC profile');
  assert.equal(iccEntry.type, 7);
  assert.equal(iccEntry.count, srgbIcc.length);
  assert.deepEqual(
    new Uint8Array(rgba.header).slice(iccEntry.value, iccEntry.value + srgbIcc.length),
    srgbIcc
  );
  assert.equal(rgba.channelCount, 4);
  assert.equal(rgba.pixelByteCount, 16);
  assert.equal(rgba.metadataItemCount, 11);

  // 构造一个完整的 2 × 1 RGBA16 文件，独立读取器可验证其文件头和像素区。
  const fixture = new Uint8Array(rgba.pixelOffset + rgba.pixelByteCount);
  fixture.set(new Uint8Array(rgba.header), 0);
  const fixtureView = new DataView(fixture.buffer);
  const samples = [0, 65535, 32896, 65535, 65535, 0, 16448, 32768];
  for (let index = 0; index < samples.length; index += 1) {
    fixtureView.setUint16(rgba.pixelOffset + index * 2, samples[index], true);
  }
  writeFileSync('/tmp/lumen-tiff16-layout-test.tif', fixture);

  const rgb = buildTiff16Layout(3, 2, false);
  const rgbParsed = parseEntries(rgb.header);
  assert.deepEqual(shortArray(rgbParsed, 258), [16, 16, 16]);
  assert.equal(rgbParsed.entries.get(277).value, 3);
  assert.equal(rgbParsed.entries.has(338), false);
  assert.equal(rgb.pixelByteCount, 36);
  assert.equal(rgb.metadataItemCount, 0);

  assert.throws(() => buildTiff16Layout(50_000_000, 50_000_000, true), /4 GiB|integer/);
});
});
