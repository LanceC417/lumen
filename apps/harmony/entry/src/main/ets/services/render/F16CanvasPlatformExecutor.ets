import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import type { DocumentColorInputReference } from '../../models/DocumentColorPipeline';
import type { EditorLayer } from '../../models/EditorSession';
import { AdjustmentPipelineService } from './AdjustmentPipelineService';
import {
  F16_BLEND_ADAPTER_VERSION
} from './F16BlendMath';
import {
  planF16CanvasProduction
} from './F16CanvasProductionMath';
import type { F16CanvasProductionPlan } from './F16CanvasProductionMath';
import {
  F16_CANVAS_TILE_EXECUTOR_VERSION,
  renderF16CanvasOutputTileReference
} from './F16CanvasTileExecutorMath';
import { F16_LAYER_COMPOSITE_VERSION } from './F16LayerCompositeMath';
import {
  F16MaskPlatformService
} from './F16MaskPlatformService';
import type { F16MaskPlatformHandle } from './F16MaskPlatformService';
import {
  compileF16LayerRecipe,
  f16LayerRecipeIdentity
} from './F16LayerRecipeMath';
import type { F16AdjustmentNode } from './F16AdjustmentGraphMath';
import { compileF16OutputTonePolicy } from './F16OutputTonePolicyMath';
import { F16TileCacheService } from './F16TileCacheService';
import {
  createF16TileCacheBaseIdentity,
  createF16TileCacheEntryIdentity,
  createF16TilePlan,
  renderF16TileReference
} from './F16TilePipelineMath';
import type { F16TileDescriptor, F16TileRect } from './F16TilePipelineMath';
import { GEOMETRY_TILE_MAPPING_VERSION } from './GeometryMath';
import {
  planGeometryMaskTileSource,
  planGeometryOutputTile,
  transformMaskCoverageTile,
  transformRgbaF16Tile
} from './GeometryMath';
import type { GeometryTilePlan, GeometryTileRect } from './GeometryMath';
import { OUTPUT_GAMUT_MAPPING_VERSION } from './OutputGamutMappingMath';
import { WorkingRasterImageService } from './WorkingRasterImageService';
import { floatToHalf, halfToFloat } from './WorkingColorSpaceMath';

interface ImageSourceHandle {
  source: image.ImageSource;
  file?: fileIo.File;
}

export interface F16CanvasPlatformRequest {
  visibleLayers: EditorLayer[];
  documentWidth: number;
  documentHeight: number;
  outputWidth: number;
  outputHeight: number;
  inputReference: DocumentColorInputReference;
  outputProfileId: string;
  cacheContext?: common.Context;
  isCancelled: () => boolean;
  onTile?: (completed: number, total: number, cacheHits: number) => void;
}

export interface F16CanvasPlatformResult {
  pixels: Uint8Array;
  renderedLayerCount: number;
  tileCount: number;
  cacheHits: number;
  readMode: string;
}

interface SourceDescriptor {
  width: number;
  height: number;
  orientation: number;
}

/** B6 单平面平台链：动态几何/蒙版局部读取 → 配方 tile → 缓存 → M3A → RGBA8 sink。 */
export class F16CanvasPlatformExecutor {
  static async render(request: F16CanvasPlatformRequest): Promise<F16CanvasPlatformResult> {
    F16CanvasPlatformExecutor.assertNotCancelled(request.isCancelled);
    if (request.visibleLayers.length !== 1) {
      // 在打开源文件前先关闭最常见的结构能力缺口。
      throw new Error('F16 B6 生产切片当前只放行单个可见像素图层');
    }
    const layer = request.visibleLayers[0];
    const nodes = compileF16LayerRecipe(layer, AdjustmentPipelineService.fromLayer(layer));
    const handle = F16CanvasPlatformExecutor.openSource(layer.assetUri);
    let resizedPixelMap: image.PixelMap | undefined = undefined;
    let maskHandle: F16MaskPlatformHandle | undefined = undefined;
    try {
      const descriptor = await F16CanvasPlatformExecutor.readSourceDescriptor(handle.source);
      const production = planF16CanvasProduction({
        visibleLayers: request.visibleLayers,
        documentWidth: request.documentWidth,
        documentHeight: request.documentHeight,
        outputWidth: request.outputWidth,
        outputHeight: request.outputHeight,
        source: descriptor
      });
      if (production.maskEnabled) {
        maskHandle = await F16MaskPlatformService.open(
          layer.maskUri === undefined ? '' : layer.maskUri,
          layer.maskWidth,
          layer.maskHeight,
          request.isCancelled
        );
      }
      const tilePlan = createF16TilePlan(production.width, production.height, nodes);
      const policy = compileF16OutputTonePolicy(request.inputReference, nodes);
      const output = F16CanvasPlatformExecutor.allocateOutput(production.width, production.height);
      let resizedAlphaType: image.AlphaType | undefined = undefined;
      if (production.readMode === 'RESIZED_PIXEL_MAP') {
        const decoded = await WorkingRasterImageService.decodeLinearRec2020F16(handle.source, {
          desiredSize: { width: production.width, height: production.height },
          editable: false
        });
        if (decoded.width !== production.width || decoded.height !== production.height) {
          await decoded.pixelMap.release();
          throw new Error('ImageKit 没有返回请求的 F16 预览尺寸');
        }
        resizedPixelMap = decoded.pixelMap;
        resizedAlphaType = (await resizedPixelMap.getImageInfo()).alphaType;
      }
      const baseIdentity = F16CanvasPlatformExecutor.cacheBaseIdentity(
        request, layer, nodes, production, tilePlan.haloPixels, policy.recipePeakGain
      );
      let cacheHits = 0;
      for (let index = 0; index < tilePlan.tiles.length; index += 1) {
        F16CanvasPlatformExecutor.assertNotCancelled(request.isCancelled);
        const tile = tilePlan.tiles[index];
        const geometryPlan = production.geometryMode === 'DYNAMIC_INVERSE' || maskHandle !== undefined
          ? planGeometryOutputTile(
            production.sourceWidth,
            production.sourceHeight,
            production.width,
            production.height,
            tile.source,
            layer.geometry
          ) : undefined;
        const entryIdentity = baseIdentity === '' ? '' : createF16TileCacheEntryIdentity(baseIdentity, tile.core);
        let adjusted = F16CanvasPlatformExecutor.readCache(
          request.cacheContext, entryIdentity, tile.core.width, tile.core.height
        );
        if (adjusted !== undefined) {
          cacheHits += 1;
        } else {
          const sourcePixels = production.readMode === 'DYNAMIC_GEOMETRY_REGION_DECODE'
            ? await F16CanvasPlatformExecutor.decodeGeometryTile(
              handle.source,
              geometryPlan as GeometryTilePlan,
              request.isCancelled
            ) : resizedPixelMap === undefined
              ? await F16CanvasPlatformExecutor.decodeSourceRegion(
                handle.source, tile.source, request.isCancelled
              ) : await F16CanvasPlatformExecutor.readPixelMapRegion(
                resizedPixelMap, resizedAlphaType, tile.source, request.isCancelled
              );
          adjusted = renderF16TileReference(sourcePixels, tile, nodes, {
            cancelled: request.isCancelled()
          });
          F16CanvasPlatformExecutor.writeCache(
            request.cacheContext, entryIdentity, tile.core.width, tile.core.height,
            adjusted, request.isCancelled
          );
        }
        const maskCoverage = maskHandle === undefined ? undefined
          : await F16CanvasPlatformExecutor.decodeMaskCore(
            maskHandle,
            geometryPlan as GeometryTilePlan,
            tile,
            request.isCancelled
          );
        const encoded = renderF16CanvasOutputTileReference([
          {
            pixels: adjusted,
            opacity: layer.opacity,
            blendMode: production.blendMode,
            maskCoverage,
            maskInverted: layer.maskInverted === true,
            maskDensity: layer.maskDensity === undefined ? 1 : layer.maskDensity
          }
        ], tile.core.width, tile.core.height, 'SRGB_D65', policy, request.isCancelled);
        F16CanvasPlatformExecutor.writeOutputTile(output, production.width, tile, encoded.pixels);
        if (request.onTile !== undefined) request.onTile(index + 1, tilePlan.tiles.length, cacheHits);
        await F16CanvasPlatformExecutor.yieldToUi();
      }
      F16CanvasPlatformExecutor.assertNotCancelled(request.isCancelled);
      return {
        pixels: output,
        renderedLayerCount: 1,
        tileCount: tilePlan.tiles.length,
        cacheHits,
        readMode: production.readMode
      };
    } finally {
      if (resizedPixelMap !== undefined) {
        try { await resizedPixelMap.release(); } catch (_error) {}
      }
      if (maskHandle !== undefined) await F16MaskPlatformService.close(maskHandle);
      await F16CanvasPlatformExecutor.closeSource(handle);
    }
  }

  private static async decodeSourceRegion(source: image.ImageSource, rect: GeometryTileRect,
    isCancelled: () => boolean): Promise<Uint16Array> {
    const decoded = await WorkingRasterImageService.decodeLinearRec2020F16(source, {
      desiredRegion: {
        x: rect.x,
        y: rect.y,
        size: { width: rect.width, height: rect.height }
      },
      editable: false,
      cancelSignal: { cancelled: isCancelled() }
    });
    try {
      if (decoded.width !== rect.width || decoded.height !== rect.height) {
        throw new Error('ImageKit F16 区域解码尺寸与 tile 计划不一致');
      }
      const info = await decoded.pixelMap.getImageInfo();
      const buffer = new ArrayBuffer(rect.width * rect.height * 8);
      await decoded.pixelMap.readPixelsToBuffer(buffer);
      F16CanvasPlatformExecutor.assertNotCancelled(isCancelled);
      return F16CanvasPlatformExecutor.toUnpremultiplied(new Uint16Array(buffer), info.alphaType);
    } finally {
      await decoded.pixelMap.release();
    }
  }

  private static async decodeGeometryTile(source: image.ImageSource, plan: GeometryTilePlan,
    isCancelled: () => boolean): Promise<Uint16Array> {
    const regional = plan.source.width === 0 || plan.source.height === 0
      ? new Uint16Array(0)
      : await F16CanvasPlatformExecutor.decodeSourceRegion(source, plan.source, isCancelled);
    F16CanvasPlatformExecutor.assertNotCancelled(isCancelled);
    return transformRgbaF16Tile(regional, plan).pixels;
  }

  private static async decodeMaskCore(handle: F16MaskPlatformHandle, geometry: GeometryTilePlan,
    tile: F16TileDescriptor, isCancelled: () => boolean): Promise<Uint8Array> {
    const maskPlan = planGeometryMaskTileSource(geometry, handle.width, handle.height);
    const regional = await F16MaskPlatformService.readCoverage(handle, maskPlan.source, isCancelled);
    const expanded = transformMaskCoverageTile(regional, maskPlan).coverage;
    const core = new Uint8Array(tile.core.width * tile.core.height);
    for (let y = 0; y < tile.core.height; y += 1) {
      const source = (tile.coreOffsetY + y) * tile.source.width + tile.coreOffsetX;
      core.set(expanded.subarray(source, source + tile.core.width), y * tile.core.width);
    }
    F16CanvasPlatformExecutor.assertNotCancelled(isCancelled);
    return core;
  }

  private static async readPixelMapRegion(pixelMap: image.PixelMap,
    alphaType: image.AlphaType | undefined, rect: F16TileRect,
    isCancelled: () => boolean): Promise<Uint16Array> {
    const buffer = new ArrayBuffer(rect.width * rect.height * 8);
    const area: image.PositionArea = {
      pixels: buffer,
      offset: 0,
      stride: rect.width * 8,
      region: { x: rect.x, y: rect.y, size: { width: rect.width, height: rect.height } }
    };
    await pixelMap.readPixels(area);
    F16CanvasPlatformExecutor.assertNotCancelled(isCancelled);
    return F16CanvasPlatformExecutor.toUnpremultiplied(new Uint16Array(buffer), alphaType);
  }

  private static toUnpremultiplied(pixels: Uint16Array,
    alphaType: image.AlphaType | undefined): Uint16Array {
    if (alphaType !== image.AlphaType.PREMUL) return pixels;
    for (let offset = 0; offset < pixels.length; offset += 4) {
      const alpha = halfToFloat(pixels[offset + 3]);
      if (alpha <= 0) {
        pixels[offset] = 0;
        pixels[offset + 1] = 0;
        pixels[offset + 2] = 0;
        continue;
      }
      pixels[offset] = floatToHalf(halfToFloat(pixels[offset]) / alpha);
      pixels[offset + 1] = floatToHalf(halfToFloat(pixels[offset + 1]) / alpha);
      pixels[offset + 2] = floatToHalf(halfToFloat(pixels[offset + 2]) / alpha);
    }
    return pixels;
  }

  private static writeOutputTile(output: Uint8Array, outputWidth: number,
    tile: F16TileDescriptor, pixels: Uint8Array): void {
    if (pixels.length !== tile.core.width * tile.core.height * 4) {
      throw new Error('F16 输出 tile 缓冲区尺寸无效');
    }
    for (let y = 0; y < tile.core.height; y += 1) {
      const source = y * tile.core.width * 4;
      const target = ((tile.core.y + y) * outputWidth + tile.core.x) * 4;
      output.set(pixels.subarray(source, source + tile.core.width * 4), target);
    }
  }

  private static allocateOutput(width: number, height: number): Uint8Array {
    try {
      return new Uint8Array(new ArrayBuffer(width * height * 4));
    } catch (_error) {
      throw new Error('设备内存不足，无法创建 F16 输出 sink');
    }
  }

  private static cacheBaseIdentity(request: F16CanvasPlatformRequest, layer: EditorLayer,
    nodes: F16AdjustmentNode[], production: F16CanvasProductionPlan, haloPixels: number,
    recipePeakGain: number): string {
    if (request.cacheContext === undefined) return '';
    let sourceIdentity = '';
    try {
      const stat = fileIo.statSync(layer.assetUri);
      sourceIdentity = `${layer.assetUri}|${stat.size}|${stat.mtime}`;
    } catch (_error) {
      return '';
    }
    return createF16TileCacheBaseIdentity({
      sourceIdentity,
      sourceReadIdentity: `${production.readMode}|${production.sourceWidth}x${production.sourceHeight}`,
      geometryIdentity: production.geometryIdentity,
      recipeIdentity: f16LayerRecipeIdentity(nodes),
      colorPipelineIdentity: `LINEAR_REC2020_F16_V2_${request.inputReference}`,
      outputProfileId: request.outputProfileId,
      outputMappingVersion: OUTPUT_GAMUT_MAPPING_VERSION,
      geometryMappingVersion: GEOMETRY_TILE_MAPPING_VERSION,
      blendAdapterVersion: F16_BLEND_ADAPTER_VERSION,
      layerCompositeVersion: F16_LAYER_COMPOSITE_VERSION,
      tileExecutorVersion: F16_CANVAS_TILE_EXECUTOR_VERSION,
      tileSize: 256,
      haloPixels,
      recipePeakGain,
      frameWidth: production.width,
      frameHeight: production.height
    });
  }

  private static readCache(context: common.Context | undefined, identity: string,
    width: number, height: number): Uint16Array | undefined {
    if (context === undefined || identity === '') return undefined;
    const result = F16TileCacheService.read(context, identity, width, height);
    return result.status === 'HIT' ? result.pixels : undefined;
  }

  private static writeCache(context: common.Context | undefined, identity: string,
    width: number, height: number, pixels: Uint16Array, isCancelled: () => boolean): void {
    if (context === undefined || identity === '') return;
    try {
      F16TileCacheService.write(context, identity, width, height, pixels, {
        cancelled: isCancelled()
      });
    } catch (_error) {
      // cache 不是项目事实来源；I/O 失败只能退化为重算，不能倒置已经完成的 tile。
      F16CanvasPlatformExecutor.assertNotCancelled(isCancelled);
    }
  }

  private static async readSourceDescriptor(source: image.ImageSource): Promise<SourceDescriptor> {
    const info = await source.getImageInfo(0);
    let orientationText = '1';
    try { orientationText = await source.getImageProperty(image.PropertyKey.ORIENTATION); } catch (_error) {}
    const orientation = F16CanvasPlatformExecutor.parseOrientation(orientationText);
    const swapsAxes = orientation >= 5 && orientation <= 8;
    return {
      width: swapsAxes ? info.size.height : info.size.width,
      height: swapsAxes ? info.size.width : info.size.height,
      orientation
    };
  }

  private static parseOrientation(value: string): number {
    const normalized = value.trim().toLowerCase();
    if (normalized === '2' || normalized.indexOf('top-right') >= 0) return 2;
    if (normalized === '3' || normalized.indexOf('bottom-right') >= 0) return 3;
    if (normalized === '4' || normalized.indexOf('bottom-left') >= 0) return 4;
    if (normalized === '5' || normalized.indexOf('left-top') >= 0) return 5;
    if (normalized === '6' || normalized.indexOf('right-top') >= 0) return 6;
    if (normalized === '7' || normalized.indexOf('right-bottom') >= 0) return 7;
    if (normalized === '8' || normalized.indexOf('left-bottom') >= 0) return 8;
    return 1;
  }

  private static openSource(uri: string): ImageSourceHandle {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(file.fd);
      if (source !== undefined) return { source, file };
    } catch (_error) {}
    if (file !== undefined) try { fileIo.closeSync(file); } catch (_error) {}
    const source = image.createImageSource(uri);
    if (source === undefined) throw new Error('无法打开 F16 图层素材');
    return { source };
  }

  private static async closeSource(handle: ImageSourceHandle): Promise<void> {
    try { await handle.source.release(); } catch (_error) {}
    if (handle.file !== undefined) try { fileIo.closeSync(handle.file); } catch (_error) {}
  }

  private static assertNotCancelled(isCancelled: () => boolean): void {
    if (isCancelled()) throw new Error('已取消导出');
  }

  private static async yieldToUi(): Promise<void> {
    await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
  }
}
