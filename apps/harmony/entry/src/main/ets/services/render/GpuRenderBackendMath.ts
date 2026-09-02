import { F16AdjustmentGraphMath } from './F16AdjustmentGraphMath.ts';
import type {
  F16AdjustmentNode,
  F16RenderFrameContext,
  F16SpatialDetailNode
} from './F16AdjustmentGraphMath.ts';
import type { F16TileDescriptor } from './F16TilePipelineMath.ts';

export const GPU_GLOBAL_NODE_BACKEND_VERSION: string = 'GPU_GLOBAL_EXPOSURE_V1';
export const GPU_SPATIAL_TILE_BACKEND_VERSION: string = 'GPU_SPATIAL_TILE_V1';
export const GPU_DEFAULT_PIXEL_MAX_ERROR: number = 0.002;

export interface GpuExecutionGuard {
  isCancelled: () => boolean;
  startedAtMs: number;
  timeoutMs: number;
  nowMs?: () => number;
}

export interface GpuPixelDiff {
  maximumAbsoluteError: number;
  p99AbsoluteError: number;
  comparedChannels: number;
  mismatchedChannels: number;
  alphaMismatches: number;
}

export interface GpuPixelDiffPolicy {
  maximumAbsoluteError: number;
  p99AbsoluteError: number;
  alphaExact: boolean;
}

export interface GpuGlobalExecutionRequest {
  node: F16AdjustmentNode;
  source: Float32Array;
  width: number;
  height: number;
}

export interface GpuSpatialTileExecutionRequest {
  node: F16SpatialDetailNode;
  source: Float32Array;
  tile: F16TileDescriptor;
  context: F16RenderFrameContext;
}

export type GpuGlobalExecutor = (request: GpuGlobalExecutionRequest) => Float32Array;
export type GpuSpatialTileExecutor = (request: GpuSpatialTileExecutionRequest) => Float32Array;

export interface GpuExecutionResult {
  pixels: Float32Array;
  diff: GpuPixelDiff;
}

/** G2 的首个候选：无邻域、显式线性增益的曝光节点。 */
export function executeGpuGlobalNode(source: Float32Array, width: number, height: number,
  node: F16AdjustmentNode, executor: GpuGlobalExecutor,
  policy: GpuPixelDiffPolicy = defaultGpuPixelDiffPolicy(), guard?: GpuExecutionGuard): GpuExecutionResult {
  if (node.kind !== 'EXPOSURE') throw new Error('G2 GPU 只允许 EXPOSURE 全局节点');
  assertGuard(guard, '开始');
  const before = new Float32Array(source);
  const expected = F16AdjustmentGraphMath.renderFloat32Source(source, width, height, [node]);
  const executorInput = new Float32Array(source);
  const executorBefore = executorInput.slice();
  const actual = executor({ node, source: executorInput, width, height });
  assertGuard(guard, '完成');
  assertUnchanged(source, before);
  assertUnchanged(executorInput, executorBefore);
  const diff = compareGpuPixels(actual, expected, policy);
  assertGpuPixelDiff(diff, policy, 'G2 EXPOSURE');
  return { pixels: new Float32Array(actual), diff };
}

/** G3 的首个空间候选：SPATIAL_DETAIL 只消费计划给出的带 halo 源块并返回 core。 */
export function executeGpuSpatialTile(source: Float32Array, tile: F16TileDescriptor,
  node: F16SpatialDetailNode, executor: GpuSpatialTileExecutor,
  policy: GpuPixelDiffPolicy = defaultGpuPixelDiffPolicy(), guard?: GpuExecutionGuard): GpuExecutionResult {
  if (node.kind !== 'SPATIAL_DETAIL') throw new Error('G3 GPU 空间后端只允许 SPATIAL_DETAIL');
  if (tile.haloPixels < 2) throw new Error('G3 SPATIAL_DETAIL 源块 halo 不足');
  const expectedContext: F16RenderFrameContext = {
    originX: tile.source.x, originY: tile.source.y,
    frameWidth: tile.frameWidth, frameHeight: tile.frameHeight
  };
  assertTileSource(source, tile);
  assertGuard(guard, '开始');
  const before = new Float32Array(source);
  const expectedRaster = F16AdjustmentGraphMath.renderFloat32Source(
    source, tile.source.width, tile.source.height, [node], expectedContext
  );
  const expected = cropCore(expectedRaster, tile);
  const executorInput = new Float32Array(source);
  const executorBefore = executorInput.slice();
  const actual = executor({ node, source: executorInput, tile, context: expectedContext });
  assertGuard(guard, '完成');
  assertUnchanged(source, before);
  assertUnchanged(executorInput, executorBefore);
  const diff = compareGpuPixels(actual, expected, policy);
  assertGpuPixelDiff(diff, policy, 'G3 SPATIAL_DETAIL');
  return { pixels: new Float32Array(actual), diff };
}

export function compareGpuPixels(actual: Float32Array, expected: Float32Array,
  policy: GpuPixelDiffPolicy = defaultGpuPixelDiffPolicy()): GpuPixelDiff {
  if (actual.length !== expected.length || actual.length === 0 || actual.length % 4 !== 0) {
    throw new Error('GPU 对照像素尺寸不一致');
  }
  const errors: number[] = [];
  let mismatchedChannels = 0;
  let alphaMismatches = 0;
  for (let index = 0; index < expected.length; index += 1) {
    if (!Number.isFinite(actual[index]) || !Number.isFinite(expected[index])) {
      throw new Error('GPU 对照产生非有限像素');
    }
    const error = Math.abs(actual[index] - expected[index]);
    errors.push(error);
    if (error > policy.maximumAbsoluteError) mismatchedChannels += 1;
    if (index % 4 === 3 && actual[index] !== expected[index]) alphaMismatches += 1;
  }
  errors.sort((left, right) => left - right);
  const p99Index = Math.min(errors.length - 1, Math.floor(errors.length * 0.99));
  return {
    maximumAbsoluteError: errors[errors.length - 1],
    p99AbsoluteError: errors[p99Index], comparedChannels: expected.length,
    mismatchedChannels, alphaMismatches
  };
}

export function assertGpuPixelDiff(diff: GpuPixelDiff, policy: GpuPixelDiffPolicy,
  label: string): void {
  if (diff.maximumAbsoluteError > policy.maximumAbsoluteError ||
    diff.p99AbsoluteError > policy.p99AbsoluteError ||
    (policy.alphaExact && diff.alphaMismatches > 0)) {
    throw new Error(`${label} CPU/GPU 像素差超过门禁：max=${diff.maximumAbsoluteError},` +
      ` p99=${diff.p99AbsoluteError}, alpha=${diff.alphaMismatches}`);
  }
}

export function defaultGpuPixelDiffPolicy(): GpuPixelDiffPolicy {
  return {
    maximumAbsoluteError: GPU_DEFAULT_PIXEL_MAX_ERROR,
    p99AbsoluteError: GPU_DEFAULT_PIXEL_MAX_ERROR,
    alphaExact: true
  };
}

function cropCore(source: Float32Array, tile: F16TileDescriptor): Float32Array {
  const result = new Float32Array(tile.core.width * tile.core.height * 4);
  for (let y = 0; y < tile.core.height; y += 1) {
    const sourceOffset = ((tile.coreOffsetY + y) * tile.source.width + tile.coreOffsetX) * 4;
    result.set(source.subarray(sourceOffset, sourceOffset + tile.core.width * 4),
      y * tile.core.width * 4);
  }
  return result;
}

function assertTileSource(source: Float32Array, tile: F16TileDescriptor): void {
  if (source.length !== tile.source.width * tile.source.height * 4) {
    throw new Error('G3 GPU 源块尺寸不一致');
  }
}

function assertUnchanged(actual: Float32Array, before: Float32Array): void {
  if (actual.length !== before.length) throw new Error('GPU 执行器修改了输入缓冲区尺寸');
  for (let index = 0; index < actual.length; index += 1) {
    if (actual[index] !== before[index]) throw new Error('GPU 执行器修改了输入缓冲区');
  }
}

function assertGuard(guard: GpuExecutionGuard | undefined, phase: string): void {
  if (guard === undefined) return;
  if (guard.isCancelled()) throw new Error(`GPU 任务已取消（${phase}）`);
  const now = guard.nowMs === undefined ? Date.now() : guard.nowMs();
  if (!Number.isFinite(now) || !Number.isFinite(guard.startedAtMs) ||
    !Number.isFinite(guard.timeoutMs) || guard.timeoutMs < 0 ||
    now - guard.startedAtMs > guard.timeoutMs) {
    throw new Error(`GPU 任务超时（${phase}）`);
  }
}
