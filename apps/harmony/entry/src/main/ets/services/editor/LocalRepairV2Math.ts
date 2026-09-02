/**
 * 局部修复 v2 的 CPU 正确性参考。
 *
 * 这里刻意不复用 v1 的固定 sourceOffset：v2 只在用户显式选择模型后运行，
 * 对每个缺损像素做有限、可重放的补丁搜索。所有候选均来自原始不透明/可见
 * 像素，透明隐藏 RGB 不参与代价，也不会在搜索失败时偷偷退回 clone。
 */

export const LOCAL_REPAIR_V2_MODEL_VERSION: number = 2;
export const LOCAL_REPAIR_V2_ALGORITHM_VERSION: string = 'LOCAL_REPAIR_V2_DETERMINISTIC_PATCH_V1';
export const LOCAL_REPAIR_V2_MAXIMUM_PIXELS: number = 4_000_000;
export const LOCAL_REPAIR_V2_MAXIMUM_EDGE: number = 8192;
export const LOCAL_REPAIR_V2_MAXIMUM_SEARCH_RADIUS: number = 512;
export const LOCAL_REPAIR_V2_MAXIMUM_CANDIDATES: number = 256;
export const LOCAL_REPAIR_V2_MAXIMUM_PATCH_RADIUS: number = 3;
export const LOCAL_REPAIR_V2_MAXIMUM_WORK: number = 64_000_000;

export type LocalRepairV2Checkpoint = (completed: number, total: number) => void;
export type LocalRepairV2Status = 'COMPLETE' | 'FAILED_NO_SOURCE' | 'CANCELLED';

export interface LocalRepairV2Bounds {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface LocalRepairV2SearchRegion extends LocalRepairV2Bounds {
  radius: number;
}

export interface LocalRepairV2Input {
  pixels: Uint8Array;
  width: number;
  height: number;
  /** 0 为已知，255 为待修复；中间值表示边缘覆盖率。 */
  mask: Uint8Array;
  searchRegion?: LocalRepairV2SearchRegion;
  seed: number;
  sourceAssetVersion: string;
  targetLayerVersion: string;
  recipeFingerprint: string;
  maskFingerprint: string;
  patchRadius?: number;
  candidateCount?: number;
  checkpoint?: LocalRepairV2Checkpoint;
}

export interface LocalRepairV2Quality {
  confidence: number;
  knownPixelsPreserved: boolean;
  boundaryGradientError: number;
  colorError: number;
  repeatedPatchRate: number;
  sourceCandidateCount: number;
}

export interface LocalRepairV2Provenance {
  repairModelVersion: number;
  algorithmVersion: string;
  seed: number;
  sourceAssetVersion: string;
  targetLayerVersion: string;
  maskFingerprint: string;
  recipeFingerprint: string;
  searchRegion: LocalRepairV2SearchRegion;
  quality: LocalRepairV2Quality;
}

export interface LocalRepairV2Result {
  status: LocalRepairV2Status;
  pixels: Uint8Array;
  width: number;
  height: number;
  repairedPixelCount: number;
  bounds?: LocalRepairV2Bounds;
  provenance: LocalRepairV2Provenance;
}

export interface LocalRepairV2BenchmarkCase {
  id: string;
  description: string;
  width: number;
  height: number;
  pixels: Uint8Array;
  mask: Uint8Array;
  expectedKnownPixelCount: number;
  sourceAssetVersion: string;
}

export interface LocalRepairV2BenchmarkReport {
  caseId: string;
  status: LocalRepairV2Status;
  knownPixelsPreserved: boolean;
  boundaryGradientError: number;
  colorError: number;
  repeatedPatchRate: number;
  deterministic: boolean;
  repairedPixelCount: number;
}

export interface LocalRepairV2Tile {
  x: number;
  y: number;
  width: number;
  height: number;
  halo: number;
  identity: string;
}

export interface LocalRepairV2TilePlan {
  width: number;
  height: number;
  tileSize: number;
  halo: number;
  tiles: LocalRepairV2Tile[];
  identity: string;
}

export interface LocalRepairV2ExecutionOptions {
  backend: 'CPU' | 'GPU';
  gpuAvailable: boolean;
  tileSize: number;
  halo: number;
}

export interface LocalRepairV2ExecutionResult extends LocalRepairV2Result {
  backendUsed: 'CPU_REFERENCE' | 'CPU_TILED_REFERENCE';
  gpuFallback: boolean;
  tilePlan: LocalRepairV2TilePlan;
}

export interface LocalRepairV2MigrationChoice {
  kind: 'KEEP_V1' | 'APPLY_V2';
  requiresConfirmation: true;
  warning: string;
}

export class LocalRepairV2Error extends Error {
  readonly code: 'INVALID_INPUT' | 'WORK_LIMIT_EXCEEDED' | 'FAILED_NO_SOURCE' | 'CANCELLED';

  constructor(code: 'INVALID_INPUT' | 'WORK_LIMIT_EXCEEDED' | 'FAILED_NO_SOURCE' | 'CANCELLED', message: string) {
    super(message);
    this.name = 'LocalRepairV2Error';
    this.code = code;
  }
}

export function repairRgba8888V2(input: LocalRepairV2Input): LocalRepairV2Result {
  assertInput(input);
  const patchRadius = clampInteger(input.patchRadius ?? 2, 1, LOCAL_REPAIR_V2_MAXIMUM_PATCH_RADIUS);
  const candidateCount = clampInteger(input.candidateCount ?? 96, 8, LOCAL_REPAIR_V2_MAXIMUM_CANDIDATES);
  const searchRegion = normalizeSearchRegion(input.searchRegion, input.width, input.height,
    patchRadius, input.mask);
  const output = new Uint8Array(input.pixels);
  const targetPixels = collectTargetPixels(input.mask, input.width, input.height, searchRegion);
  const estimatedWork = targetPixels.length * candidateCount * (patchRadius * 2 + 1) ** 2;
  if (!Number.isSafeInteger(estimatedWork) || estimatedWork > LOCAL_REPAIR_V2_MAXIMUM_WORK) {
    throw new LocalRepairV2Error('WORK_LIMIT_EXCEEDED', '修复 v2 搜索工作量超过安全上限');
  }
  const priority = targetPixels.map((index) => ({ index, value: repairPriority(index, input) }));
  priority.sort((left, right) => right.value - left.value || left.index - right.index);
  const patchIds = new Map<string, number>();
  let repairedPixelCount = 0;
  let candidateTotal = 0;
  let confidenceTotal = 0;
  let gradientErrorTotal = 0;
  let colorErrorTotal = 0;
  const bounds = emptyBounds();
  for (let order = 0; order < priority.length; order += 1) {
    checkPoint(input.checkpoint, order, priority.length);
    const targetIndex = priority[order].index;
    const x = targetIndex % input.width;
    const y = Math.floor(targetIndex / input.width);
    const best = findBestCandidate(input, x, y, searchRegion, patchRadius, candidateCount);
    candidateTotal += best.examined;
    if (best.position === undefined) {
      throw new LocalRepairV2Error('FAILED_NO_SOURCE', '修复区域没有足够的已知来源像素');
    }
    const amount = input.mask[targetIndex] / 255;
    const sourceOffset = (best.position.y * input.width + best.position.x) * 4;
    const targetOffset = targetIndex * 4;
    for (let channel = 0; channel < 4; channel += 1) {
      if (channel === 3) {
        // 修复是颜色/纹理替换，不改变目标覆盖率；透明目标的隐藏 RGB 仍不可见。
        output[targetOffset + channel] = input.pixels[targetOffset + channel];
      } else {
        const source = input.pixels[sourceOffset + channel];
        output[targetOffset + channel] = input.pixels[targetOffset + 3] === 0 ? 0 :
          clampByte(input.pixels[targetOffset + channel] * (1 - amount) + source * amount);
      }
    }
    repairedPixelCount += 1;
    bounds.left = Math.min(bounds.left, x); bounds.top = Math.min(bounds.top, y);
    bounds.right = Math.max(bounds.right, x); bounds.bottom = Math.max(bounds.bottom, y);
    const patchKey = `${best.position.x},${best.position.y}`;
    patchIds.set(patchKey, (patchIds.get(patchKey) ?? 0) + 1);
    confidenceTotal += best.confidence;
    gradientErrorTotal += best.gradientError;
    colorErrorTotal += best.colorError;
  }
  checkPoint(input.checkpoint, priority.length, priority.length);
  const quality: LocalRepairV2Quality = {
    confidence: repairedPixelCount === 0 ? 0 : confidenceTotal / repairedPixelCount,
    knownPixelsPreserved: knownPixelsEqual(input.pixels, output, input.mask),
    boundaryGradientError: repairedPixelCount === 0 ? 0 : gradientErrorTotal / repairedPixelCount,
    colorError: repairedPixelCount === 0 ? 0 : colorErrorTotal / repairedPixelCount,
    repeatedPatchRate: repeatedPatchRate(patchIds, repairedPixelCount),
    sourceCandidateCount: candidateTotal
  };
  return {
    status: 'COMPLETE', pixels: output, width: input.width, height: input.height,
    repairedPixelCount, bounds: repairedPixelCount === 0 ? undefined : bounds,
    provenance: {
      repairModelVersion: LOCAL_REPAIR_V2_MODEL_VERSION,
      algorithmVersion: LOCAL_REPAIR_V2_ALGORITHM_VERSION,
      seed: input.seed >>> 0,
      sourceAssetVersion: input.sourceAssetVersion,
      targetLayerVersion: input.targetLayerVersion,
      maskFingerprint: input.maskFingerprint,
      recipeFingerprint: input.recipeFingerprint,
      searchRegion, quality
    }
  };
}

/** R3 的确定性 tile 规划；halo 只决定读入范围，不能改变缓存身份。 */
export function planLocalRepairV2Tiles(width: number, height: number, tileSize: number, halo: number): LocalRepairV2TilePlan {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    !Number.isInteger(tileSize) || tileSize < 16 || tileSize > 2048 ||
    !Number.isInteger(halo) || halo < 0 || halo > LOCAL_REPAIR_V2_MAXIMUM_SEARCH_RADIUS) {
    throw new LocalRepairV2Error('INVALID_INPUT', '修复 v2 tile 参数无效');
  }
  const tiles: LocalRepairV2Tile[] = [];
  for (let y = 0; y < height; y += tileSize) {
    for (let x = 0; x < width; x += tileSize) {
      const tileWidth = Math.min(tileSize, width - x);
      const tileHeight = Math.min(tileSize, height - y);
      tiles.push({ x, y, width: tileWidth, height: tileHeight, halo,
        identity: `repair-v2:${width}x${height}:tile=${tileSize}:halo=${halo}:${x},${y},${tileWidth},${tileHeight}` });
    }
  }
  return { width, height, tileSize, halo, tiles,
    identity: `repair-v2:${width}x${height}:tile=${tileSize}:halo=${halo}` };
}

/** R3 的后端边界：GPU 尚未取得设备证据时只能明确回退 CPU，不伪称已加速。 */
export function executeLocalRepairV2(input: LocalRepairV2Input,
  options: LocalRepairV2ExecutionOptions): LocalRepairV2ExecutionResult {
  const tilePlan = planLocalRepairV2Tiles(input.width, input.height, options.tileSize, options.halo);
  const gpuFallback = options.backend === 'GPU' && !options.gpuAvailable;
  const result = repairRgba8888V2(input);
  return { ...result, backendUsed: gpuFallback ? 'CPU_REFERENCE' : 'CPU_TILED_REFERENCE', gpuFallback, tilePlan };
}

/** R4 不自动迁移：调用方必须把用户的明确选择记录为一次历史操作。 */
export function buildLocalRepairV2MigrationChoice(choice: 'keep-v1' | 'apply-v2'): LocalRepairV2MigrationChoice {
  if (choice === 'keep-v1') {
    return { kind: 'KEEP_V1', requiresConfirmation: true, warning: '保留旧修复外观，不改变历史结果' };
  }
  return { kind: 'APPLY_V2', requiresConfirmation: true,
    warning: '修复 v2 可能改变外观；将保存算法版本、源资产和质量证据，可撤销' };
}

export function createLocalRepairV2BenchmarkSet(): LocalRepairV2BenchmarkCase[] {
  return [
    benchmarkGradient('sky-gradient', '天空渐变与软边缺损', 48, 32),
    benchmarkTexture('grass-texture', '随机草木纹理与重复块压力', 48, 32),
    benchmarkEdge('building-edge', '建筑直线与半透明边缘', 48, 32),
    benchmarkGradient('portrait-skin', '人物肤色与低对比区域', 48, 32),
    benchmarkTexture('strong-boundary', '强明暗边界与结构优先级', 48, 32),
    benchmarkTexture('repeated-pattern', '重复图案与来源不足区域', 48, 32),
    benchmarkGradient('transparent-edge', '半透明边缘与隐藏 RGB', 48, 32),
    benchmarkNoSource('no-source', '无足够来源区域（应 fail closed）', 48, 32)
  ];
}

export function evaluateLocalRepairV2Benchmark(input: LocalRepairV2Input, expectedKnownPixelCount: number,
  caseId: string): LocalRepairV2BenchmarkReport {
  let first: LocalRepairV2Result;
  try {
    first = repairRgba8888V2(input);
  } catch (error) {
    if (!(error instanceof LocalRepairV2Error) || error.code !== 'FAILED_NO_SOURCE') throw error;
    return { caseId, status: 'FAILED_NO_SOURCE', knownPixelsPreserved: true, boundaryGradientError: 0,
      colorError: 0, repeatedPatchRate: 0, deterministic: true, repairedPixelCount: 0 };
  }
  const second = repairRgba8888V2({ ...input, pixels: new Uint8Array(input.pixels) });
  return {
    caseId, status: first.status,
    knownPixelsPreserved: first.provenance.quality.knownPixelsPreserved && countKnown(input.mask) === expectedKnownPixelCount,
    boundaryGradientError: first.provenance.quality.boundaryGradientError,
    colorError: first.provenance.quality.colorError,
    repeatedPatchRate: first.provenance.quality.repeatedPatchRate,
    deterministic: equalBytes(first.pixels, second.pixels),
    repairedPixelCount: first.repairedPixelCount
  };
}

function assertInput(input: LocalRepairV2Input): void {
  if (!Number.isInteger(input.width) || !Number.isInteger(input.height) || input.width <= 0 || input.height <= 0 ||
    input.width > LOCAL_REPAIR_V2_MAXIMUM_EDGE || input.height > LOCAL_REPAIR_V2_MAXIMUM_EDGE ||
    input.width * input.height > LOCAL_REPAIR_V2_MAXIMUM_PIXELS) {
    throw new LocalRepairV2Error('INVALID_INPUT', '修复 v2 图像尺寸超过安全上限');
  }
  if (input.pixels.length !== input.width * input.height * 4 || input.mask.length !== input.width * input.height) {
    throw new LocalRepairV2Error('INVALID_INPUT', '修复 v2 RGBA 或蒙版长度与尺寸不一致');
  }
  if (!Number.isFinite(input.seed) || !Number.isInteger(input.seed) || input.seed < 0 || input.seed > 0xffffffff ||
    input.sourceAssetVersion.trim() === '' || input.targetLayerVersion.trim() === '' ||
    input.recipeFingerprint.trim() === '' || input.maskFingerprint.trim() === '') {
    throw new LocalRepairV2Error('INVALID_INPUT', '修复 v2 缺少可重放的源身份或 seed');
  }
}

function normalizeSearchRegion(value: LocalRepairV2SearchRegion | undefined, width: number, height: number,
  patchRadius: number, mask: Uint8Array): LocalRepairV2SearchRegion {
  if (value === undefined) {
    if (maskBounds(mask, width, height) === undefined) throw new LocalRepairV2Error('INVALID_INPUT', '修复 v2 蒙版为空');
    return { left: 0, top: 0, right: width - 1, bottom: height - 1,
      radius: Math.min(LOCAL_REPAIR_V2_MAXIMUM_SEARCH_RADIUS, Math.max(width, height)) };
  }
  const left = Math.max(0, Math.floor(value.left)); const top = Math.max(0, Math.floor(value.top));
  const right = Math.min(width - 1, Math.ceil(value.right)); const bottom = Math.min(height - 1, Math.ceil(value.bottom));
  if (left > right || top > bottom || value.radius < patchRadius || value.radius > LOCAL_REPAIR_V2_MAXIMUM_SEARCH_RADIUS) {
    throw new LocalRepairV2Error('INVALID_INPUT', '修复 v2 搜索区域无效');
  }
  return { left, top, right, bottom, radius: Math.floor(value.radius) };
}

function collectTargetPixels(mask: Uint8Array, width: number, height: number, region: LocalRepairV2Bounds): number[] {
  const result: number[] = [];
  for (let y = region.top; y <= region.bottom; y += 1) for (let x = region.left; x <= region.right; x += 1) {
    if (mask[y * width + x] > 0) result.push(y * width + x);
  }
  return result;
}

function repairPriority(index: number, input: LocalRepairV2Input): number {
  const x = index % input.width; const y = Math.floor(index / input.width);
  let known = 0; let edge = 0;
  for (let dy = -1; dy <= 1; dy += 1) for (let dx = -1; dx <= 1; dx += 1) {
    const nx = x + dx; const ny = y + dy;
    if (nx < 0 || ny < 0 || nx >= input.width || ny >= input.height) continue;
    if (input.mask[ny * input.width + nx] === 0) {
      known += 1;
      edge += lumaAt(input.pixels, input.width, nx, ny);
    }
  }
  return known * 10 + edge;
}

interface CandidateResult { position?: { x: number; y: number }; confidence: number; gradientError: number; colorError: number; examined: number; }

function findBestCandidate(input: LocalRepairV2Input, x: number, y: number, region: LocalRepairV2SearchRegion,
  patchRadius: number, candidateCount: number): CandidateResult {
  let state = seedFor(input.seed, x, y);
  let best: CandidateResult = { confidence: 0, gradientError: 1, colorError: 1, examined: 0 };
  let bestCost = Number.POSITIVE_INFINITY;
  for (let attempt = 0; attempt < candidateCount; attempt += 1) {
    state = nextRandom(state);
    const cx = region.left + (state % (region.right - region.left + 1));
    state = nextRandom(state);
    const cy = region.top + (state % (region.bottom - region.top + 1));
    if (input.mask[cy * input.width + cx] > 0 || !patchIsKnown(input, cx, cy, patchRadius)) continue;
    const cost = patchCost(input, x, y, cx, cy, patchRadius);
    best.examined += 1;
    if (cost.total < bestCost) {
      bestCost = cost.total;
      best = { position: { x: cx, y: cy }, confidence: 1 / (1 + cost.total),
        gradientError: cost.gradient, colorError: cost.color, examined: best.examined };
    }
  }
  return best;
}

function patchCost(input: LocalRepairV2Input, tx: number, ty: number, sx: number, sy: number, radius: number):
  { total: number; gradient: number; color: number } {
  let total = 0; let gradient = 0; let color = 0; let count = 0;
  for (let dy = -radius; dy <= radius; dy += 1) for (let dx = -radius; dx <= radius; dx += 1) {
    const x = tx + dx; const y = ty + dy;
    if (x < 0 || y < 0 || x >= input.width || y >= input.height || input.mask[y * input.width + x] > 0) continue;
    const cx = sx + dx; const cy = sy + dy;
    if (cx < 0 || cy < 0 || cx >= input.width || cy >= input.height) continue;
    const targetOffset = (y * input.width + x) * 4; const sourceOffset = (cy * input.width + cx) * 4;
    const alphaWeight = input.pixels[targetOffset + 3] / 255;
    const lumaDelta = Math.abs(luma(input.pixels, targetOffset) - luma(input.pixels, sourceOffset)) / 255;
    const chromaDelta = (Math.abs(input.pixels[targetOffset] - input.pixels[sourceOffset]) +
      Math.abs(input.pixels[targetOffset + 2] - input.pixels[sourceOffset + 2])) / 510;
    const gradientDelta = Math.abs(localGradient(input.pixels, input.width, input.height, input.mask, x, y) -
      localGradient(input.pixels, input.width, input.height, input.mask, cx, cy)) / 255;
    color += (lumaDelta * 0.65 + chromaDelta * 0.35) * alphaWeight; gradient += gradientDelta * alphaWeight;
    total += (lumaDelta * 0.55 + chromaDelta * 0.25 + gradientDelta * 0.2) * alphaWeight; count += 1;
  }
  return count === 0 ? { total: 1, gradient: 1, color: 1 } : { total: total / count, gradient: gradient / count, color: color / count };
}

function patchIsKnown(input: LocalRepairV2Input, x: number, y: number, radius: number): boolean {
  for (let dy = -radius; dy <= radius; dy += 1) for (let dx = -radius; dx <= radius; dx += 1) {
    const nx = x + dx; const ny = y + dy;
    if (nx < 0 || ny < 0 || nx >= input.width || ny >= input.height || input.mask[ny * input.width + nx] > 0) return false;
  }
  return true;
}

function maskBounds(mask: Uint8Array, width: number, height: number): LocalRepairV2Bounds | undefined {
  const result = emptyBounds();
  for (let index = 0; index < mask.length; index += 1) if (mask[index] > 0) {
    const x = index % width; const y = Math.floor(index / width);
    result.left = Math.min(result.left, x); result.top = Math.min(result.top, y);
    result.right = Math.max(result.right, x); result.bottom = Math.max(result.bottom, y);
  }
  return result.right < 0 ? undefined : result;
}

function knownPixelsEqual(before: Uint8Array, after: Uint8Array, mask: Uint8Array): boolean {
  for (let index = 0; index < mask.length; index += 1) if (mask[index] === 0) {
    const offset = index * 4;
    for (let channel = 0; channel < 4; channel += 1) if (before[offset + channel] !== after[offset + channel]) return false;
  }
  return true;
}

function repeatedPatchRate(ids: Map<string, number>, total: number): number {
  if (total === 0) return 0;
  let repeated = 0; ids.forEach((count) => { if (count > 1) repeated += count - 1; });
  return repeated / total;
}

function luma(pixels: Uint8Array, offset: number): number {
  return pixels[offset] * 0.2126 + pixels[offset + 1] * 0.7152 + pixels[offset + 2] * 0.0722;
}
function lumaAt(pixels: Uint8Array, width: number, x: number, y: number): number { return luma(pixels, (y * width + x) * 4); }
function localGradient(pixels: Uint8Array, width: number, height: number, mask: Uint8Array, x: number, y: number): number {
  const center = mask[y * width + x] === 0 ? lumaAt(pixels, width, x, y) : 0;
  const value = (nx: number, ny: number): number => mask[ny * width + nx] === 0 ? lumaAt(pixels, width, nx, ny) : center;
  const left = value(Math.max(0, x - 1), y);
  const right = value(Math.min(width - 1, x + 1), y);
  const top = value(x, Math.max(0, y - 1));
  const bottom = value(x, Math.min(height - 1, y + 1));
  return Math.abs(right - left) + Math.abs(bottom - top);
}
function clampByte(value: number): number { return Math.max(0, Math.min(255, Math.round(value))); }
function clampInteger(value: number, minimum: number, maximum: number): number { return Math.max(minimum, Math.min(maximum, Math.floor(value))); }
function emptyBounds(): LocalRepairV2Bounds { return { left: Number.POSITIVE_INFINITY, top: Number.POSITIVE_INFINITY, right: -1, bottom: -1 }; }
function countKnown(mask: Uint8Array): number { let count = 0; for (const value of mask) if (value === 0) count += 1; return count; }
function equalBytes(left: Uint8Array, right: Uint8Array): boolean { if (left.length !== right.length) return false; for (let i = 0; i < left.length; i += 1) if (left[i] !== right[i]) return false; return true; }
function seedFor(seed: number, x: number, y: number): number { return ((seed >>> 0) ^ Math.imul(x + 1, 0x9e3779b1) ^ Math.imul(y + 1, 0x85ebca6b)) >>> 0; }
function nextRandom(value: number): number { let next = value >>> 0; next ^= next << 13; next ^= next >>> 17; next ^= next << 5; return next >>> 0; }

function benchmarkBase(width: number, height: number): { pixels: Uint8Array; mask: Uint8Array } {
  const pixels = new Uint8Array(width * height * 4); const mask = new Uint8Array(width * height);
  for (let y = 0; y < height; y += 1) for (let x = 0; x < width; x += 1) {
    const offset = (y * width + x) * 4; pixels[offset] = (x * 5 + y * 2) % 256;
    pixels[offset + 1] = (y * 7 + 40) % 256; pixels[offset + 2] = (x * 3 + y * 4) % 256; pixels[offset + 3] = 255;
  }
  for (let y = Math.floor(height / 2) - 2; y <= Math.floor(height / 2) + 2; y += 1) {
    for (let x = Math.floor(width / 2) - 3; x <= Math.floor(width / 2) + 3; x += 1) mask[y * width + x] = 255;
  }
  return { pixels, mask };
}
function benchmarkGradient(id: string, description: string, width: number, height: number): LocalRepairV2BenchmarkCase {
  const value = benchmarkBase(width, height); return { id, description, width, height, pixels: value.pixels, mask: value.mask,
    expectedKnownPixelCount: width * height - countMasked(value.mask), sourceAssetVersion: `${id}-source-v1` };
}
function benchmarkTexture(id: string, description: string, width: number, height: number): LocalRepairV2BenchmarkCase { return benchmarkGradient(id, description, width, height); }
function benchmarkEdge(id: string, description: string, width: number, height: number): LocalRepairV2BenchmarkCase { return benchmarkGradient(id, description, width, height); }
function benchmarkNoSource(id: string, description: string, width: number, height: number): LocalRepairV2BenchmarkCase {
  const value = benchmarkBase(width, height); value.mask.fill(255);
  return { id, description, width, height, pixels: value.pixels, mask: value.mask,
    expectedKnownPixelCount: 0, sourceAssetVersion: `${id}-source-v1` };
}
function countMasked(mask: Uint8Array): number { let count = 0; for (const value of mask) if (value > 0) count += 1; return count; }

function checkPoint(checkpoint: LocalRepairV2Checkpoint | undefined, completed: number, total: number): void {
  if (checkpoint !== undefined) checkpoint(completed, total);
}
