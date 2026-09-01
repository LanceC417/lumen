import assert from 'node:assert/strict';
import { mkdtemp, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { describe, test } from 'node:test';
import {
  deltaE2000,
  measureRgba8Quality,
  srgbToLab
} from '../lib/image-quality.mjs';
import { readPngRgba8 } from '../lib/png-rgba.mjs';

describe('像素级画质指标', () => {
  test('CIEDE2000 通过 Sharma 标准样本，不能用简单 RGB 距离冒充色差', () => {
    const samples = [
      [[50, 2.6772, -79.7751], [50, 0, -82.7485], 2.0425],
      [[50, 3.1571, -77.2803], [50, 0, -82.7485], 2.8615],
      [[50, 2.8361, -74.0200], [50, 0, -82.7485], 3.4412],
      [[50, -1.3802, -84.2814], [50, 0, -82.7485], 1.0000]
    ];
    for (const [left, right, expected] of samples) {
      assert.ok(Math.abs(deltaE2000(left, right) - expected) < 0.0001);
    }
  });

  test('sRGB 中性轴的 Lab 色度接近零，完全一致图得到稳定上界', () => {
    const neutral = srgbToLab(0.5, 0.5, 0.5);
    assert.ok(Math.abs(neutral[1]) < 0.00002);
    assert.ok(Math.abs(neutral[2]) < 0.00002);
    const pixels = Uint8Array.from([20, 40, 80, 255, 200, 180, 40, 128]);
    const metrics = measureRgba8Quality(pixels, pixels, 2, 1);
    assert.equal(metrics.fullPixelScan, true);
    assert.equal(metrics.sampledByteExactMatch, true);
    assert.equal(metrics.exactMatch, true);
    assert.equal(metrics.deltaE2000Max, 0);
    assert.equal(metrics.psnrRgbDb, 120);
    assert.equal(metrics.ssimLuminance, 1);
    assert.equal(metrics.alphaRmse, 0);
  });

  test('抽样与透明隐藏RGB不会被冒充为全图逐字节一致', () => {
    const reference = Uint8Array.from([
      10, 20, 30, 255, 40, 50, 60, 255,
      70, 80, 90, 255, 1, 2, 3, 0
    ]);
    const hiddenRgbChanged = reference.slice();
    hiddenRgbChanged.set([9, 8, 7, 0], 12);
    const full = measureRgba8Quality(reference, hiddenRgbChanged, 4, 1);
    assert.equal(full.exactMatch, false);
    assert.equal(full.sampledByteExactMatch, false);

    const sampled = measureRgba8Quality(reference, reference, 4, 1, { maximumSamples: 2 });
    assert.equal(sampled.fullPixelScan, false);
    assert.equal(sampled.sampledByteExactMatch, true);
    assert.equal(sampled.exactMatch, false);
    assert.throws(() => measureRgba8Quality(reference, reference, 4, 1, { maximumSamples: 0 }),
      /maximumSamples/);
  });

  test('颜色偏移必须体现在 ΔE、SSIM、PSNR 和方向性 Lab 偏移中', () => {
    const reference = Uint8Array.from([
      64, 64, 64, 255, 128, 128, 128, 255,
      192, 192, 192, 255, 255, 0, 0, 255
    ]);
    const candidate = Uint8Array.from([
      80, 64, 64, 255, 144, 128, 128, 255,
      208, 192, 192, 255, 255, 20, 0, 220
    ]);
    const metrics = measureRgba8Quality(reference, candidate, 2, 2);
    assert.equal(metrics.exactMatch, false);
    assert.ok(metrics.deltaE2000Median > 2);
    assert.ok(metrics.psnrRgbDb < 35);
    assert.ok(metrics.ssimLuminance < 1);
    assert.ok(metrics.meanDeltaLab[1] > 1);
    assert.ok(metrics.alphaRmse > 0);
  });

  test('PNG 解码校验签名、CRC 与像素，不把任意非空文件当画质证据', async () => {
    const directory = await mkdtemp(join(tmpdir(), 'lumen-png-quality-'));
    const path = join(directory, 'one-pixel.png');
    const bytes = Buffer.from(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      'base64'
    );
    await writeFile(path, bytes);
    const image = await readPngRgba8(path);
    assert.deepEqual({ width: image.width, height: image.height, bitDepth: image.bitDepth, colorType: image.colorType },
      { width: 1, height: 1, bitDepth: 8, colorType: 4 });
    assert.equal(image.rgba.length, 4);
    bytes[bytes.indexOf(Buffer.from('IDAT')) + 4] ^= 1;
    const corruptPath = join(directory, 'corrupt.png');
    await writeFile(corruptPath, bytes);
    await assert.rejects(readPngRgba8(corruptPath), /CRC/);
  });
});
