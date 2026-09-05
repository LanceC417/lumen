import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import type { DocumentColorInputReference } from '../../models/DocumentColorPipeline';
import type { EditorLayer } from '../../models/EditorSession';
import { ADJUSTMENT_LAYER_TYPE, GROUP_LAYER_TYPE } from '../../models/EditorLayerTypes';
import { CubeLutRepositoryService } from '../editor/CubeLutRepositoryService';
import { AdjustmentPipelineService } from './AdjustmentPipelineService';
import { F16_BLEND_ADAPTER_VERSION } from './F16BlendMath';
import type { F16BlendMode } from './F16BlendMath';
import {
  planF16CanvasProduction
} from './F16CanvasProductionMath';
import type {
  F16CanvasProductionPlan,
  F16ProductionPixelLayerPlan,
  F16ProductionSourceDescriptor
} from './F16CanvasProductionMath';
import {
  F16_CANVAS_LAYOUT_VERSION,
  f16CanvasLayoutIdentity,
  planF16LayerCanvasTile,
  resampleF16LayerCanvasTile,
  resampleF16LayerMaskCanvasTile
} from './F16CanvasLayoutMath';
import type { F16LayerCanvasTilePlan } from './F16CanvasLayoutMath';
import {
  planF16CanvasMaskTile,
  resampleF16CanvasMaskTile
} from './F16CanvasMaskMath';
import {
  renderF16LayerTreeTileReference
} from './F16CanvasStructureMath';
import type {
  F16StructureAdjustment,
  F16StructureLayer,
  F16StructureMaskTile,
  F16StructurePixelTile
} from './F16CanvasStructureMath';
import {
  F16_CANVAS_TILE_EXECUTOR_VERSION,
  renderF16CanvasFloat32OutputTileReference
} from './F16CanvasTileExecutorMath';
import { F16_LAYER_COMPOSITE_VERSION } from './F16LayerCompositeMath';
import { F16MaskPlatformService } from './F16MaskPlatformService';
import type { F16MaskPlatformHandle } from './F16MaskPlatformService';
import { compileF16LayerRecipe, f16LayerRecipeIdentity } from './F16LayerRecipeMath';
import type { F16AdjustmentNode } from './F16AdjustmentGraphMath';
import { compileF16OutputTonePolicy } from './F16OutputTonePolicyMath';
import { F16TileCacheService } from './F16TileCacheService';
import {
  createF16TileCacheBaseIdentity,
  createF16TileCacheEntryIdentity,
  createF16TilePlan,
  renderF16TileReference,
  requiredF16TileHalo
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
import type { FiniteOutputTonePolicy } from './OutputGamutMappingMath';
import { WorkingRasterImageService } from './WorkingRasterImageService';
import { floatToHalf, halfToFloat } from './WorkingColorSpaceMath';
import type { CubeLutMathData } from './CubeLutMath';
import { orientRgbaF16Region, planExifOrientedRegion } from './ExifOrientationMath';

interface ImageSourceHandle { source: image.ImageSource; file?: fileIo.File; }
interface SourceDescriptor {
  width: number;
  height: number;
  storageWidth: number;
  storageHeight: number;
  orientation: number;
}
interface RecipeRuntime { layer: EditorLayer; nodes: F16AdjustmentNode[]; }
interface PixelRuntime extends RecipeRuntime {
  plan: F16ProductionPixelLayerPlan;
  handle: ImageSourceHandle;
  mask?: F16MaskPlatformHandle;
  cacheBaseIdentity: string;
}
interface PixelTileResult { pixels: Uint16Array; maskCoverage?: Uint8Array; cacheHit: boolean; }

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

/** 完整 M3B 平台执行：图层局部逆映射 → tile 内 Float32 图层树 → 一次 M3A → RGBA8 sink。 */
export class F16CanvasPlatformExecutor {
  static async render(request: F16CanvasPlatformRequest): Promise<F16CanvasPlatformResult> {
    F16CanvasPlatformExecutor.assertNotCancelled(request.isCancelled);
    const recipes = F16CanvasPlatformExecutor.compileRecipes(request.visibleLayers);
    const handles = new Map<string, ImageSourceHandle>();
    const masks = new Map<string, F16MaskPlatformHandle>();
    try {
      const sources = await F16CanvasPlatformExecutor.openPixelSources(
        request.visibleLayers, handles, request.isCancelled
      );
      const production = planF16CanvasProduction({
        visibleLayers: request.visibleLayers,
        documentWidth: request.documentWidth,
        documentHeight: request.documentHeight,
        outputWidth: request.outputWidth,
        outputHeight: request.outputHeight,
        sources
      });
      await F16CanvasPlatformExecutor.openMasks(request.visibleLayers, masks, request.isCancelled);
      const adjustmentNodes = F16CanvasPlatformExecutor.flattenAdjustmentNodes(recipes);
      const tilePlan = createF16TilePlan(production.width, production.height, adjustmentNodes);
      const policy = F16CanvasPlatformExecutor.compileLayerTreeTonePolicy(
        request.inputReference, recipes, request.visibleLayers
      );
      const output = F16CanvasPlatformExecutor.allocateOutput(production.width, production.height);
      const runtimes = F16CanvasPlatformExecutor.createPixelRuntimes(
        production, recipes, handles, masks, request
      );
      const structureAdjustments: F16StructureAdjustment[] = [];
      for (let index = 0; index < recipes.length; index += 1) {
        if (recipes[index].layer.type === ADJUSTMENT_LAYER_TYPE) {
          structureAdjustments.push({ layerId: recipes[index].layer.id, nodes: recipes[index].nodes });
        }
      }
      let cacheHits = 0;
      for (let tileIndex = 0; tileIndex < tilePlan.tiles.length; tileIndex += 1) {
        F16CanvasPlatformExecutor.assertNotCancelled(request.isCancelled);
        const tile = tilePlan.tiles[tileIndex];
        const pixelTiles: F16StructurePixelTile[] = [];
        const maskTiles: F16StructureMaskTile[] = [];
        for (let runtimeIndex = 0; runtimeIndex < runtimes.length; runtimeIndex += 1) {
          const rendered = await F16CanvasPlatformExecutor.renderPixelLayerTile(
            runtimes[runtimeIndex], production, tile.source, request
          );
          pixelTiles.push({ layerId: runtimes[runtimeIndex].layer.id, pixels: rendered.pixels });
          if (rendered.maskCoverage !== undefined) {
            maskTiles.push({ layerId: runtimes[runtimeIndex].layer.id, coverage: rendered.maskCoverage });
          }
          if (rendered.cacheHit) cacheHits += 1;
        }
        await F16CanvasPlatformExecutor.appendStructureMasks(
          request.visibleLayers, masks, production, tile.source, maskTiles, request.isCancelled
        );
        const composedExpanded = renderF16LayerTreeTileReference(
          F16CanvasPlatformExecutor.structureLayers(request.visibleLayers),
          tile.source.width, tile.source.height,
          pixelTiles, maskTiles, structureAdjustments,
          { originX: tile.source.x, originY: tile.source.y,
            frameWidth: production.width, frameHeight: production.height }
        );
        const composedCore = F16CanvasPlatformExecutor.cropFloat32Core(composedExpanded, tile);
        const encoded = renderF16CanvasFloat32OutputTileReference(
          composedCore, tile.core.width, tile.core.height, 'SRGB_D65', policy, request.isCancelled
        );
        F16CanvasPlatformExecutor.writeOutputTile(output, production.width, tile, encoded.pixels);
        if (request.onTile !== undefined) request.onTile(tileIndex + 1, tilePlan.tiles.length, cacheHits);
        await F16CanvasPlatformExecutor.yieldToUi();
      }
      F16CanvasPlatformExecutor.assertNotCancelled(request.isCancelled);
      return {
        pixels: output,
        renderedLayerCount: runtimes.length,
        tileCount: tilePlan.tiles.length,
        cacheHits,
        readMode: 'DYNAMIC_LAYER_REGION_DECODE'
      };
    } finally {
      for (const mask of masks.values()) await F16MaskPlatformService.close(mask);
      for (const handle of handles.values()) await F16CanvasPlatformExecutor.closeSource(handle);
    }
  }

  private static compileRecipes(layers: EditorLayer[]): RecipeRuntime[] {
    const result: RecipeRuntime[] = [];
    for (let index = 0; index < layers.length; index += 1) {
      const layer = layers[index];
      if (layer.type === GROUP_LAYER_TYPE || layer.type === '背景') continue;
      let lutData: CubeLutMathData | undefined = undefined;
      if (layer.lut !== undefined && layer.lut.strength > 0) {
        const document = CubeLutRepositoryService.loadForRender(layer.lut);
        lutData = {
          title: document.title, size: document.size,
          domainMinimum: document.domainMinimum, domainMaximum: document.domainMaximum,
          data: document.data, colorSpaceHint: document.inputColorSpace
        };
      }
      result.push({
        layer,
        nodes: compileF16LayerRecipe(layer, AdjustmentPipelineService.fromLayer(layer), lutData)
      });
    }
    return result;
  }

  private static async openPixelSources(layers: EditorLayer[], handles: Map<string, ImageSourceHandle>,
    isCancelled: () => boolean): Promise<F16ProductionSourceDescriptor[]> {
    const result: F16ProductionSourceDescriptor[] = [];
    for (let index = 0; index < layers.length; index += 1) {
      const layer = layers[index];
      if (layer.type === GROUP_LAYER_TYPE || layer.type === ADJUSTMENT_LAYER_TYPE ||
        layer.type === '背景') continue;
      F16CanvasPlatformExecutor.assertNotCancelled(isCancelled);
      const handle = F16CanvasPlatformExecutor.openSource(layer.assetUri);
      handles.set(layer.id, handle);
      const descriptor = await F16CanvasPlatformExecutor.readSourceDescriptor(handle.source);
      result.push({ layerId: layer.id, width: descriptor.width,
        height: descriptor.height, storageWidth: descriptor.storageWidth,
        storageHeight: descriptor.storageHeight, orientation: descriptor.orientation });
    }
    return result;
  }

  private static async openMasks(layers: EditorLayer[], masks: Map<string, F16MaskPlatformHandle>,
    isCancelled: () => boolean): Promise<void> {
    for (let index = 0; index < layers.length; index += 1) {
      const layer = layers[index];
      if (!F16CanvasPlatformExecutor.maskEnabled(layer)) continue;
      const handle = await F16MaskPlatformService.open(layer.maskUri === undefined ? '' : layer.maskUri,
        layer.maskWidth, layer.maskHeight, isCancelled);
      masks.set(layer.id, handle);
    }
  }

  private static createPixelRuntimes(production: F16CanvasProductionPlan, recipes: RecipeRuntime[],
    handles: Map<string, ImageSourceHandle>, masks: Map<string, F16MaskPlatformHandle>,
    request: F16CanvasPlatformRequest): PixelRuntime[] {
    const result: PixelRuntime[] = [];
    for (let index = 0; index < production.pixelLayers.length; index += 1) {
      const plan = production.pixelLayers[index];
      const recipe = F16CanvasPlatformExecutor.findRecipe(recipes, plan.layer.id);
      const handle = handles.get(plan.layer.id);
      if (recipe === undefined || handle === undefined) throw new Error('F16 像素图层运行时不完整');
      result.push({
        layer: recipe.layer, nodes: recipe.nodes, plan, handle, mask: masks.get(plan.layer.id),
        cacheBaseIdentity: F16CanvasPlatformExecutor.cacheBaseIdentity(request, recipe.layer,
          recipe.nodes, plan, requiredF16TileHalo(recipe.nodes))
      });
    }
    return result;
  }

  private static async renderPixelLayerTile(runtime: PixelRuntime, production: F16CanvasProductionPlan,
    canvas: F16TileRect, request: F16CanvasPlatformRequest): Promise<PixelTileResult> {
    const layout = planF16LayerCanvasTile(production.width, production.height,
      production.documentWidth, production.documentHeight, runtime.layer,
      runtime.plan.rasterWidth, runtime.plan.rasterHeight, canvas,
      requiredF16TileHalo(runtime.nodes));
    if (layout.adjustmentSource.width * layout.adjustmentSource.height > 4_000_000) {
      throw new Error(`F16 图层“${runtime.layer.name}”单 tile 逆映射工作集超过 4MP`);
    }
    if (layout.sample.width === 0 || layout.sample.height === 0) {
      const empty: PixelTileResult = {
        pixels: new Uint16Array(canvas.width * canvas.height * 4), cacheHit: false
      };
      return empty;
    }
    const identity = runtime.cacheBaseIdentity === '' ? '' : createF16TileCacheEntryIdentity(
      `${runtime.cacheBaseIdentity}|${f16CanvasLayoutIdentity(layout)}`, canvas
    );
    let adjusted = F16CanvasPlatformExecutor.readCache(
      request.cacheContext, identity, layout.sample.width, layout.sample.height
    );
    const cacheHit = adjusted !== undefined;
    if (adjusted === undefined) {
      const geometry = planGeometryOutputTile(runtime.plan.sourceWidth, runtime.plan.sourceHeight,
        runtime.plan.rasterWidth, runtime.plan.rasterHeight, layout.adjustmentSource,
        runtime.layer.geometry);
      const source = await F16CanvasPlatformExecutor.decodeGeometryTile(
        runtime.handle.source, geometry, runtime.plan, request.isCancelled
      );
      adjusted = renderF16TileReference(source,
        F16CanvasPlatformExecutor.adjustmentTile(layout), runtime.nodes,
        { cancelled: request.isCancelled() });
      F16CanvasPlatformExecutor.writeCache(request.cacheContext, identity,
        layout.sample.width, layout.sample.height, adjusted, request.isCancelled);
    }
    const pixels = resampleF16LayerCanvasTile(adjusted, layout);
    let maskCoverage: Uint8Array | undefined = undefined;
    if (runtime.mask !== undefined) {
      const geometry = planGeometryOutputTile(runtime.plan.sourceWidth, runtime.plan.sourceHeight,
        runtime.plan.rasterWidth, runtime.plan.rasterHeight, layout.sample, runtime.layer.geometry);
      const maskPlan = planGeometryMaskTileSource(geometry, runtime.mask.width, runtime.mask.height);
      const regional = await F16MaskPlatformService.readCoverage(
        runtime.mask, maskPlan.source, request.isCancelled
      );
      const rasterMask = transformMaskCoverageTile(regional, maskPlan).coverage;
      maskCoverage = resampleF16LayerMaskCanvasTile(rasterMask, layout);
    }
    const result: PixelTileResult = { pixels, maskCoverage, cacheHit };
    return result;
  }

  private static adjustmentTile(layout: F16LayerCanvasTilePlan): F16TileDescriptor {
    return {
      frameWidth: layout.rasterWidth, frameHeight: layout.rasterHeight,
      core: layout.sample, source: layout.adjustmentSource,
      coreOffsetX: layout.sample.x - layout.adjustmentSource.x,
      coreOffsetY: layout.sample.y - layout.adjustmentSource.y,
      haloPixels: Math.max(layout.sample.x - layout.adjustmentSource.x,
        layout.sample.y - layout.adjustmentSource.y),
      estimatedWorkingBytes: 0
    };
  }

  private static async appendStructureMasks(layers: EditorLayer[],
    masks: Map<string, F16MaskPlatformHandle>, production: F16CanvasProductionPlan,
    canvas: F16TileRect, result: F16StructureMaskTile[], isCancelled: () => boolean): Promise<void> {
    for (let index = 0; index < layers.length; index += 1) {
      const layer = layers[index];
      if (layer.type !== GROUP_LAYER_TYPE && layer.type !== ADJUSTMENT_LAYER_TYPE &&
        layer.type !== '背景') continue;
      const handle = masks.get(layer.id);
      if (handle === undefined) continue;
      const plan = planF16CanvasMaskTile(production.width, production.height,
        handle.width, handle.height, canvas);
      const regional = await F16MaskPlatformService.readCoverage(handle, plan.source, isCancelled);
      result.push({ layerId: layer.id, coverage: resampleF16CanvasMaskTile(regional, plan) });
    }
  }

  private static cropFloat32Core(source: Float32Array, tile: F16TileDescriptor): Float32Array {
    if (source.length !== tile.source.width * tile.source.height * 4) {
      throw new Error('F16 图层树隔离缓冲区尺寸无效');
    }
    const result = new Float32Array(tile.core.width * tile.core.height * 4);
    for (let y = 0; y < tile.core.height; y += 1) {
      const from = ((tile.coreOffsetY + y) * tile.source.width + tile.coreOffsetX) * 4;
      result.set(source.subarray(from, from + tile.core.width * 4), y * tile.core.width * 4);
    }
    return result;
  }

  private static async decodeGeometryTile(source: image.ImageSource, plan: GeometryTilePlan,
    sourcePlan: F16ProductionPixelLayerPlan,
    isCancelled: () => boolean): Promise<Uint16Array> {
    const regional = plan.source.width === 0 || plan.source.height === 0
      ? new Uint16Array(0)
      : await F16CanvasPlatformExecutor.decodeSourceRegion(source, plan.source, sourcePlan, isCancelled);
    F16CanvasPlatformExecutor.assertNotCancelled(isCancelled);
    return transformRgbaF16Tile(regional, plan).pixels;
  }

  private static async decodeSourceRegion(source: image.ImageSource, rect: GeometryTileRect,
    sourcePlan: F16ProductionPixelLayerPlan,
    isCancelled: () => boolean): Promise<Uint16Array> {
    const orientationPlan = planExifOrientedRegion(sourcePlan.storageWidth, sourcePlan.storageHeight,
      sourcePlan.orientation, rect);
    const stored = orientationPlan.stored;
    const decoded = await WorkingRasterImageService.decodeLinearRec2020F16(source, {
      desiredRegion: { x: stored.x, y: stored.y,
        size: { width: stored.width, height: stored.height } },
      editable: false, cancelSignal: { cancelled: isCancelled() }
    });
    try {
      if (decoded.width !== stored.width || decoded.height !== stored.height) {
        throw new Error('ImageKit F16 区域解码尺寸与 tile 计划不一致');
      }
      const info = await decoded.pixelMap.getImageInfo();
      const buffer = new ArrayBuffer(stored.width * stored.height * 8);
      await decoded.pixelMap.readPixelsToBuffer(buffer);
      F16CanvasPlatformExecutor.assertNotCancelled(isCancelled);
      const pixels = F16CanvasPlatformExecutor.toUnpremultiplied(new Uint16Array(buffer), info.alphaType);
      return orientRgbaF16Region(pixels, orientationPlan);
    } finally {
      await decoded.pixelMap.release();
    }
  }

  private static toUnpremultiplied(pixels: Uint16Array,
    alphaType: image.AlphaType | undefined): Uint16Array {
    if (alphaType !== image.AlphaType.PREMUL) return pixels;
    for (let offset = 0; offset < pixels.length; offset += 4) {
      const alpha = halfToFloat(pixels[offset + 3]);
      if (alpha <= 0) {
        pixels[offset] = 0; pixels[offset + 1] = 0; pixels[offset + 2] = 0;
      } else {
        pixels[offset] = floatToHalf(halfToFloat(pixels[offset]) / alpha);
        pixels[offset + 1] = floatToHalf(halfToFloat(pixels[offset + 1]) / alpha);
        pixels[offset + 2] = floatToHalf(halfToFloat(pixels[offset + 2]) / alpha);
      }
    }
    return pixels;
  }

  private static cacheBaseIdentity(request: F16CanvasPlatformRequest, layer: EditorLayer,
    nodes: F16AdjustmentNode[], plan: F16ProductionPixelLayerPlan, haloPixels: number): string {
    if (request.cacheContext === undefined) return '';
    let sourceIdentity = '';
    try {
      const stat = fileIo.statSync(layer.assetUri);
      sourceIdentity = `${layer.assetUri}|${stat.size}|${stat.mtime}`;
    } catch (_error) { return ''; }
    const transformIdentity = JSON.stringify({ x: layer.x, y: layer.y, width: layer.width,
      height: layer.height, rotation: layer.rotation, scaleX: layer.scaleX, scaleY: layer.scaleY });
    const recipePolicy = compileF16OutputTonePolicy(request.inputReference, nodes);
    return createF16TileCacheBaseIdentity({
      sourceIdentity,
      sourceReadIdentity: `${plan.readMode}|${plan.sourceWidth}x${plan.sourceHeight}|storage=${
        plan.storageWidth}x${plan.storageHeight}|orientation=${plan.orientation}|${
        F16_CANVAS_LAYOUT_VERSION}|${transformIdentity}`,
      geometryIdentity: plan.geometryIdentity,
      recipeIdentity: f16LayerRecipeIdentity(nodes),
      colorPipelineIdentity: `LINEAR_REC2020_F16_V3_${request.inputReference}`,
      outputProfileId: request.outputProfileId,
      outputMappingVersion: OUTPUT_GAMUT_MAPPING_VERSION,
      geometryMappingVersion: GEOMETRY_TILE_MAPPING_VERSION,
      blendAdapterVersion: F16_BLEND_ADAPTER_VERSION,
      layerCompositeVersion: F16_LAYER_COMPOSITE_VERSION,
      tileExecutorVersion: F16_CANVAS_TILE_EXECUTOR_VERSION,
      tileSize: 256, haloPixels, recipePeakGain: recipePolicy.recipePeakGain,
      frameWidth: request.outputWidth, frameHeight: request.outputHeight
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
      F16TileCacheService.write(context, identity, width, height, pixels, { cancelled: isCancelled() });
    } catch (_error) { F16CanvasPlatformExecutor.assertNotCancelled(isCancelled); }
  }

  private static flattenAdjustmentNodes(recipes: RecipeRuntime[]): F16AdjustmentNode[] {
    const result: F16AdjustmentNode[] = [];
    for (let index = 0; index < recipes.length; index += 1) {
      if (recipes[index].layer.type === ADJUSTMENT_LAYER_TYPE) result.push(...recipes[index].nodes);
    }
    return result;
  }

  /** 像素层是并行合成关系，不能把各层配方误当成一条串行节点链来估计 display 肩部。 */
  private static compileLayerTreeTonePolicy(reference: DocumentColorInputReference,
    recipes: RecipeRuntime[], allLayers?: EditorLayer[]): FiniteOutputTonePolicy {
    if (reference === 'SCENE_REFERRED') return { reference, recipePeakGain: 1 };
    let pixelPeak = 1;
    const adjustments: F16AdjustmentNode[] = [];
    // 祖先组不出现在 recipes 里（组本身没有配方），必须用图层表解析 parentGroupId，
    // 否则零不透明度的父组会被当作“找不到父层”而放行。隐藏的组已在上游被过滤，
    // 其子层同样不会进入 recipes，因此这里只需覆盖“可见但不透明度为 0”的组。
    const byId = new Map<string, EditorLayer>();
    if (allLayers !== undefined) {
      for (let index = 0; index < allLayers.length; index += 1) {
        byId.set(allLayers[index].id, allLayers[index]);
      }
    }
    for (let index = 0; index < recipes.length; index += 1) {
      byId.set(recipes[index].layer.id, recipes[index].layer);
    }
    for (let index = 0; index < recipes.length; index += 1) {
      // 不参与合成的图层不能影响全帧高光肩部：不透明度为 0、被隐藏，或位于
      // 零不透明度/隐藏的祖先组内时，其配方对输出像素的贡献严格为 0。
      if (!F16CanvasPlatformExecutor.contributesToOutput(recipes[index].layer, byId)) continue;
      if (recipes[index].layer.type === ADJUSTMENT_LAYER_TYPE) {
        adjustments.push(...recipes[index].nodes);
      } else {
        pixelPeak = Math.max(pixelPeak,
          compileF16OutputTonePolicy(reference, recipes[index].nodes).recipePeakGain);
      }
    }
    const adjustmentPeak = compileF16OutputTonePolicy(reference, adjustments).recipePeakGain;
    const recipePeakGain = pixelPeak * adjustmentPeak;
    if (!Number.isFinite(recipePeakGain) || recipePeakGain > 65504) {
      throw new Error('F16 图层树输出配方峰值无法表示');
    }
    return { reference, recipePeakGain };
  }

  /** 沿 parentGroupId 向上判断有效贡献；缺失父组的旧工程等价于根图层。 */
  private static contributesToOutput(layer: EditorLayer, byId: Map<string, EditorLayer>): boolean {
    let current: EditorLayer | undefined = layer;
    let depth = 0;
    while (current !== undefined && depth <= 64) {
      if (current.visible === false) return false;
      if (Number.isFinite(current.opacity) && current.opacity <= 0) return false;
      const parentId = current.parentGroupId;
      if (parentId === undefined || parentId === '') return true;
      current = byId.get(parentId);
      depth += 1;
    }
    return true;
  }

  private static findRecipe(recipes: RecipeRuntime[], layerId: string): RecipeRuntime | undefined {
    for (let index = 0; index < recipes.length; index += 1) {
      if (recipes[index].layer.id === layerId) return recipes[index];
    }
    return undefined;
  }

  private static structureLayers(layers: EditorLayer[]): F16StructureLayer[] {
    const result: F16StructureLayer[] = [];
    for (let index = 0; index < layers.length; index += 1) {
      const layer = layers[index];
      result.push({
        id: layer.id, type: layer.type, visible: layer.visible,
        parentGroupId: layer.parentGroupId, opacity: layer.opacity,
        blendMode: layer.blendMode as F16BlendMode,
        clipToBelow: layer.clipToBelow, color: layer.color,
        maskInverted: layer.maskInverted, maskDensity: layer.maskDensity
      });
    }
    return result;
  }

  private static maskEnabled(layer: EditorLayer): boolean {
    if (layer.maskEnabled === true) return true;
    return layer.maskEnabled === undefined && layer.maskUri !== undefined && layer.maskUri.trim() !== '';
  }

  private static writeOutputTile(output: Uint8Array, outputWidth: number,
    tile: F16TileDescriptor, pixels: Uint8Array): void {
    if (pixels.length !== tile.core.width * tile.core.height * 4) throw new Error('F16 输出 tile 尺寸无效');
    for (let y = 0; y < tile.core.height; y += 1) {
      const source = y * tile.core.width * 4;
      const target = ((tile.core.y + y) * outputWidth + tile.core.x) * 4;
      output.set(pixels.subarray(source, source + tile.core.width * 4), target);
    }
  }

  private static allocateOutput(width: number, height: number): Uint8Array {
    try { return new Uint8Array(new ArrayBuffer(width * height * 4)); }
    catch (_error) { throw new Error('设备内存不足，无法创建 F16 输出 sink'); }
  }

  private static async readSourceDescriptor(source: image.ImageSource): Promise<SourceDescriptor> {
    const info = await source.getImageInfo(0);
    let orientationText = '1';
    try { orientationText = await source.getImageProperty(image.PropertyKey.ORIENTATION); } catch (_error) {}
    const orientation = F16CanvasPlatformExecutor.parseOrientation(orientationText);
    const swapsAxes = orientation >= 5 && orientation <= 8;
    return { width: swapsAxes ? info.size.height : info.size.width,
      height: swapsAxes ? info.size.width : info.size.height,
      storageWidth: info.size.width, storageHeight: info.size.height, orientation };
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
