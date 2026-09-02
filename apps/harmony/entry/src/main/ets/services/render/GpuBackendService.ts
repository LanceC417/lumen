import {
  GPU_CPU_REFERENCE_SHADER_VERSION,
  GPU_COMPUTE_DEFAULT_ENABLED,
  cpuOnlyGpuCapabilitySnapshot,
  resolveGpuBackendDecision
} from './GpuBackendMath.ts';
import type {
  GpuBackendDecision,
  GpuCapabilitySnapshot,
  GpuFaultInjection,
  GpuKnownAnswerResult
} from './GpuBackendMath.ts';

/** G1 的进程级熔断边界。当前只提供 CPU-only 默认，不接管任何生产渲染调用。 */
export class GpuBackendService {
  private readonly capability: GpuCapabilitySnapshot;
  private processFused: boolean = false;

  constructor(capability?: GpuCapabilitySnapshot) {
    this.capability = capability === undefined ? cpuOnlyGpuCapabilitySnapshot() : capability;
  }

  decide(requested: boolean = GPU_COMPUTE_DEFAULT_ENABLED,
    selfTest?: GpuKnownAnswerResult, fault: GpuFaultInjection = 'NONE',
    shaderVersion: string = GPU_CPU_REFERENCE_SHADER_VERSION): GpuBackendDecision {
    const decision = resolveGpuBackendDecision({
      requested, capability: this.capability, selfTest, fault,
      processFused: this.processFused, shaderVersion
    });
    if (decision.processFuse) this.processFused = true;
    return decision;
  }

  isProcessFused(): boolean {
    return this.processFused;
  }
}
