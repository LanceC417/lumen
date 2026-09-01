import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { after, before, describe, test } from 'node:test';
import { createRequire, stripTypeScriptTypes } from 'node:module';
import * as colors from '../entry/src/main/ets/services/render/AdjustmentColorMath.ts';
import * as tone from '../entry/src/main/ets/services/render/PhotographicToneMath.ts';

const cppDirectory = fileURLToPath(new URL('../entry/src/main/cpp/', import.meta.url));
const source = readFileSync(new URL('../entry/src/main/ets/services/render/PhotographicSpatialMath.ts', import.meta.url), 'utf8');
const dependencies = { ...colors, ...tone };
const math = new Function(...Object.keys(dependencies), `${stripTypeScriptTypes(
  source.replace(/^import[\s\S]*?;\n/gm, '').replace(/export /g, ''))}
  return { Processor: PhotographicSpatialProcessor, weights: photographicSpatialGaussianWeights };`)(...Object.values(dependencies));
const settings = (values = {}) => ({ texture: 0, clarity: 0, sharpening: 0, noiseReduction: 0, ...values });
const image = (width, height, sample) => Uint8Array.from(Array.from({ length: width * height }, (_, index) =>
  sample(index % width, Math.floor(index / width), index)).flat());
let temporary;
let binary;
let addon;

before(() => {
  temporary = mkdtempSync(join(tmpdir(), 'lumen-native-spatial-'));
  binary = join(temporary, 'spatial-parity');
  // 编译生产核本身；JS 参照也执行实际 TS 文件，不把算法复制到测试替身。
  const harness = `#include "photographic_spatial_math.h"
#include <iostream>
#include <iomanip>
#include <chrono>
#include <limits>
int main() {
  std::cout << std::setprecision(17);
  char command;
  while (std::cin >> command) {
    if (command == 'K') {
      double sigma; std::cin >> sigma;
      const auto weights = lumen::spatial::GaussianWeights(sigma);
      std::cout << weights.size(); for (double weight : weights) std::cout << ' ' << weight;
      std::cout << '\\n'; continue;
    }
    if (command == 'V') {
      std::vector<uint8_t> pixels(16, 127);
      int rejected = 0;
      const lumen::spatial::Input input{};
      for (double scale : {0.0, -1.0, 32.1, std::numeric_limits<double>::infinity(),
          std::numeric_limits<double>::quiet_NaN()}) {
        try { lumen::spatial::Processor p(pixels.data(), 16, 2, 2, input, scale); }
        catch (const std::invalid_argument &) { ++rejected; }
      }
      for (int width : {0, -1, 32769, 10001}) {
        try { lumen::spatial::Processor p(pixels.data(), 16, width, 10000, input); }
        catch (const std::invalid_argument &) { ++rejected; }
      }
      try { lumen::spatial::Processor p(nullptr, 16, 2, 2, input); }
      catch (const std::invalid_argument &) { ++rejected; }
      try { lumen::spatial::Processor p(pixels.data(), 15, 2, 2, input); }
      catch (const std::invalid_argument &) { ++rejected; }
      lumen::spatial::Processor valid(pixels.data(), pixels.size(), 2, 2, input);
      for (int rows : {0, -1, 32769}) {
        try { valid.RenderNextRows(rows); } catch (const std::invalid_argument &) { ++rejected; }
      }
      lumen::spatial::Input nonfinite{std::numeric_limits<double>::quiet_NaN(),
        std::numeric_limits<double>::infinity(), -std::numeric_limits<double>::infinity(),
        std::numeric_limits<double>::quiet_NaN()};
      lumen::spatial::Processor normalized(pixels.data(), pixels.size(), 2, 2, nonfinite);
      if (!normalized.RenderNextRows() || !std::all_of(pixels.begin(), pixels.end(), [](uint8_t v) { return v == 127; })) return 8;
      std::cout << rejected << '\\n'; continue;
    }
    if (command == 'W') {
      std::vector<uint8_t> narrow(32768 * 4, 127);
      lumen::spatial::Input controls{10, 0, 0, 0};
      lumen::spatial::Processor thin(narrow.data(), narrow.size(), 32768, 1, controls, 32);
      // 构造阶段预算必须在读取源像素前拒绝；这里没有分配声称的 128 MiB 输入或巨大工作集。
      bool rejected = false;
      try { lumen::spatial::Processor huge(narrow.data(), 32768ULL * 1000 * 4, 32768, 1000, controls, 32); }
      catch (const std::invalid_argument &error) { rejected = std::string(error.what()).find("128 MiB") != std::string::npos; }
      std::cout << thin.BufferBytes() << ' ' << rejected << '\\n'; continue;
    }
    int width, height, rows; double scale; lumen::spatial::Input options;
    std::cin >> width >> height >> scale >> rows >> options.texture >> options.clarity >> options.sharpening >> options.noiseReduction;
    const std::size_t size = static_cast<std::size_t>(width) * height * 4;
    std::vector<uint8_t> storage(size + 64, 167);
    auto *pixels = storage.data() + 32;
    for (std::size_t i = 0; i < size; ++i) {
      if (command == 'B') pixels[i] = i % 4 == 0 ? ((i / 4) * 7) % 256 : i % 4 == 1 ? 80 : i % 4 == 2 ? 152 : 255;
      else { unsigned value; std::cin >> value; pixels[i] = static_cast<uint8_t>(value); }
    }
    const auto start = std::chrono::steady_clock::now();
    lumen::spatial::Processor processor(pixels, size, width, height, options, scale);
    unsigned batches = 1;
    while (!processor.RenderNextRows(rows)) ++batches;
    if (!processor.RenderNextRows(rows)) return 5;
    for (int i = 0; i < 32; ++i) if (storage[i] != 167 || storage[size + 32 + i] != 167) return 6;
    const double elapsed = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    if (command == 'B') {
      uint64_t checksum = 0; for (std::size_t i = 0; i < size; ++i) checksum += pixels[i];
      std::cout << elapsed << ' ' << processor.BufferBytes() << ' ' << checksum << '\\n';
    } else {
      std::cout << processor.BufferBytes() << ' ' << batches;
      for (std::size_t i = 0; i < size; ++i) std::cout << ' ' << unsigned(pixels[i]);
      std::cout << '\\n';
    }
  }
  return std::cin.eof() ? 0 : 7;
}`;
  execFileSync('clang++', ['-std=c++17', '-O3', '-Wall', '-Wextra', '-Werror', '-x', 'c++', '-',
    '-I', cppDirectory, '-o', binary], { input: harness, encoding: 'utf8' });
  const nodeHeaders = [join(dirname(process.execPath), '../include/node'), '/opt/homebrew/include/node',
    '/usr/include/node', '/Applications/DevEco-Studio.app/Contents/tools/node/include/node']
    .find(directory => existsSync(join(directory, 'node_api.h')));
  if (nodeHeaders && ['darwin', 'linux'].includes(process.platform)) {
    // 只转接平台 include 路径；链接运行真正 Node N-API，不伪造 napi_ref/type-tag/finalizer。
    // OpenHarmony 的 Ark 环境仍需设备验证，这里能真实捕获句柄寿命/异常和 detach 漏洞。
    mkdirSync(join(temporary, 'napi'));
    writeFileSync(join(temporary, 'napi/native_api.h'), '#include <node_api.h>\n');
    const library = join(temporary, 'lumen-adjustment.node');
    const platformFlags = process.platform === 'darwin' ? ['-undefined', 'dynamic_lookup'] : [];
    execFileSync('clang++', ['-std=c++17', '-O3', '-Wall', '-Wextra', '-Werror', '-Wno-deprecated-declarations',
      '-shared', '-fPIC', ...platformFlags, '-I', temporary, '-I', nodeHeaders,
      join(cppDirectory, 'lumen_adjustment.cpp'), '-o', library], { encoding: 'utf8' });
    addon = createRequire(import.meta.url)(library);
  }
});

after(() => { if (temporary) rmSync(temporary, { recursive: true, force: true }); });

function native(commands) {
  return execFileSync(binary, [], { input: commands.join('\n'), encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 })
    .trim().split('\n').map(line => line.split(' ').map(Number));
}

function command(pixels, width, height, options, scale = 1, rows = 8) {
  return `P ${width} ${height} ${scale} ${rows} ${options.texture} ${options.clarity} ${options.sharpening} ${options.noiseReduction} ${pixels.join(' ')}`;
}

function reference(pixels, width, height, options, scale = 1, rows = 8) {
  const result = pixels.slice();
  const processor = new math.Processor(result, width, height, options, scale);
  while (!processor.renderNextRows(rows)) {}
  return result;
}

describe('生产 Native 空间滤镜与 TS 逐像素对照', () => {
  test('离散方差核、小 sigma 与最高尺度等价；尺寸、批量和非有限输入策略一致', () => {
    const sigmas = [0.00065, 1 / 64, 0.2, 0.325, 0.65, 1.2, 2.4, 9.6, 76.8];
    const values = native([...sigmas.map(sigma => `K ${sigma}`), 'V']);
    sigmas.forEach((sigma, index) => {
      const expected = math.weights(sigma);
      assert.equal(values[index][0], expected.length);
      expected.forEach((value, offset) => assert.ok(Math.abs(value - values[index][offset + 1]) < 1e-12));
    });
    assert.deepEqual(values.at(-1), [14]);
  });

  test('真实环形缓存跨行批：小图/非方图/透明彩色/高低尺度与每个控制量 ≤1 码值', () => {
    let random = 298141;
    const next = () => { random = (Math.imul(random, 1664525) + 1013904223) >>> 0; return random >>> 24; };
    const configurations = [settings(), settings({ texture: 100 }), settings({ texture: -100 }),
      settings({ clarity: 100 }), settings({ clarity: -100 }), settings({ sharpening: 100 }),
      settings({ noiseReduction: 100 }), settings({ texture: 45, clarity: 35, sharpening: 35, noiseReduction: 50 }),
      settings({ texture: -75, clarity: 65, sharpening: 80, noiseReduction: 25 })];
    const cases = [];
    for (const [width, height, scale] of [[1, 1, 1], [2, 19, 0.125], [29, 3, 32], [31, 43, 1], [47, 33, 2.5]]) {
      const pixels = image(width, height, () => [next(), next(), next(), next()]);
      for (const options of configurations) cases.push({ width, height, scale, pixels, options });
    }
    const output = native(cases.map((item, index) => command(item.pixels, item.width, item.height,
      item.options, item.scale, index % 3 === 0 ? 1 : index % 3 === 1 ? 8 : 32768)));
    let maximumDifference = 0;
    cases.forEach((item, index) => {
      const expected = reference(item.pixels, item.width, item.height, item.options, item.scale, 7);
      const actual = output[index].slice(2);
      assert.equal(actual.length, expected.length);
      assert.ok(output[index][0] <= item.width * (Math.ceil(7.2 * item.scale) * 2 + 7) * 32 + 195076 * 8);
      expected.forEach((value, channel) => {
        maximumDifference = Math.max(maximumDifference, Math.abs(value - actual[channel]));
        if (channel % 4 === 3 || item.pixels[channel - channel % 4 + 3] === 0) assert.equal(actual[channel], value);
        else assert.ok(Math.abs(value - actual[channel]) <= 1, `case=${index} channel=${channel} TS=${value} C++=${actual[channel]}`);
      });
    });
    assert.ok(maximumDifference <= 1);
  });

  test('极宽窄图只缓存实际高度，超过128MiB工作集在分配前明确拒绝', () => {
    const [[bytes, rejected]] = native(['W']);
    assert.ok(bytes <= 2 * 1024 * 1024, `32768×1不应申请数百MiB：${bytes}`);
    assert.equal(rejected, 1);
  });

  test('中性梯度、彩色阶跃、透明隐藏色与分批大小保持数学约束', () => {
    const width = 64, height = 35;
    const fixtures = [
      image(width, height, (x, y) => { const v = (x * 4 + y * 3) % 256; return [v, v, v, 255]; }),
      image(width, height, x => x < 32 ? [220, 80, 35, 255] : [10, 100, 220, 255]),
      image(width, height, (x, y) => (x + y) % 3 ? [45, 100, 190, 200] : [255, 0, 100, 0])
    ];
    const options = settings({ texture: 100, clarity: 100, sharpening: 100, noiseReduction: 80 });
    const outputs = native(fixtures.flatMap(pixels => [command(pixels, width, height, options, 1, 1),
      command(pixels, width, height, options, 1, 32768)]));
    fixtures.forEach((pixels, index) => {
      const actual = outputs[index * 2].slice(2);
      assert.deepEqual(actual, outputs[index * 2 + 1].slice(2));
      const expected = reference(pixels, width, height, options);
      actual.forEach((value, offset) => assert.ok(Math.abs(value - expected[offset]) <= 1));
      for (let pixel = 0; pixel < width * height; pixel += 1) {
        assert.equal(actual[pixel * 4 + 3], pixels[pixel * 4 + 3]);
        if (index === 0) assert.equal(actual[pixel * 4], actual[pixel * 4 + 1]);
        if (index === 0) assert.equal(actual[pixel * 4], actual[pixel * 4 + 2]);
      }
    });
  });

  test('真实 NAPI 接入口持有缓冲、拒绝脱离/冒充句柄，生产 finally 释放且不替代旧算法', () => {
    const implementation = readFileSync(join(cppDirectory, 'lumen_adjustment.cpp'), 'utf8');
    for (const entry of ['createSpatialRgba', 'renderSpatialRows', 'disposeSpatialRgba']) assert.ok(implementation.includes(`"${entry}"`));
    assert.match(implementation, /napi_type_tag_object/);
    assert.match(implementation, /napi_check_object_type_tag/);
    assert.match(implementation, /napi_create_reference\(env, args\[0\], 1/);
    assert.match(implementation, /data != handle->buffer \|\| bytes != handle->byteLength/);
    assert.match(implementation, /napi_delete_reference/);
    assert.match(implementation, /~SpatialHandle\(\) \{ Dispose\(\); \}/);
    assert.doesNotMatch(implementation, /napi_adjust_external_memory/,
      'Node 可导出的记账接口不能代替 HarmonyOS SDK 的公开链接能力');
    const pipeline = readFileSync(new URL('../entry/src/main/ets/services/render/AdjustmentPipelineService.ets', import.meta.url), 'utf8');
    assert.match(pipeline, /spatialModelVersion === 2/);
    assert.match(pipeline, /finally\s*\{\s*NativeAdjustmentRenderService\.disposeSpatial\(handle\)/);
    // 这是接线契约，不冒充 HarmonyOS 设备 NAPI 生命周期运行验收。
  });

  test('HarmonyOS SDK实际导出当前NAPI调用（链接能力，不冒充设备运行）', (t) => {
    const sdk = process.env.LUMEN_OHOS_NATIVE_SDK ??
      '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/native';
    const nm = join(sdk, 'llvm/bin/llvm-nm');
    if (!existsSync(nm)) return t.skip('未配置 HarmonyOS native SDK；此项只查真实SDK符号，不以Node替代');
    const implementation = readFileSync(join(cppDirectory, 'lumen_adjustment.cpp'), 'utf8');
    const called = [...new Set([...implementation.matchAll(/\b(napi_[a-z0-9_]+)\s*\(/g)].map((match) => match[1]))];
    for (const abi of ['aarch64-linux-ohos', 'x86_64-linux-ohos', 'arm-linux-ohos']) {
      const library = join(sdk, `sysroot/usr/lib/${abi}/libace_napi.z.so`);
      assert.ok(existsSync(library), `missing SDK ABI ${abi}`);
      const output = execFileSync(nm, ['-D', '--defined-only', library], { encoding: 'utf8' });
      const symbols = new Set(output.trim().split('\n').map((line) => line.trim().split(/\s+/).at(-1)));
      for (const symbol of called) assert.ok(symbols.has(symbol), `${abi} 未导出 ${symbol}`);
    }
  });

  test('真实主机 N-API：原位批渲染、错误句柄/版本、dispose 幂等和 transfer 后拒绝', (t) => {
    if (!addon) return t.skip('本机没有 Node N-API 头文件；纯生产核编译测试仍必须执行');
    const width = 31, height = 23;
    const pixels = image(width, height, (x, y) => [x * 8, y * 11, (x + y) * 3, (x + y) % 5 ? 255 : 0]);
    const original = pixels.slice();
    const options = { spatialModelVersion: 2, pixelScale: 0.625,
      ...settings({ texture: 70, clarity: 65, sharpening: 80, noiseReduction: 60 }) };
    const handle = addon.createSpatialRgba(pixels.buffer, width, height, options);
    while (!addon.renderSpatialRows(handle, 3)) {}
    const expected = reference(original, width, height, options, options.pixelScale, 8);
    pixels.forEach((value, offset) => assert.ok(Math.abs(value - expected[offset]) <= 1));
    addon.disposeSpatialRgba(handle);
    assert.doesNotThrow(() => addon.disposeSpatialRgba(handle));
    assert.throws(() => addon.renderSpatialRows(handle, 3), /句柄无效或已释放/);
    for (const bad of [null, 1, {}, original.buffer]) {
      assert.throws(() => addon.renderSpatialRows(bad, 8), /句柄无效/);
      assert.throws(() => addon.disposeSpatialRgba(bad), /句柄无效/);
    }
    for (const patch of [{ spatialModelVersion: 1 }, { spatialModelVersion: undefined }, { pixelScale: 0 }]) {
      assert.throws(() => addon.createSpatialRgba(original.buffer, width, height, { ...options, ...patch }));
    }
    for (const badWidth of [0, 31.5, 2 ** 32 + 31]) {
      assert.throws(() => addon.createSpatialRgba(original.buffer, badWidth, height, options));
    }
    const detached = original.slice();
    const detachedHandle = addon.createSpatialRgba(detached.buffer, width, height, options);
    const transferred = structuredClone(detached.buffer, { transfer: [detached.buffer] });
    assert.equal(transferred.byteLength, original.byteLength);
    assert.throws(() => addon.renderSpatialRows(detachedHandle, 8), /已分离或替换/);
    addon.disposeSpatialRgba(detachedHandle);
  });

  test('有界主机性能记录：与 TS 完全相同的全参数输入，时间不是设备帧率保证', () => {
    const sizes = [[480, 320], [960, 640], [1920, 1280], [3200, 2000]];
    const result = native(sizes.map(([width, height]) => `B ${width} ${height} ${width / 1024} 8 45 35 35 50`));
    for (let index = 0; index < sizes.length; index += 1) {
      const [elapsedMs, workspaceBytes, checksum] = result[index];
      assert.ok(Number.isFinite(elapsedMs) && elapsedMs >= 0 && workspaceBytes > 0 && checksum > 0);
      process.stdout.write(`# spatial native ${sizes[index].join('x')} ${elapsedMs.toFixed(2)}ms workspace=${workspaceBytes}B\n`);
    }
  });
});
