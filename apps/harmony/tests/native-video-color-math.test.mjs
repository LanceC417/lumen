import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { before, after, describe, test } from 'node:test';

let temporary;
let binary;
before(() => {
  temporary = mkdtempSync(join(tmpdir(), 'lumen-video-color-'));
  binary = join(temporary, 'video-color');
  execFileSync('clang++', ['-std=c++17', '-O2', '-Wall', '-Wextra', '-Werror', '-x', 'c++', '-',
    '-I', fileURLToPath(new URL('../entry/src/main/cpp/', import.meta.url)), '-o', binary], {
    input: `#include "video_color_math.h"
#include <iostream>
int main() {
  int count; std::cin >> count;
  for (int c = 0; c < count; ++c) {
    int r,g,b,v; std::cin >> r >> g >> b;
    std::array<uint8_t,16> input{};
    for (auto &byte : input) { std::cin >> v; byte = v; }
    std::array<uint8_t,26> output; output.fill(165);
    lumen::video::ConvertSrgbRgbaToNv12(input.data(), output.data()+1, 2, 2, 4, 4, r,g,b);
    if (output.front()!=165 || output.back()!=165) return 3;
    for (size_t index=1; index<25; ++index) std::cout << int(output[index]) << ' ';
    std::cout << '\\n';
  }
  return std::cin.fail() ? 2 : 0;
}`, encoding: 'utf8'
  });
});
after(() => { if (temporary) rmSync(temporary, { recursive: true, force: true }); });

const decodeSrgb = (encoded) => encoded <= 0.04045 ? encoded / 12.92 : ((encoded + 0.055) / 1.055) ** 2.4;
const bt709 = (linear) => linear < 0.018 ? 4.5 * linear : 1.099 * linear ** 0.45 - 0.099;
function reference({ background, pixels }) {
  const expected = new Array(24).fill(16);
  expected.fill(128, 16);
  let u = 0;
  let v = 0;
  for (let pixel = 0; pixel < 4; ++pixel) {
    const alpha = pixels[pixel * 4 + 3] / 255;
    const rgb = [0, 1, 2].map((channel) => bt709(decodeSrgb(pixels[pixel * 4 + channel] / 255) * alpha +
      decodeSrgb(background[channel] / 255) * (1 - alpha)));
    const y = rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722;
    expected[Math.floor(pixel / 2) * 4 + pixel % 2] = Math.round(16 + 219 * y);
    u += 128 + 112 * (rgb[2] - y) / 0.9278;
    v += 128 + 112 * (rgb[0] - y) / 0.7874;
  }
  expected[16] = Math.round(u / 4);
  expected[17] = Math.round(v / 4);
  return expected;
}
function convert(cases) {
  const input = [cases.length, ...cases.map(({ background, pixels }) => [...background, ...pixels].join(' '))].join('\n');
  return execFileSync(binary, { input, encoding: 'utf8' }).trim().split('\n')
    .map((line) => line.trim().split(/\s+/).map(Number));
}

describe('实际 Native sRGB → BT.709 有限范围 NV12', () => {
  test('全部灰阶中性色度恒 128、黑白 16/235，行列 padding 和边界不受污染', () => {
    const cases = Array.from({ length: 256 }, (_, gray) => ({ background: [0, 0, 0],
      pixels: new Array(4).fill([gray, gray, gray, 255]).flat() }));
    const results = convert(cases);
    results.forEach((actual, index) => {
      assert.deepEqual(actual, reference(cases[index]));
      assert.deepEqual(actual.slice(16, 18), [128, 128]);
      if (index > 0) assert.ok(actual[0] >= results[index - 1][0]);
    });
    assert.equal(results[0][0], 16);
    assert.equal(results[255][0], 235);
    assert.ok(results[128][0] < 120, '不能继续把 sRGB 中灰当作 BT.709 码值');
  });
  test('彩色、透明与混合色度块对照独立 BT.709 公式，误差不超过 1 码值', () => {
    let seed = 719;
    const randomByte = () => { seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; return seed >>> 24; };
    const cases = Array.from({ length: 1000 }, () => ({ background: Array.from({ length: 3 }, randomByte),
      pixels: Array.from({ length: 16 }, randomByte) }));
    cases.push({ background: [12, 80, 180], pixels: new Array(4).fill([255, 0, 0, 0]).flat() });
    convert(cases).forEach((actual, index) => {
      const expected = reference(cases[index]);
      actual.forEach((value, channel) => assert.ok(Math.abs(value - expected[channel]) <= 1,
        `case ${index} channel ${channel}: ${value} != ${expected[channel]}`));
    });
  });
  test('生产编码器调用受测内核，解码阶段显式转 sRGB 并校验，不只改元数据标签', () => {
    const native = readFileSync(new URL('../entry/src/main/cpp/lumen_video.cpp', import.meta.url), 'utf8');
    const service = readFileSync(new URL('../entry/src/main/ets/services/workflow/TimelapseVideoExportService.ets', import.meta.url), 'utf8');
    assert.match(native, /lumen::video::ConvertSrgbRgbaToNv12/);
    assert.match(native, /TRANSFER_CHARACTERISTIC_BT709/);
    assert.match(service, /desiredColorSpace: ImageColorProfileService\.workingSrgb\(\)/);
    assert.match(service, /assertPixelMapProfile\(pixelMap, 'sRGB'\)/);
  });
});
