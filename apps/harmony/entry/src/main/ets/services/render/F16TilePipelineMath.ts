import { F16AdjustmentGraphMath } from './F16AdjustmentGraphMath.ts';
import type {
  F16AdjustmentNode,
  F16AdjustmentNodeCapability,
  F16RenderFrameContext
} from './F16AdjustmentGraphMath.ts';

export const M3B_DEFAULT_TILE_SIZE: number = 256;
export const M3B_MINIMUM_TILE_SIZE: number = 64;
export const M3B_MAXIMUM_TILE_SIZE: number = 512;
export const M3B_MAXIMUM_FRAME_PIXELS: number = 50_000_000;
export const M3B_MAXIMUM_FRAME_EDGE: number = 32_768;
export const M3B_F16_RGBA_BYTES_PER_PIXEL: number = 8;
export const M3B_FLOAT32_RGBA_BYTES_PER_PIXEL: number = 16;
export const M3B_MAXIMUM_ACTIVE_FLOAT32_RASTERS: number = 4;

export interface F16TileRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface F16TileDescriptor {
  frameWidth: number;
  frameHeight: number;
  core: F16TileRect;
  source: F16TileRect;
  coreOffsetX: number;
  coreOffsetY: number;
  haloPixels: number;
  estimatedWorkingBytes: number;
}

export interface F16TilePlan {
  width: number;
  height: number;
  tileSize: number;
  haloPixels: number;
  fullFrameInputBytes: number;
  fullFrameOutputBytes: number;
  maximumTileWorkingBytes: number;
  storageBoundary: 'F16_TILE_OR_CACHE_ONLY';
  computationBoundary: 'FLOAT32_FUSED_NODE_SEQUENCE';
  tiles: F16TileDescriptor[];
}

export interface F16TileCancelSignal {
  cancelled: boolean;
}

/**
 * M3B-B1 分块合同：F16 只在 tile/cache 存储边界出现，节点序列内部保持 Float32。
 * 邻域节点的 halo 必须累加；只取最大半径会在连续空间算子之间产生块缝。
 */
export function createF16TilePlan(width: number, height: number, nodes: F16AdjustmentNode[],
  tileSize: number = M3B_DEFAULT_TILE_SIZE): F16TilePlan {
  assertFrame(width, height);
  assertTileSize(tileSize);
  const haloPixels = requiredF16TileHalo(nodes);
  const tiles: F16TileDescriptor[] = [];
  let maximumTileWorkingBytes = 0;
  for (let y = 0; y < height; y += tileSize) {
    for (let x = 0; x < width; x += tileSize) {
      const core: F16TileRect = {
        x,
        y,
        width: Math.min(tileSize, width - x),
        height: Math.min(tileSize, height - y)
      };
      const sourceX = Math.max(0, core.x - haloPixels);
      const sourceY = Math.max(0, core.y - haloPixels);
      const sourceRight = Math.min(width, core.x + core.width + haloPixels);
      const sourceBottom = Math.min(height, core.y + core.height + haloPixels);
      const source: F16TileRect = {
        x: sourceX,
        y: sourceY,
        width: sourceRight - sourceX,
        height: sourceBottom - sourceY
      };
      const expandedPixels = source.width * source.height;
      const corePixels = core.width * core.height;
      const estimatedWorkingBytes = expandedPixels * (
        M3B_F16_RGBA_BYTES_PER_PIXEL +
        M3B_FLOAT32_RGBA_BYTES_PER_PIXEL * M3B_MAXIMUM_ACTIVE_FLOAT32_RASTERS
      ) + corePixels * M3B_F16_RGBA_BYTES_PER_PIXEL;
      maximumTileWorkingBytes = Math.max(maximumTileWorkingBytes, estimatedWorkingBytes);
      tiles.push({
        frameWidth: width,
        frameHeight: height,
        core,
        source,
        coreOffsetX: core.x - source.x,
        coreOffsetY: core.y - source.y,
        haloPixels,
        estimatedWorkingBytes
      });
    }
  }
  const frameBytes = width * height * M3B_F16_RGBA_BYTES_PER_PIXEL;
  return {
    width,
    height,
    tileSize,
    haloPixels,
    fullFrameInputBytes: frameBytes,
    fullFrameOutputBytes: frameBytes,
    maximumTileWorkingBytes,
    storageBoundary: 'F16_TILE_OR_CACHE_ONLY',
    computationBoundary: 'FLOAT32_FUSED_NODE_SEQUENCE',
    tiles
  };
}

export function requiredF16TileHalo(nodes: F16AdjustmentNode[]): number {
  const capabilities = F16AdjustmentGraphMath.nodeCapabilities();
  let total = 0;
  for (let nodeIndex = 0; nodeIndex < nodes.length; nodeIndex += 1) {
    const capability = findCapability(capabilities, nodes[nodeIndex].kind);
    if (capability === undefined) throw new Error(`M3B 分块计划包含未知节点：${nodes[nodeIndex].kind}`);
    total += capability.haloPixels;
  }
  return total;
}

/**
 * 只渲染一个带 halo 的输入块并返回 core F16。调用方负责从外部缓存读取 source rect、
 * 按计划写回 core；本函数不持有整帧输入或输出，且不会在节点之间落 F16。
 */
export function renderF16TileReference(sourcePixels: Uint16Array, tile: F16TileDescriptor,
  nodes: F16AdjustmentNode[], cancelSignal?: F16TileCancelSignal): Uint16Array {
  assertTile(tile, sourcePixels.length);
  assertNotCancelled(cancelSignal);
  const context: F16RenderFrameContext = {
    originX: tile.source.x,
    originY: tile.source.y,
    frameWidth: tile.frameWidth,
    frameHeight: tile.frameHeight
  };
  const rendered = F16AdjustmentGraphMath.renderFloat32(
    sourcePixels, tile.source.width, tile.source.height, nodes, context
  );
  assertNotCancelled(cancelSignal);
  const core = new Float32Array(tile.core.width * tile.core.height * 4);
  for (let y = 0; y < tile.core.height; y += 1) {
    const sourceOffset = ((tile.coreOffsetY + y) * tile.source.width + tile.coreOffsetX) * 4;
    const targetOffset = y * tile.core.width * 4;
    core.set(rendered.subarray(sourceOffset, sourceOffset + tile.core.width * 4), targetOffset);
  }
  return F16AdjustmentGraphMath.quantizeFloat32(core);
}

function findCapability(capabilities: F16AdjustmentNodeCapability[],
  kind: string): F16AdjustmentNodeCapability | undefined {
  for (let index = 0; index < capabilities.length; index += 1) {
    if (capabilities[index].kind === kind) return capabilities[index];
  }
  return undefined;
}

function assertFrame(width: number, height: number): void {
  const pixels = width * height;
  if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
    width > M3B_MAXIMUM_FRAME_EDGE || height > M3B_MAXIMUM_FRAME_EDGE ||
    !Number.isSafeInteger(pixels) || pixels > M3B_MAXIMUM_FRAME_PIXELS) {
    throw new Error('M3B 分块帧尺寸无效或超过 50MP 参考上限');
  }
}

function assertTileSize(tileSize: number): void {
  if (!Number.isInteger(tileSize) || tileSize < M3B_MINIMUM_TILE_SIZE ||
    tileSize > M3B_MAXIMUM_TILE_SIZE) {
    throw new Error('M3B tile 边长必须为 64...512 的整数');
  }
}

function assertTile(tile: F16TileDescriptor, sourceLength: number): void {
  assertFrame(tile.frameWidth, tile.frameHeight);
  const source = tile.source;
  const core = tile.core;
  const valid = source.x >= 0 && source.y >= 0 && source.width > 0 && source.height > 0 &&
    source.x + source.width <= tile.frameWidth && source.y + source.height <= tile.frameHeight &&
    core.x >= source.x && core.y >= source.y && core.width > 0 && core.height > 0 &&
    core.x + core.width <= source.x + source.width &&
    core.y + core.height <= source.y + source.height &&
    tile.coreOffsetX === core.x - source.x && tile.coreOffsetY === core.y - source.y &&
    sourceLength === source.width * source.height * 4;
  if (!valid) throw new Error('M3B tile 描述或输入缓冲区无效');
}

function assertNotCancelled(cancelSignal?: F16TileCancelSignal): void {
  if (cancelSignal !== undefined && cancelSignal.cancelled) {
    throw new Error('M3B tile 渲染已取消');
  }
}
