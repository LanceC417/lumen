/** G4 设备证据与导出放行判据。纯函数只评估真实 runner 上传的样本，不伪造设备结果。 */

export type GpuG4ThermalState = 'NOMINAL' | 'FAIR' | 'SERIOUS' | 'CRITICAL';
export type GpuG4Status = 'PASS' | 'BLOCKED';

export interface GpuG4RunSample {
  id: string;
  durationMs: number;
  peakWorkingBytes: number;
  thermalState: GpuG4ThermalState;
  energyMah: number;
  cancellationLatencyMs: number;
  completed: boolean;
  cancelled: boolean;
  outputHash: string;
}

export interface GpuG4Policy {
  minimumCompletedRuns: number;
  maximumDurationMs: number;
  maximumWorkingBytes: number;
  maximumEnergyMah: number;
  maximumCancellationLatencyMs: number;
  maximumThermalState: GpuG4ThermalState;
}

export interface GpuG4EvidenceReport {
  status: GpuG4Status;
  reasons: string[];
  completedRuns: number;
  maximumDurationMs: number;
  maximumWorkingBytes: number;
  maximumEnergyMah: number;
  maximumCancellationLatencyMs: number;
  thermalStates: GpuG4ThermalState[];
  stableOutputHash: boolean;
}

export interface GpuExportDecision {
  backend: 'CPU_REFERENCE' | 'GPU_COMPUTE';
  enabled: boolean;
  reason: string;
  evidenceStatus: GpuG4Status;
}

const THERMAL_ORDER: GpuG4ThermalState[] = ['NOMINAL', 'FAIR', 'SERIOUS', 'CRITICAL'];

export function evaluateGpuG4Evidence(samples: GpuG4RunSample[], policy: GpuG4Policy): GpuG4EvidenceReport {
  const reasons: string[] = [];
  const completed = samples.filter(sample => sample.completed && !sample.cancelled);
  const finiteSamples = samples.filter(sample => Number.isFinite(sample.durationMs) &&
    Number.isFinite(sample.peakWorkingBytes) && Number.isFinite(sample.energyMah) &&
    Number.isFinite(sample.cancellationLatencyMs));
  if (completed.length < policy.minimumCompletedRuns) reasons.push('完成样本数量不足');
  if (finiteSamples.length !== samples.length) reasons.push('设备证据包含非有限指标');
  const maximumDurationMs = maximum(samples.map(sample => sample.durationMs));
  const maximumWorkingBytes = maximum(samples.map(sample => sample.peakWorkingBytes));
  const maximumEnergyMah = maximum(samples.map(sample => sample.energyMah));
  const maximumCancellationLatencyMs = maximum(samples.map(sample => sample.cancellationLatencyMs));
  const thermalStates = samples.map(sample => sample.thermalState);
  if (maximumDurationMs > policy.maximumDurationMs) reasons.push('长任务耗时超过导出门禁');
  if (maximumWorkingBytes > policy.maximumWorkingBytes) reasons.push('峰值工作内存超过导出门禁');
  if (maximumEnergyMah > policy.maximumEnergyMah) reasons.push('能耗超过导出门禁');
  if (maximumCancellationLatencyMs > policy.maximumCancellationLatencyMs) reasons.push('取消延迟超过导出门禁');
  if (thermalStates.some(state => THERMAL_ORDER.indexOf(state) > THERMAL_ORDER.indexOf(policy.maximumThermalState))) {
    reasons.push('热状态超过导出门禁');
  }
  const hashes = completed.map(sample => sample.outputHash).filter(hash => hash !== '');
  const stableOutputHash = hashes.length > 0 && hashes.every(hash => hash === hashes[0]);
  if (!stableOutputHash) reasons.push('完成样本输出哈希不稳定');
  return {
    status: reasons.length === 0 ? 'PASS' : 'BLOCKED', reasons, completedRuns: completed.length,
    maximumDurationMs, maximumWorkingBytes, maximumEnergyMah, maximumCancellationLatencyMs,
    thermalStates, stableOutputHash
  };
}

/** 导出默认 CPU；即使预览证据通过，G4 未通过也不能把导出切到 GPU。 */
export function resolveGpuExportDecision(requestedGpu: boolean, backendReady: boolean,
  evidence: GpuG4EvidenceReport): GpuExportDecision {
  if (!requestedGpu) return { backend: 'CPU_REFERENCE', enabled: false, reason: '导出默认使用 CPU 正确性参考', evidenceStatus: evidence.status };
  if (!backendReady) return { backend: 'CPU_REFERENCE', enabled: false, reason: 'GPU 后端未通过能力与自检', evidenceStatus: evidence.status };
  if (evidence.status !== 'PASS') return { backend: 'CPU_REFERENCE', enabled: false, reason: 'GPU 导出证据未通过，回退 CPU', evidenceStatus: evidence.status };
  return { backend: 'GPU_COMPUTE', enabled: true, reason: 'GPU 导出已通过 G4 精度、内存、热稳定与取消证据', evidenceStatus: evidence.status };
}

function maximum(values: number[]): number {
  return values.length === 0 ? 0 : Math.max(...values);
}
