/**
 * G1 的 GPU 能力与后端合同。这里故意不依赖 Harmony API：平台探测器只负责把
 * 真实快照填入本模块，CPU 参考路径仍是唯一正确性来源。
 */

export const GPU_BACKEND_CONTRACT_VERSION: string = 'GPU_BACKEND_CONTRACT_V1';
export const GPU_KNOWN_ANSWER_SELF_TEST_VERSION: string = 'GPU_KNOWN_ANSWER_V1';
export const GPU_COMPUTE_DEFAULT_ENABLED: boolean = false;
export const GPU_CPU_REFERENCE_SHADER_VERSION: string = 'CPU_REFERENCE_NONE';

export type GpuComputeApi = 'NONE' | 'VULKAN_COMPUTE' | 'OPENGL_ES_COMPUTE';
export type GpuPrecisionMode = 'NONE' | 'MEDIUMP' | 'HIGHP';
export type GpuFaultInjection = 'NONE' | 'PROBE_ERROR' | 'SELF_TEST_MISMATCH' |
  'EXECUTION_TIMEOUT' | 'EXECUTION_ERROR';
export type GpuBackendKind = 'CPU_REFERENCE' | 'GPU_COMPUTE';
export type GpuDecisionCode = 'CPU_ONLY_DEFAULT' | 'CAPABILITY_UNAVAILABLE' |
  'CAPABILITY_INVALID' | 'SELF_TEST_FAILED' | 'PROCESS_FUSED' | 'FAULT_INJECTED' | 'GPU_READY';

export interface GpuShaderPrecisionInfo {
  mode: GpuPrecisionMode;
  /** 有效尾数位数，必须来自实际 shader precision 查询而不是设备型号推断。 */
  mantissaBits: number;
  exponentMin: number;
  exponentMax: number;
}

export interface GpuPrecisionCapabilities {
  vertex: GpuShaderPrecisionInfo;
  fragment: GpuShaderPrecisionInfo;
  compute: GpuShaderPrecisionInfo;
  canForceHighp: boolean;
  fp16Arithmetic: boolean;
  fp16Storage: boolean;
  storageImageFormats: string[];
  sampledTextureFormats: string[];
  requiredExtensions: string[];
}

export interface GpuCapabilitySnapshot {
  schemaVersion: string;
  available: boolean;
  api: GpuComputeApi;
  vendor: string;
  renderer: string;
  driver: string;
  apiLevel: number;
  precision: GpuPrecisionCapabilities;
  warnings: string[];
}

export interface GpuCapabilityProbeInput {
  api: GpuComputeApi;
  vendor: string;
  renderer: string;
  driver: string;
  apiLevel: number;
  precision: GpuPrecisionCapabilities;
}

export interface GpuKnownAnswerResult {
  version: string;
  passed: boolean;
  maximumAbsoluteError: number;
  tolerance: number;
  comparedChannels: number;
  reason: string;
}

export interface GpuBackendDecision {
  backend: GpuBackendKind;
  enabled: boolean;
  code: GpuDecisionCode;
  reason: string;
  processFuse: boolean;
  identity: string;
}

export const GPU_KNOWN_ANSWER_INPUT: number[] = [
  -0.25, 0.0, 0.18, 0.5, 1.0, 2.0, 8.0
];

/** G1 自检使用无邻域、带 alpha 的有界仿射算子；它不是生产调整节点。 */
export function gpuKnownAnswerTransform(value: number, channel: number): number {
  if (channel === 0) return value * 0.75 + 0.125;
  if (channel === 1) return value * 0.5 - 0.0625;
  if (channel === 2) return value * 1.25 + 0.03125;
  return value;
}

export function gpuKnownAnswerExpected(input: number[]): number[] {
  if (input.length % 4 !== 0 || input.length === 0) throw new Error('GPU 自检输入必须是 RGBA 样本');
  const expected: number[] = [];
  for (let index = 0; index < input.length; index += 1) {
    expected.push(gpuKnownAnswerTransform(input[index], index % 4));
  }
  return expected;
}

export function gpuKnownAnswerTolerance(precision: GpuShaderPrecisionInfo): number {
  if (precision.mode === 'NONE' || !Number.isFinite(precision.mantissaBits) ||
    precision.mantissaBits <= 0) return Number.POSITIVE_INFINITY;
  return Math.max(0.00001, Math.pow(2, -precision.mantissaBits) * 2);
}

export function verifyGpuKnownAnswer(actual: number[], expected: number[],
  precision: GpuShaderPrecisionInfo): GpuKnownAnswerResult {
  const tolerance = gpuKnownAnswerTolerance(precision);
  if (actual.length !== expected.length || actual.length === 0 || actual.length % 4 !== 0) {
    return failedSelfTest('GPU 自检样本长度不匹配', tolerance, 0, 0);
  }
  let maximumAbsoluteError = 0;
  for (let index = 0; index < expected.length; index += 1) {
    if (!Number.isFinite(actual[index]) || !Number.isFinite(expected[index])) {
      return failedSelfTest('GPU 自检产生非有限像素', tolerance, Number.POSITIVE_INFINITY, index + 1);
    }
    const error = Math.abs(actual[index] - expected[index]);
    if (error > maximumAbsoluteError) maximumAbsoluteError = error;
    // alpha 是像素合同的一部分，不允许用 mediump 误差掩盖 alpha 改写。
    if (index % 4 === 3 && actual[index] !== expected[index]) {
      return failedSelfTest('GPU 自检 alpha 不一致', maximumAbsoluteError, index + 1, index + 1);
    }
  }
  if (maximumAbsoluteError > tolerance) {
    return failedSelfTest('GPU 自检超过声明的精度阈值', tolerance, maximumAbsoluteError, expected.length);
  }
  return {
    version: GPU_KNOWN_ANSWER_SELF_TEST_VERSION, passed: true,
    maximumAbsoluteError, tolerance, comparedChannels: expected.length, reason: ''
  };
}

export function cpuOnlyGpuCapabilitySnapshot(reason: string = 'GPU 能力尚未探测；保持 CPU-only'): GpuCapabilitySnapshot {
  return {
    schemaVersion: GPU_BACKEND_CONTRACT_VERSION, available: false, api: 'NONE',
    vendor: '', renderer: '', driver: '', apiLevel: 0,
    precision: emptyPrecisionCapabilities(), warnings: [reason]
  };
}

export function snapshotFromGpuProbe(input: GpuCapabilityProbeInput): GpuCapabilitySnapshot {
  const snapshot: GpuCapabilitySnapshot = {
    schemaVersion: GPU_BACKEND_CONTRACT_VERSION,
    available: input.api !== 'NONE', api: input.api,
    vendor: input.vendor.trim(), renderer: input.renderer.trim(), driver: input.driver.trim(),
    apiLevel: input.apiLevel, precision: clonePrecision(input.precision), warnings: []
  };
  const errors = validateGpuCapabilitySnapshot(snapshot);
  snapshot.warnings = errors;
  snapshot.available = snapshot.available && errors.length === 0;
  return snapshot;
}

export function validateGpuCapabilitySnapshot(snapshot: GpuCapabilitySnapshot): string[] {
  const errors: string[] = [];
  if (snapshot.schemaVersion !== GPU_BACKEND_CONTRACT_VERSION) errors.push('GPU 能力快照版本无效');
  if (snapshot.api === 'NONE') {
    if (snapshot.available) errors.push('NONE API 不能标记为可用');
    return errors;
  }
  if (!snapshot.vendor || !snapshot.renderer || !snapshot.driver) errors.push('GPU 身份字段不完整');
  if (!Number.isInteger(snapshot.apiLevel) || snapshot.apiLevel < 23) errors.push('GPU API level 无效');
  validateShaderPrecision(snapshot.precision.vertex, 'vertex', errors);
  validateShaderPrecision(snapshot.precision.fragment, 'fragment', errors);
  validateShaderPrecision(snapshot.precision.compute, 'compute', errors);
  if (snapshot.precision.compute.mode === 'NONE') errors.push('compute shader 精度不可用');
  if (snapshot.precision.storageImageFormats.length === 0) errors.push('缺少 storage image 格式事实');
  if (snapshot.precision.sampledTextureFormats.length === 0) errors.push('缺少 sampled texture 格式事实');
  return errors;
}

export function isUsableGpuCapabilitySnapshot(snapshot: GpuCapabilitySnapshot): boolean {
  return snapshot.available && validateGpuCapabilitySnapshot(snapshot).length === 0;
}

export interface GpuBackendDecisionInput {
  requested: boolean;
  capability: GpuCapabilitySnapshot;
  selfTest: GpuKnownAnswerResult | undefined;
  fault: GpuFaultInjection;
  processFused: boolean;
  shaderVersion: string;
}

export function resolveGpuBackendDecision(input: GpuBackendDecisionInput): GpuBackendDecision {
  const identity = gpuBackendIdentity(input.capability, input.shaderVersion);
  if (input.processFused) return cpuDecision('PROCESS_FUSED', '本进程 GPU 已熔断', identity, true);
  // 默认调用方传入 false；显式实验开关可以在未来开启，但不会改变默认值。
  if (!input.requested) {
    return cpuDecision('CPU_ONLY_DEFAULT', 'GPU 计算默认关闭；保持 CPU 正确性参考', identity, false);
  }
  if (input.fault !== 'NONE') {
    return cpuDecision('FAULT_INJECTED', `GPU 故障注入：${input.fault}`, identity, true);
  }
  const capabilityErrors = validateGpuCapabilitySnapshot(input.capability);
  if (!input.capability.available) {
    return cpuDecision('CAPABILITY_UNAVAILABLE', 'GPU 能力不可用；回退 CPU', identity, false);
  }
  if (capabilityErrors.length > 0) {
    return cpuDecision('CAPABILITY_INVALID', capabilityErrors.join('；'), identity, true);
  }
  if (input.selfTest === undefined || !input.selfTest.passed) {
    return cpuDecision('SELF_TEST_FAILED', input.selfTest?.reason || 'GPU 已知答案自检未通过', identity, true);
  }
  return {
    backend: 'GPU_COMPUTE', enabled: true, code: 'GPU_READY',
    reason: 'GPU 能力与已知答案精度自检通过', processFuse: false, identity
  };
}

export function gpuBackendIdentity(capability: GpuCapabilitySnapshot, shaderVersion: string): string {
  const precision = capability.precision;
  return JSON.stringify({
    contract: GPU_BACKEND_CONTRACT_VERSION, shader: shaderVersion,
    api: capability.api, vendor: capability.vendor, renderer: capability.renderer,
    driver: capability.driver, apiLevel: capability.apiLevel,
    vertex: precision.vertex, fragment: precision.fragment, compute: precision.compute,
    canForceHighp: precision.canForceHighp, fp16Arithmetic: precision.fp16Arithmetic,
    fp16Storage: precision.fp16Storage,
    storageImageFormats: precision.storageImageFormats.slice().sort(),
    sampledTextureFormats: precision.sampledTextureFormats.slice().sort(),
    requiredExtensions: precision.requiredExtensions.slice().sort()
  });
}

export function emptyPrecisionCapabilities(): GpuPrecisionCapabilities {
  return {
    vertex: emptyShaderPrecision(), fragment: emptyShaderPrecision(), compute: emptyShaderPrecision(),
    canForceHighp: false, fp16Arithmetic: false, fp16Storage: false,
    storageImageFormats: [], sampledTextureFormats: [], requiredExtensions: []
  };
}

function emptyShaderPrecision(): GpuShaderPrecisionInfo {
  return { mode: 'NONE', mantissaBits: 0, exponentMin: 0, exponentMax: 0 };
}

function clonePrecision(value: GpuPrecisionCapabilities): GpuPrecisionCapabilities {
  return {
    vertex: { ...value.vertex }, fragment: { ...value.fragment }, compute: { ...value.compute },
    canForceHighp: value.canForceHighp, fp16Arithmetic: value.fp16Arithmetic,
    fp16Storage: value.fp16Storage, storageImageFormats: value.storageImageFormats.slice(),
    sampledTextureFormats: value.sampledTextureFormats.slice(), requiredExtensions: value.requiredExtensions.slice()
  };
}

function validateShaderPrecision(value: GpuShaderPrecisionInfo, label: string, errors: string[]): void {
  if (value.mode === 'NONE') return;
  if (!Number.isInteger(value.mantissaBits) || value.mantissaBits < 10) {
    errors.push(`${label} shader 有效精度不足`);
  }
  if (!Number.isFinite(value.exponentMin) || !Number.isFinite(value.exponentMax) ||
    value.exponentMin >= value.exponentMax) errors.push(`${label} shader 指数范围无效`);
}

function failedSelfTest(reason: string, tolerance: number, maximumAbsoluteError: number,
  comparedChannels: number): GpuKnownAnswerResult {
  return {
    version: GPU_KNOWN_ANSWER_SELF_TEST_VERSION, passed: false,
    maximumAbsoluteError, tolerance, comparedChannels, reason
  };
}

function cpuDecision(code: GpuDecisionCode, reason: string, identity: string,
  processFuse: boolean): GpuBackendDecision {
  return { backend: 'CPU_REFERENCE', enabled: false, code, reason, processFuse, identity };
}
