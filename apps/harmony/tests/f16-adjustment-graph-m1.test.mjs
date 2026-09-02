import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { describe, test } from 'node:test';
import {
  F16AdjustmentGraphMath as Graph
} from '../entry/src/main/ets/services/render/F16AdjustmentGraphMath.ts';
import {
  floatToHalf,
  halfToFloat
} from '../entry/src/main/ets/services/render/WorkingColorSpaceMath.ts';

const identityCurve = () => [{ input: 0, output: 0 }, { input: 1, output: 1 }];
const hslChannels = (value = {}) => Array.from({ length: 8 }, () => ({
  hue: 0, saturation: 0, lightness: 0, ...value
}));
const neutralZone = () => ({ hue: 0, saturation: 0, lightness: 0 });

function cubeData(inverted = false) {
  const data = [];
  for (let blue = 0; blue < 2; blue += 1) {
    for (let green = 0; green < 2; green += 1) {
      for (let red = 0; red < 2; red += 1) {
        data.push(
          inverted ? 1 - red : red,
          inverted ? 1 - green : green,
          inverted ? 1 - blue : blue
        );
      }
    }
  }
  return {
    title: inverted ? 'invert' : 'identity', size: 2,
    domainMinimum: [0, 0, 0], domainMaximum: [1, 1, 1], data, colorSpaceHint: 'sRGB'
  };
}

function encode(values) {
  return Uint16Array.from(values, value => floatToHalf(value));
}

function decode(values) {
  return Array.from(values, value => halfToFloat(value));
}

function pattern(width = 5, height = 5) {
  const values = [];
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const center = x === Math.floor(width / 2) && y === Math.floor(height / 2);
      values.push(
        center ? 4 : -0.04 + x / Math.max(1, width - 1) * 0.92,
        0.05 + y / Math.max(1, height - 1) * 0.75,
        0.08 + ((x * 3 + y * 5) % 7) / 7 * 0.82,
        x === 1 && y === 1 ? 0 : (x === 3 && y === 2 ? 0.5 : 1)
      );
    }
  }
  return encode(values);
}

function alphaBits(values) {
  return Array.from(values).filter((_, index) => index % 4 === 3);
}

function changedRgb(left, right) {
  let changed = 0;
  for (let index = 0; index < left.length; index += 1) {
    if (index % 4 !== 3 && left[index] !== right[index]) changed += 1;
  }
  return changed;
}

function neutralNodes() {
  return [
    { kind: 'EXPOSURE', exposureEv: 0 },
    { kind: 'WHITE_BALANCE', temperature: 0, tint: 0 },
    { kind: 'BASIC_TONE', brightness: 0, contrast: 0, highlights: 0, shadows: 0,
      whites: 0, blacks: 0, dehaze: 0 },
    { kind: 'MASTER_CURVE', points: identityCurve() },
    { kind: 'HSL', channels: hslChannels() },
    { kind: 'COLOR_GRADING', shadows: neutralZone(), midtones: neutralZone(), highlights: neutralZone(),
      balance: 0, blending: 50 },
    { kind: 'RGB_CURVES', red: identityCurve(), green: identityCurve(), blue: identityCurve() },
    { kind: 'SATURATION', saturation: 0, vibrance: 0 },
    { kind: 'VIGNETTE', amount: 0, midpoint: 50, roundness: 0 },
    { kind: 'SPATIAL_DETAIL', texture: 0, clarity: 0, sharpening: 0, noiseReduction: 0 },
    { kind: 'CUBE_LUT', data: cubeData(), strength: 0 },
    { kind: 'GRADIENT_SMOOTHING', strength: 0 },
    { kind: 'SOFT_GLOW', strength: 0 },
    { kind: 'HIGHLIGHT_BLOOM', strength: 0 }
  ];
}

describe('M1 F16 调整图合同与隔离边界', () => {
  test('14 个实际调整节点均声明同一工作域、alpha、halo、负值和超白合同', () => {
    const capabilities = Graph.nodeCapabilities();
    assert.equal(capabilities.length, 14);
    assert.equal(new Set(capabilities.map(item => item.kind)).size, capabilities.length);
    for (const item of capabilities) {
      assert.equal(item.inputMode, 'LINEAR_REC2020_F16');
      assert.equal(item.outputMode, 'LINEAR_REC2020_F16');
      assert.equal(item.implementation, 'CPU_FLOAT32_REFERENCE_WITH_F16_BOUNDARIES');
      assert.ok(item.composition.length > 0);
      assert.equal(item.preservesNegative, true);
      assert.equal(item.preservesSuperwhite, true);
      assert.equal(item.legacyRecipePolicy, 'EXPLICIT_MIGRATION_ONLY');
      assert.ok(item.alphaContract.startsWith('UNPREMULTIPLIED_'));
    }
    assert.equal(capabilities.find(item => item.kind === 'SPATIAL_DETAIL').haloPixels, 2);
    assert.equal(capabilities.find(item => item.kind === 'SOFT_GLOW').haloPixels, 3);
    assert.equal(capabilities.find(item => item.kind === 'SOFT_GLOW').composition, 'LINEAR_ADDITIVE');
    assert.equal(capabilities.find(item => item.kind === 'HIGHLIGHT_BLOOM').composition, 'LINEAR_ADDITIVE');
    capabilities[0].inputMode = 'mutated';
    assert.equal(Graph.nodeCapabilities()[0].inputMode, 'LINEAR_REC2020_F16');
  });

  test('M1 参考模块没有接入旧预览、导出或 RGBA8888 调整服务', () => {
    for (const path of [
      '../entry/src/main/ets/services/render/AdjustmentPipelineService.ets',
      '../entry/src/main/ets/services/render/EditorPreviewCoordinator.ets',
      '../entry/src/main/ets/services/render/CanvasExportService.ets'
    ]) {
      const source = readFileSync(new URL(path, import.meta.url), 'utf8');
      assert.doesNotMatch(source, /F16AdjustmentGraphMath/);
    }
  });

  test('十四个中性节点跨十四次 F16 边界仍逐位恒等，不制造隐式迁移', () => {
    const source = pattern();
    assert.deepEqual(Graph.renderF16(source, 5, 5, neutralNodes()), source);
  });

  test('尺寸、alpha、未知节点、非有限参数和 F16 溢出均立即失败', () => {
    assert.throws(() => Graph.renderF16(new Uint16Array(7), 2, 1, []), /尺寸无效/);
    assert.throws(() => Graph.renderF16(new Uint16Array(4), 4_000_001, 1, []), /尺寸无效/);
    assert.throws(() => Graph.renderF16(encode([0, 0, 0, 1.2]), 1, 1, []), /alpha/);
    assert.throws(() => Graph.renderF16(encode([0.2, 0.2, 0.2, 1]), 1, 1,
      [{ kind: 'UNKNOWN' }]), /未知节点/);
    assert.throws(() => Graph.renderF16(encode([0.2, 0.2, 0.2, 1]), 1, 1,
      [{ kind: 'EXPOSURE', exposureEv: Number.NaN }]), /曝光.*参数无效/);
    assert.throws(() => Graph.renderF16(encode([4000, 4000, 4000, 1]), 1, 1,
      [{ kind: 'EXPOSURE', exposureEv: 5 }]), /无法表示/);
    assert.throws(() => Graph.quantizeFloat32(new Float32Array([Infinity])), /无法表示/);
  });
});

describe('M1 F16 逐节点 CPU 参考实现', () => {
  const nonNeutral = [
    { kind: 'EXPOSURE', exposureEv: 0.4 },
    { kind: 'WHITE_BALANCE', temperature: 22, tint: -13 },
    { kind: 'BASIC_TONE', brightness: 8, contrast: 18, highlights: -24, shadows: 16,
      whites: 9, blacks: -7, dehaze: 12 },
    { kind: 'MASTER_CURVE', points: [{ input: 0, output: 0.02 }, { input: 0.45, output: 0.53 },
      { input: 1, output: 0.96 }] },
    { kind: 'HSL', channels: hslChannels({ hue: 12, saturation: 18, lightness: 7 }) },
    { kind: 'COLOR_GRADING', shadows: { hue: 220, saturation: 18, lightness: -4 },
      midtones: { hue: 35, saturation: 9, lightness: 3 },
      highlights: { hue: 48, saturation: 14, lightness: 5 }, balance: 8, blending: 62 },
    { kind: 'RGB_CURVES', red: [{ input: 0, output: 0 }, { input: 0.5, output: 0.57 }, { input: 1, output: 1 }],
      green: identityCurve(), blue: [{ input: 0, output: 0.03 }, { input: 1, output: 0.95 }] },
    { kind: 'SATURATION', saturation: 14, vibrance: 25 },
    { kind: 'VIGNETTE', amount: -28, midpoint: 55, roundness: 18 },
    { kind: 'SPATIAL_DETAIL', texture: 32, clarity: 24, sharpening: 35, noiseReduction: 18 },
    { kind: 'CUBE_LUT', data: cubeData(true), strength: 0.35 },
    { kind: 'GRADIENT_SMOOTHING', strength: 65 },
    { kind: 'SOFT_GLOW', strength: 52 },
    { kind: 'HIGHLIGHT_BLOOM', strength: 70 }
  ];

  test('每个能力表节点都有真实非中性像素响应，且未预乘 alpha 逐位保持', () => {
    const source = pattern();
    for (const node of nonNeutral) {
      const output = Graph.renderF16(source, 5, 5, [node]);
      assert.ok(changedRgb(source, output) > 0, node.kind);
      assert.deepEqual(alphaBits(output), alphaBits(source), node.kind);
    }
  });

  test('负分量和超白不在节点内部被 0...1 钳制', () => {
    const source = encode([-0.08, 0.22, 1.4, 1, -0.02, 1.25, 0.4, 0.5]);
    const result = decode(Graph.renderF16(source, 2, 1, [
      { kind: 'EXPOSURE', exposureEv: 0.5 },
      { kind: 'WHITE_BALANCE', temperature: 12, tint: 7 }
    ]));
    assert.ok(result[0] < 0);
    assert.ok(Math.max(result[1], result[2], result[4], result[5], result[6]) > 1);
    assert.equal(result[3], 1);
    assert.equal(result[7], 0.5);
  });

  test('空间节点忽略完全透明像素的隐藏 RGB，改变隐藏值不污染可见邻域', () => {
    const first = encode([0.8, 0.1, 0.1, 1, 0, 10, 0, 0, 0.8, 0.1, 0.1, 1]);
    const second = encode([0.8, 0.1, 0.1, 1, 0, -10, 0, 0, 0.8, 0.1, 0.1, 1]);
    const node = { kind: 'SPATIAL_DETAIL', texture: 30, clarity: 25, sharpening: 40, noiseReduction: 60 };
    const firstResult = Graph.renderF16(first, 3, 1, [node]);
    const secondResult = Graph.renderF16(second, 3, 1, [node]);
    assert.deepEqual(Array.from(firstResult.slice(0, 4)), Array.from(secondResult.slice(0, 4)));
    assert.deepEqual(Array.from(firstResult.slice(8, 12)), Array.from(secondResult.slice(8, 12)));
    assert.deepEqual(Array.from(firstResult.slice(4, 8)), Array.from(first.slice(4, 8)));
    assert.deepEqual(Array.from(secondResult.slice(4, 8)), Array.from(second.slice(4, 8)));
  });

  test('恒等 sRGB LUT 通过显式适配器，域外分量不因采样范围被截断', () => {
    const source = encode([-0.05, 0.18, 1.2, 1, 0.9, 0.2, 0.03, 0.5]);
    const output = Graph.renderF16(source, 2, 1, [{ kind: 'CUBE_LUT', data: cubeData(), strength: 1 }]);
    const before = decode(source), after = decode(output);
    for (let index = 0; index < before.length; index += 1) {
      assert.ok(Math.abs(before[index] - after[index]) <= 0.002, `${index}: ${before[index]} / ${after[index]}`);
    }
    assert.ok(after[0] < 0);
    assert.ok(after[2] > 1);
    assert.throws(() => Graph.renderF16(source, 2, 1, [{
      kind: 'CUBE_LUT', data: { ...cubeData(), colorSpaceHint: 'DisplayP3' }, strength: 1
    }]), /sRGB/);
  });

  test('scene-linear 柔光与高光扩散对超白使用线性加性贡献，不反转或二次发散', context => {
    const diagnostics = {};
    for (const kind of ['SOFT_GLOW', 'HIGHLIGHT_BLOOM']) {
      const outputs = [];
      for (const value of [0.5, 1, 2, 4, 8, 32, 200]) {
        const output = decode(Graph.renderF16(
          encode([value, value, value, 1]), 1, 1, [{ kind, strength: 100 }]
        ))[0];
        assert.ok(Number.isFinite(output), `${kind} ${value}`);
        assert.ok(output >= value, `${kind} ${value} -> ${output}`);
        assert.ok(outputs.length === 0 || output >= outputs.at(-1), `${kind} ${outputs.at(-1)} -> ${output}`);
        outputs.push(output);
      }
      const negative = decode(Graph.renderF16(
        encode([-4, -4, -4, 1]), 1, 1, [{ kind, strength: 100 }]
      ))[0];
      assert.ok(negative <= 0, `${kind} negative -> ${negative}`);
      diagnostics[kind] = outputs;
    }
    context.diagnostic(JSON.stringify(diagnostics));
  });

  test('96×48 对抗输入串联全部 14 类极值节点仍有限，并逐位保持 alpha', () => {
    const width = 96, height = 48;
    const samples = [
      [8, 8, 8, 1], [8, -0.25, 0.1, 1], [-0.1, 8, 0.2, 0.5],
      [0.2, -0.1, 8, 1], [-0.25, 0.2, 0.8, 1], [4, 2, -0.2, 0.5],
      [32, -32, 8, 0], [0.5, 0.5, 0.5, 1]
    ];
    const values = [];
    for (let index = 0; index < width * height; index += 1) values.push(...samples[index % samples.length]);
    const source = encode(values);
    const nodes = [
      { kind: 'EXPOSURE', exposureEv: 5 },
      { kind: 'WHITE_BALANCE', temperature: 100, tint: 100 },
      { kind: 'BASIC_TONE', brightness: 100, contrast: 100, highlights: 100, shadows: 100,
        whites: 100, blacks: 100, dehaze: 100 },
      { kind: 'MASTER_CURVE', points: identityCurve() },
      { kind: 'HSL', channels: hslChannels({ hue: 180, saturation: 100, lightness: 100 }) },
      { kind: 'COLOR_GRADING', shadows: { hue: 360, saturation: 100, lightness: 100 },
        midtones: { hue: 180, saturation: 100, lightness: 100 },
        highlights: { hue: 60, saturation: 100, lightness: 100 }, balance: 100, blending: 100 },
      { kind: 'RGB_CURVES', red: identityCurve(), green: identityCurve(), blue: identityCurve() },
      { kind: 'SATURATION', saturation: 100, vibrance: 100 },
      { kind: 'VIGNETTE', amount: 100, midpoint: 100, roundness: 100 },
      { kind: 'SPATIAL_DETAIL', texture: 100, clarity: 100, sharpening: 100, noiseReduction: 100 },
      { kind: 'CUBE_LUT', data: cubeData(true), strength: 1 },
      { kind: 'GRADIENT_SMOOTHING', strength: 100 },
      { kind: 'SOFT_GLOW', strength: 100 },
      { kind: 'HIGHLIGHT_BLOOM', strength: 100 }
    ];
    const output = Graph.renderF16(source, width, height, nodes);
    assert.deepEqual(alphaBits(output), alphaBits(source));
    assert.ok(decode(output).every(Number.isFinite));
  });
});

describe('M1 连续节点 F16 累计量化门禁', () => {
  test('全部十四类节点边界相对末端单次量化参考保持冻结误差，并覆盖负值与 4× 超白', context => {
    const source = pattern(32, 4);
    const nodes = [
      { kind: 'EXPOSURE', exposureEv: 0.18 },
      { kind: 'WHITE_BALANCE', temperature: 7, tint: -4 },
      { kind: 'BASIC_TONE', brightness: 3, contrast: 8, highlights: -12, shadows: 9,
        whites: 4, blacks: -3, dehaze: 5 },
      { kind: 'MASTER_CURVE', points: [{ input: 0, output: 0 }, { input: 0.4, output: 0.43 },
        { input: 0.75, output: 0.78 }, { input: 1, output: 1 }] },
      { kind: 'HSL', channels: hslChannels({ hue: 3, saturation: 5, lightness: 2 }) },
      { kind: 'COLOR_GRADING', shadows: { hue: 215, saturation: 5, lightness: -2 },
        midtones: { hue: 30, saturation: 3, lightness: 1 },
        highlights: { hue: 48, saturation: 4, lightness: 2 }, balance: 4, blending: 55 },
      { kind: 'RGB_CURVES', red: [{ input: 0, output: 0 }, { input: 0.5, output: 0.515 }, { input: 1, output: 1 }],
        green: identityCurve(), blue: [{ input: 0, output: 0 }, { input: 0.5, output: 0.49 }, { input: 1, output: 1 }] },
      { kind: 'SATURATION', saturation: 5, vibrance: 8 },
      { kind: 'VIGNETTE', amount: -8, midpoint: 52, roundness: 5 },
      { kind: 'SPATIAL_DETAIL', texture: 8, clarity: 6, sharpening: 7, noiseReduction: 5 },
      { kind: 'CUBE_LUT', data: cubeData(true), strength: 0.03 },
      { kind: 'GRADIENT_SMOOTHING', strength: 8 },
      { kind: 'SOFT_GLOW', strength: 6 },
      { kind: 'HIGHLIGHT_BLOOM', strength: 6 }
    ];
    const expectedKinds = Graph.nodeCapabilities().map(item => item.kind).sort();
    assert.deepEqual(nodes.map(item => item.kind).sort(), expectedKinds);
    const f16 = decode(Graph.renderF16(source, 32, 4, nodes));
    const float32Once = decode(Graph.quantizeFloat32(Graph.renderFloat32(source, 32, 4, nodes)));
    const errors = [];
    for (let index = 0; index < f16.length; index += 1) {
      if (index % 4 === 3) {
        assert.equal(f16[index], float32Once[index]);
      } else {
        errors.push(Math.abs(f16[index] - float32Once[index]));
      }
    }
    errors.sort((left, right) => left - right);
    const maximum = errors.at(-1);
    const p99 = errors[Math.floor((errors.length - 1) * 0.99)];
    context.diagnostic(JSON.stringify({ boundaries: nodes.length, maximum, p99 }));
    // 冻结当前 14 类节点 + 4× 超白夹具的实测值；算法或夹具变化必须带新证据显式评审。
    assert.ok(maximum <= 0.0078125, `maximum ${maximum}`);
    assert.ok(p99 <= 0.001953125, `p99 ${p99}`);
    assert.ok(f16.some((value, index) => index % 4 !== 3 && value < 0));
    assert.ok(f16.some((value, index) => index % 4 !== 3 && value > 1));
  });

  test('中性轴经过八个以上混合节点边界仍不产生可见色偏', context => {
    const values = [];
    for (let index = 0; index < 16; index += 1) {
      const gray = index / 15 * 1.2;
      values.push(gray, gray, gray, 1);
    }
    const source = encode(values);
    const sameCurve = [{ input: 0, output: 0 }, { input: 0.45, output: 0.5 }, { input: 1, output: 1 }];
    const nodes = [
      { kind: 'EXPOSURE', exposureEv: 0.1 },
      { kind: 'WHITE_BALANCE', temperature: 0, tint: 0 },
      { kind: 'BASIC_TONE', brightness: 2, contrast: 5, highlights: -5, shadows: 4,
        whites: 2, blacks: -2, dehaze: 2 },
      { kind: 'MASTER_CURVE', points: sameCurve },
      { kind: 'HSL', channels: hslChannels({ hue: 20, saturation: 25, lightness: 10 }) },
      { kind: 'SATURATION', saturation: 20, vibrance: 30 },
      { kind: 'RGB_CURVES', red: sameCurve, green: sameCurve, blue: sameCurve },
      { kind: 'VIGNETTE', amount: -10, midpoint: 50, roundness: 0 },
      { kind: 'SPATIAL_DETAIL', texture: 8, clarity: 5, sharpening: 6, noiseReduction: 4 }
    ];
    const output = decode(Graph.renderF16(source, 16, 1, nodes));
    let maximumSpread = 0;
    for (let offset = 0; offset < output.length; offset += 4) {
      const spread = Math.max(output[offset], output[offset + 1], output[offset + 2]) -
        Math.min(output[offset], output[offset + 1], output[offset + 2]);
      maximumSpread = Math.max(maximumSpread, spread);
      assert.ok(spread <= 0.002, `${offset / 4}: ${spread}`);
    }
    context.diagnostic(JSON.stringify({ boundaries: nodes.length, maximumNeutralSpread: maximumSpread }));
  });

  test('高光灰阶经过混合节点与每次 F16 量化后仍保持单调且不提前钳制', context => {
    const values = [];
    for (let index = 0; index <= 256; index += 1) {
      const gray = index / 256 * 4;
      values.push(gray, gray, gray, 1);
    }
    const curve = [
      { input: 0, output: 0 },
      { input: 0.4, output: 0.44 },
      { input: 0.75, output: 0.78 },
      { input: 1, output: 1 }
    ];
    const nodes = [
      { kind: 'EXPOSURE', exposureEv: 0.2 },
      { kind: 'WHITE_BALANCE', temperature: 0, tint: 0 },
      { kind: 'BASIC_TONE', brightness: 2, contrast: 8, highlights: -24, shadows: 6,
        whites: -10, blacks: -2, dehaze: 4 },
      { kind: 'MASTER_CURVE', points: curve },
      { kind: 'HSL', channels: hslChannels({ hue: 20, saturation: 25, lightness: 10 }) },
      { kind: 'RGB_CURVES', red: curve, green: curve, blue: curve },
      { kind: 'SATURATION', saturation: 18, vibrance: 25 },
      { kind: 'GRADIENT_SMOOTHING', strength: 20 }
    ];
    const output = decode(Graph.renderF16(encode(values), 257, 1, nodes));
    let largestDecrease = 0;
    for (let offset = 4; offset < output.length; offset += 4) {
      const previous = output[offset - 4];
      const current = output[offset];
      largestDecrease = Math.max(largestDecrease, previous - current);
      assert.ok(current + 0.002 >= previous, `${offset / 4}: ${previous} -> ${current}`);
      assert.ok(Math.abs(output[offset] - output[offset + 1]) <= 0.002);
      assert.ok(Math.abs(output[offset] - output[offset + 2]) <= 0.002);
    }
    assert.ok(output.at(-4) > 1, `highlight ${output.at(-4)}`);
    context.diagnostic(JSON.stringify({
      boundaries: nodes.length,
      largestDecrease,
      finalHighlight: output.at(-4)
    }));
  });
});
