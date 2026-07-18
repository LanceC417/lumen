import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { PanoramaControlPoint, WorkflowExecutionEnvelope } from '../../models/LandscapeWorkflow';
import {
  EngineCheckpointState,
  WorkflowExecutionError,
  WorkflowExecutionRuntimeService,
  WorkflowRawRasterStore as RawRasterStore
} from './WorkflowExecutionRuntimeService';
import { WorkflowExecutionResult } from './WorkflowExecutionContracts';
import {
  LumaThumbnail,
  PreparedRaster,
  RasterDescriptor,
  RasterFrame,
  WorkflowRasterService
} from './WorkflowRasterService';
import {
  calculateWorkflowPanoramaBounds,
  classifyWorkflowPanoramaAxis,
  planWorkflowStripe,
  WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS
} from './WorkflowStripeMath';
import {
  PanoramaAlignmentManifest,
  PanoramaManifestPair,
  PanoramaManifestSeam,
  PanoramaManifestSource,
  PanoramaRawCrop
} from './WorkflowExecutionManifests';
import {
  buildPanoramaSeamPath,
  calculatePanoramaTransformBounds,
  estimatePanoramaPreparedPair,
  invertPanoramaTransform,
  panoramaPhotometricGains,
  panoramaSeamCurrentWeight,
  panoramaTransformPoint,
  preparePanoramaFeatures,
  rotatePanoramaPoses,
  scalePanoramaPose,
  solvePanoramaGraph,
  PanoramaChannelStatistics,
  PanoramaGraphEdge,
  PanoramaGraphSolution,
  PanoramaPairEstimate,
  PanoramaPoint,
  PanoramaPointMatch,
  PanoramaPreparedFeatures,
  PanoramaSeamPath,
  PanoramaSimilarityTransform,
  PanoramaTransformBounds
} from './PanoramaAlignmentMath';

const MAX_PANORAMA_PIXELS: number = WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS;
// 大图融合按固定行数主动让出事件循环，避免长时间独占 ArkTS 执行线程。
const ROWS_PER_YIELD: number = 16;

interface PanoramaGraphAttempt {
  referenceIndex: number;
  currentIndex: number;
  estimate: PanoramaPairEstimate;
}

interface PanoramaWarpStore {
  frameIndex: number;
  store: RawRasterStore;
  pose: PanoramaSimilarityTransform;
  inversePose: PanoramaSimilarityTransform;
  bounds: PanoramaTransformBounds;
  gains: PanoramaChannelStatistics;
  seam?: PanoramaSeamPath;
}

/**
 * 全景专项执行器。
 *
 * 特征准备、图优化、投影、接缝融合与可复核清单集中在此处；共享解码、方向和
 * 条带 PNG 基础设施统一复用 WorkflowRasterService。
 */
export class PanoramaWorkflowService {
  static async executePanorama(context: common.Context, envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState): Promise<WorkflowExecutionResult> {
    return PanoramaWorkflowService.executePanoramaGraphStriped(context, envelope, state);
  }

  /**
   * 新全景执行路径：特征/RANSAC 只在有界缩略图上建图，所有原图先独立落 scratch，随后
   * 在全局相似姿态中逐条带逆向采样。输出尺寸可以超过内存上限，但任一时刻不常驻整张全景。
   */
  static async executePanoramaGraphStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    state: EngineCheckpointState
  ): Promise<WorkflowExecutionResult> {
    const prepared = await WorkflowRasterService.preparePanoramaRaster(context, envelope, state);
    const referenceIndex = WorkflowRasterService.referenceIndex(envelope, prepared);
    const attempts: PanoramaGraphAttempt[] = [];
    const edges: PanoramaGraphEdge[] = [];
    const featureSets: PanoramaPreparedFeatures[] = [];
    for (let featureIndex = 0; featureIndex < prepared.thumbnails.length; featureIndex += 1) {
      featureSets.push(preparePanoramaFeatures(prepared.thumbnails[featureIndex]));
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
    }
    const pairIndices = PanoramaWorkflowService.panoramaCandidatePairs(prepared, envelope.task.parameters.panoramaControlPoints);
    for (let pairIndex = 0; pairIndex < pairIndices.length; pairIndex += 1) {
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      const referenceFrameIndex = pairIndices[pairIndex][0];
      const currentFrameIndex = pairIndices[pairIndex][1];
      const manualMatches = PanoramaWorkflowService.panoramaManualMatches(
        prepared, envelope.task.parameters.panoramaControlPoints,
        referenceFrameIndex, currentFrameIndex
      );
      const estimate = estimatePanoramaPreparedPair(
        featureSets[referenceFrameIndex], featureSets[currentFrameIndex], manualMatches
      );
      attempts.push({ referenceIndex: referenceFrameIndex, currentIndex: currentFrameIndex, estimate });
      if (estimate.rejectedReason === '') {
        edges.push({
          referenceIndex: referenceFrameIndex,
          currentIndex: currentFrameIndex,
          transform: estimate.transform,
          score: estimate.score,
          confidence: estimate.confidence,
          overlapRatio: estimate.overlapRatio,
          matchCount: estimate.matchCount,
          inlierCount: estimate.inlierCount,
          medianResidual: estimate.medianResidual,
          p95Residual: estimate.p95Residual,
          textureScore: estimate.textureScore,
          rejectedReason: estimate.rejectedReason,
          inliers: estimate.inliers
        });
      }
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'features', pairIndex + 1, pairIndices.length,
        `已检查 ${pairIndex + 1} / ${pairIndices.length} 组候选重叠`,
        WorkflowRasterService.assetIds(envelope), [], state
      );
    }
    if (edges.length < prepared.descriptors.length - 1) {
      throw new WorkflowExecutionError(
        'PANORAMA_OVERLAP_GRAPH_DISCONNECTED',
        `只找到 ${edges.length} 组可靠重叠，${prepared.descriptors.length} 张素材无法连成完整全景；` +
        '请移除低纹理/重复纹理画面，或在配方中添加至少两对有效控制点',
        true
      );
    }
    let solution: PanoramaGraphSolution;
    try {
      solution = solvePanoramaGraph(
        prepared.descriptors.length, edges, referenceIndex,
        prepared.thumbnails.map((item: LumaThumbnail): number => item.width),
        prepared.thumbnails.map((item: LumaThumbnail): number => item.height)
      );
    } catch (error) {
      throw new WorkflowExecutionError(
        'PANORAMA_GLOBAL_SOLVE_FAILED',
        `全景重叠图无法完成全局求解：${(error as Error).message}。` +
        '请检查素材顺序、近景视差和重复纹理，必要时添加控制点',
        true
      );
    }
    const horizonDegrees = envelope.task.parameters.panoramaHorizonDegrees ?? 0;
    const thumbnailPoses = rotatePanoramaPoses(solution.poses, horizonDegrees * Math.PI / 180);
    const targetHeight = prepared.descriptors[referenceIndex].height;
    const coordinateScale = targetHeight / prepared.thumbnails[referenceIndex].height;
    const fullPoses = thumbnailPoses.map((pose: PanoramaSimilarityTransform): PanoramaSimilarityTransform =>
      scalePanoramaPose(pose, coordinateScale));
    const fullWidths = prepared.descriptors.map((descriptor: RasterDescriptor): number =>
      Math.max(1, Math.round(descriptor.width * targetHeight / descriptor.height)));
    const fullHeights = prepared.descriptors.map((_descriptor: RasterDescriptor): number => targetHeight);
    const bounds = calculatePanoramaTransformBounds(fullPoses, fullWidths, fullHeights);
    WorkflowRasterService.assertPixelCount(bounds.width, bounds.height, MAX_PANORAMA_PIXELS, '全景输出');
    await WorkflowExecutionRuntimeService.report(
      context, envelope, 'solve', 1, 1,
      `全局求解完成：${edges.length} 条约束，剔除 ${solution.excludedEdgeCount} 条异常边，` +
      `缩略图中位残差 ${PanoramaWorkflowService.finiteFixed(solution.medianResidual, 2)} px`,
      WorkflowRasterService.assetIds(envelope), [], state
    );

    const scratchPaths: string[] = [];
    const storesByFrame: (RawRasterStore | undefined)[] = new Array(prepared.descriptors.length);
    const statisticsByFrame: (PanoramaChannelStatistics | undefined)[] = new Array(prepared.descriptors.length);
    try {
      for (let orderIndex = 0; orderIndex < solution.renderOrder.length; orderIndex += 1) {
        const frameIndex = solution.renderOrder[orderIndex];
        await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        const frame = await WorkflowRasterService.decodePanoramaFrame(prepared.descriptors[frameIndex], targetHeight);
        WorkflowRasterService.assertStripedDecodeBudget(frame.width, frame.height, '全景单帧');
        const path = WorkflowExecutionRuntimeService.scratchPath(state, `panorama-warp-source-${frameIndex}`, 'rgba');
        scratchPaths.push(path);
        PanoramaWorkflowService.writeRasterFrame(path, frame);
        storesByFrame[frameIndex] = { path, width: frame.width, height: frame.height };
        statisticsByFrame[frameIndex] = PanoramaWorkflowService.panoramaFrameStatistics(frame);
        await WorkflowExecutionRuntimeService.report(
          context, envelope, 'warp', orderIndex + 1, solution.renderOrder.length,
          `已准备 ${orderIndex + 1} / ${solution.renderOrder.length} 张全分辨率 warp 来源`,
          WorkflowRasterService.firstAssetIds(envelope, orderIndex + 1), [], state
        );
      }
      const referenceStatistics = statisticsByFrame[referenceIndex] as PanoramaChannelStatistics;
      const warpStores: PanoramaWarpStore[] = [];
      for (let orderIndex = 0; orderIndex < solution.renderOrder.length; orderIndex += 1) {
        const frameIndex = solution.renderOrder[orderIndex];
        const parentIndex = solution.parentIndices[frameIndex];
        const seam = parentIndex < 0 ? undefined : buildPanoramaSeamPath(
          prepared.thumbnails[parentIndex], prepared.thumbnails[frameIndex],
          thumbnailPoses[parentIndex], thumbnailPoses[frameIndex]
        );
        const pose = fullPoses[frameIndex];
        warpStores.push({
          frameIndex,
          store: storesByFrame[frameIndex] as RawRasterStore,
          pose,
          inversePose: invertPanoramaTransform(pose),
          bounds: calculatePanoramaTransformBounds([pose], [fullWidths[frameIndex]], [fullHeights[frameIndex]]),
          gains: panoramaPhotometricGains(
            referenceStatistics, statisticsByFrame[frameIndex] as PanoramaChannelStatistics
          ),
          seam: seam === undefined ? undefined : PanoramaWorkflowService.scalePanoramaSeam(seam, coordinateScale)
        });
      }
      const rawOutput = WorkflowExecutionRuntimeService.scratchPath(state, 'panorama-graph-result', 'rgba');
      const seamRawOutput = WorkflowExecutionRuntimeService.scratchPath(state, 'panorama-graph-seams', 'rgba');
      scratchPaths.push(rawOutput, seamRawOutput);
      const requestedProjection = envelope.task.parameters.panoramaProjection ?? 'auto';
      const effectiveProjection = requestedProjection === 'auto'
        ? (prepared.descriptors.length > 2 ? 'cylindrical' : 'perspective') : requestedProjection;
      await PanoramaWorkflowService.composePanoramaGraphStriped(
        context, envelope, warpStores, rawOutput, seamRawOutput, bounds,
        effectiveProjection, state
      );
      let deliveredRaw = rawOutput;
      let deliveredSeamRaw = seamRawOutput;
      let crop: PanoramaRawCrop = { x: 0, y: 0, width: bounds.width, height: bounds.height };
      if (envelope.task.parameters.panoramaCropToContent !== false) {
        crop = await PanoramaWorkflowService.findPanoramaRawContent(
          context, envelope, rawOutput, bounds.width, bounds.height, state
        );
        if (crop.x !== 0 || crop.y !== 0 || crop.width !== bounds.width || crop.height !== bounds.height) {
          deliveredRaw = WorkflowExecutionRuntimeService.scratchPath(state, 'panorama-cropped-result', 'rgba');
          deliveredSeamRaw = WorkflowExecutionRuntimeService.scratchPath(state, 'panorama-cropped-seams', 'rgba');
          scratchPaths.push(deliveredRaw, deliveredSeamRaw);
          await PanoramaWorkflowService.copyPanoramaRawCrop(
            context, envelope, rawOutput, deliveredRaw, bounds.width, bounds.height, crop, state
          );
          await PanoramaWorkflowService.copyPanoramaRawCrop(
            context, envelope, seamRawOutput, deliveredSeamRaw, bounds.width, bounds.height, crop, state
          );
        }
      }
      state.width = crop.width;
      state.height = crop.height;
      const outputPath = `${state.outputDirectory}/panorama-${envelope.job.jobId}.png`;
      const seamOutputPath = `${state.outputDirectory}/panorama-seam-map-${envelope.job.jobId}.png`;
      await WorkflowRasterService.writeStripedPng(
        context, envelope, deliveredRaw, outputPath, crop.width, crop.height, state
      );
      await WorkflowRasterService.writeStripedPng(
        context, envelope, deliveredSeamRaw, seamOutputPath, crop.width, crop.height, state
      );
      const manifestPath = PanoramaWorkflowService.writePanoramaAlignmentManifest(
        envelope, prepared, attempts, solution, fullPoses, warpStores, bounds, crop,
        effectiveProjection, coordinateScale, state
      );
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'seam', 1, 1,
        '已完成内容差异驱动接缝、宽低频羽化与曝光/白平衡补偿',
        WorkflowRasterService.assetIds(envelope), [outputPath, seamOutputPath, manifestPath], state
      );
      await WorkflowExecutionRuntimeService.report(
        context, envelope, 'write', 1, 1,
        `${crop.width} × ${crop.height} 全景已按磁盘条带写入`,
        WorkflowRasterService.assetIds(envelope), [outputPath, seamOutputPath, manifestPath], state
      );
      return { candidates: [
        { role: 'panorama-result', uri: outputPath, mimeType: 'image/png' },
        { role: 'panorama-seam-map', uri: seamOutputPath, mimeType: 'image/png' },
        { role: 'panorama-alignment-manifest', uri: manifestPath, mimeType: 'application/json' }
      ] };
    } finally {
      WorkflowExecutionRuntimeService.removeScratchFiles(scratchPaths);
    }
  }

  static panoramaCandidatePairs(prepared: PreparedRaster,
    controls?: PanoramaControlPoint[]): number[][] {
    const pairs: number[][] = [];
    const count = prepared.descriptors.length;
    for (let referenceIndex = 0; referenceIndex < count - 1; referenceIndex += 1) {
      for (let currentIndex = referenceIndex + 1; currentIndex < count; currentIndex += 1) {
        let hasManual = false;
        if (controls !== undefined) {
          const referenceId = prepared.descriptors[referenceIndex].asset.assetId;
          const currentId = prepared.descriptors[currentIndex].asset.assetId;
          for (let controlIndex = 0; controlIndex < controls.length; controlIndex += 1) {
            const control = controls[controlIndex];
            if ((control.referenceAssetId === referenceId && control.currentAssetId === currentId) ||
              (control.referenceAssetId === currentId && control.currentAssetId === referenceId)) {
              hasManual = true;
              break;
            }
          }
        }
        const distance = currentIndex - referenceIndex;
        const longLoopCandidate = referenceIndex % 2 === 0 &&
          (distance === 8 || distance === 12 || distance === 16 || distance === 20 ||
            distance === 24 || distance === 32);
        // 小组全连接；大组保留局部边及跨排闭环候选，避免 100 张素材退化为 O(n²)。
        if (count <= 24 || distance <= 4 || longLoopCandidate || hasManual) {
          pairs.push([referenceIndex, currentIndex]);
        }
      }
    }
    return pairs;
  }

  static panoramaManualMatches(prepared: PreparedRaster, controls: PanoramaControlPoint[] | undefined,
    referenceIndex: number, currentIndex: number): PanoramaPointMatch[] {
    const result: PanoramaPointMatch[] = [];
    if (controls === undefined) {
      return result;
    }
    const referenceAssetId = prepared.descriptors[referenceIndex].asset.assetId;
    const currentAssetId = prepared.descriptors[currentIndex].asset.assetId;
    const reference = prepared.thumbnails[referenceIndex];
    const current = prepared.thumbnails[currentIndex];
    for (let index = 0; index < controls.length; index += 1) {
      const control = controls[index];
      if (control.referenceAssetId === referenceAssetId && control.currentAssetId === currentAssetId) {
        result.push({
          source: { x: control.currentX * (current.width - 1), y: control.currentY * (current.height - 1) },
          target: {
            x: control.referenceX * (reference.width - 1),
            y: control.referenceY * (reference.height - 1)
          },
          descriptorDistance: 0,
          manual: true
        });
      } else if (control.referenceAssetId === currentAssetId && control.currentAssetId === referenceAssetId) {
        result.push({
          source: {
            x: control.referenceX * (current.width - 1),
            y: control.referenceY * (current.height - 1)
          },
          target: {
            x: control.currentX * (reference.width - 1),
            y: control.currentY * (reference.height - 1)
          },
          descriptorDistance: 0,
          manual: true
        });
      }
    }
    return result;
  }

  static panoramaFrameStatistics(frame: RasterFrame): PanoramaChannelStatistics {
    const step = Math.max(1, Math.ceil(Math.sqrt(frame.width * frame.height / 120_000)));
    let red = 0;
    let green = 0;
    let blue = 0;
    let count = 0;
    for (let y = 0; y < frame.height; y += step) {
      for (let x = 0; x < frame.width; x += step) {
        const offset = (y * frame.width + x) * 4;
        if (frame.pixels[offset + 3] < 220) {
          continue;
        }
        const luma = WorkflowRasterService.luma(
          frame.pixels[offset], frame.pixels[offset + 1], frame.pixels[offset + 2]
        );
        if (luma < 16 || luma > 242) {
          continue;
        }
        red += frame.pixels[offset];
        green += frame.pixels[offset + 1];
        blue += frame.pixels[offset + 2];
        count += 1;
      }
    }
    if (count === 0) {
      return { red: 128, green: 128, blue: 128 };
    }
    return { red: red / count, green: green / count, blue: blue / count };
  }

  static scalePanoramaSeam(seam: PanoramaSeamPath, scale: number): PanoramaSeamPath {
    return {
      axis: seam.axis,
      start: seam.start * scale,
      values: seam.values.map((value: number): number => value * scale),
      overlapMinimumX: seam.overlapMinimumX * scale,
      overlapMinimumY: seam.overlapMinimumY * scale,
      overlapMaximumX: seam.overlapMaximumX * scale,
      overlapMaximumY: seam.overlapMaximumY * scale,
      currentOnPositiveSide: seam.currentOnPositiveSide,
      meanEnergy: seam.meanEnergy
    };
  }

  static finiteFixed(value: number, fractionDigits: number): string {
    return Number.isFinite(value) ? value.toFixed(fractionDigits) : '不可用';
  }

  static panoramaProjectionPoint(x: number, y: number, width: number, height: number,
    bounds: PanoramaTransformBounds, projection: string, frameCount: number): PanoramaPoint {
    if (projection === 'perspective') {
      return { x: bounds.minimumX + x, y: bounds.minimumY + y };
    }
    const centerX = (width - 1) * 0.5;
    const centerY = (height - 1) * 0.5;
    const focal = Math.max(height * 0.75, width / Math.max(2.5, frameCount));
    const maximumAngle = Math.atan(centerX / focal);
    const angle = ((x - centerX) / Math.max(1, centerX)) * maximumAngle;
    const sourceX = centerX + Math.tan(angle) * focal;
    const verticalScale = projection === 'spherical'
      ? Math.cos(angle) * Math.cos(((y - centerY) / Math.max(1, centerY)) * 0.35)
      : Math.cos(angle);
    const sourceY = centerY + (y - centerY) / Math.max(0.35, verticalScale);
    return { x: bounds.minimumX + sourceX, y: bounds.minimumY + sourceY };
  }

  static panoramaProjectedOutputX(globalX: number, width: number, height: number,
    bounds: PanoramaTransformBounds, projection: string, frameCount: number): number {
    const perspectiveX = globalX - bounds.minimumX;
    if (projection === 'perspective') {
      return perspectiveX;
    }
    const centerX = (width - 1) * 0.5;
    const focal = Math.max(height * 0.75, width / Math.max(2.5, frameCount));
    const maximumAngle = Math.atan(centerX / focal);
    const angle = Math.atan((perspectiveX - centerX) / focal);
    return centerX + angle / Math.max(0.000001, maximumAngle) * centerX;
  }

  static panoramaSourceRowRange(store: PanoramaWarpStore, startRow: number, rowCount: number,
    outputStartX: number, outputEndX: number, outputWidth: number, outputHeight: number,
    bounds: PanoramaTransformBounds, projection: string, frameCount: number): number[] {
    let minimumY = Number.POSITIVE_INFINITY;
    let maximumY = Number.NEGATIVE_INFINITY;
    const endRow = Math.min(outputHeight - 1, startRow + rowCount - 1);
    const sampleXs = [
      outputStartX,
      outputStartX + (outputEndX - outputStartX) * 0.25,
      outputStartX + (outputEndX - outputStartX) * 0.5,
      outputStartX + (outputEndX - outputStartX) * 0.75,
      outputEndX
    ];
    for (let rowIndex = 0; rowIndex < 2; rowIndex += 1) {
      const y = rowIndex === 0 ? startRow : endRow;
      for (let xIndex = 0; xIndex < sampleXs.length; xIndex += 1) {
        const global = PanoramaWorkflowService.panoramaProjectionPoint(
          sampleXs[xIndex], y, outputWidth, outputHeight, bounds, projection, frameCount
        );
        const source = panoramaTransformPoint(store.inversePose, global);
        minimumY = Math.min(minimumY, source.y);
        maximumY = Math.max(maximumY, source.y);
      }
    }
    const start = Math.max(0, Math.floor(minimumY) - 2);
    const end = Math.min(store.store.height, Math.ceil(maximumY) + 3);
    return [start, end];
  }

  static samplePanoramaRawRows(source: Uint8Array, width: number, startRow: number,
    rowCount: number, x: number, y: number, target: Float32Array): boolean {
    if (x < 0 || y < startRow || x > width - 1 || y > startRow + rowCount - 1) {
      return false;
    }
    const localY = y - startRow;
    const x0 = Math.floor(x);
    const y0 = Math.floor(localY);
    const x1 = Math.min(width - 1, x0 + 1);
    const y1 = Math.min(rowCount - 1, y0 + 1);
    const fx = x - x0;
    const fy = localY - y0;
    const topLeft = (y0 * width + x0) * 4;
    const topRight = (y0 * width + x1) * 4;
    const bottomLeft = (y1 * width + x0) * 4;
    const bottomRight = (y1 * width + x1) * 4;
    for (let channel = 0; channel < 4; channel += 1) {
      const top = source[topLeft + channel] * (1 - fx) + source[topRight + channel] * fx;
      const bottom = source[bottomLeft + channel] * (1 - fx) + source[bottomRight + channel] * fx;
      target[channel] = top * (1 - fy) + bottom * fy;
    }
    return target[3] > 0.5;
  }

  static panoramaEdgeWeight(x: number, y: number, width: number, height: number): number {
    const distance = Math.min(x, y, width - 1 - x, height - 1 - y);
    return Math.max(0.03, Math.min(1, distance / Math.max(12, Math.min(72, Math.min(width, height) * 0.04))));
  }

  /**
   * 高频差异决定接缝归属，宽羽化承载低频亮度过渡；它是有界内存的两尺度近似，
   * 不宣称完整拉普拉斯金字塔。每帧均通过逆相似变换双线性 warp 后才进入融合。
   */
  static async composePanoramaGraphStriped(
    context: common.Context,
    envelope: WorkflowExecutionEnvelope,
    stores: PanoramaWarpStore[],
    rawOutput: string,
    seamRawOutput: string,
    bounds: PanoramaTransformBounds,
    projection: string,
    state: EngineCheckpointState
  ): Promise<void> {
    const plan = planWorkflowStripe(bounds.width, bounds.height, 24);
    const stripeCount = Math.ceil(bounds.height / plan.rows);
    let target: fileIo.File | undefined = undefined;
    let seamTarget: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        rawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      seamTarget = fileIo.openSync(
        seamRawOutput, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      let completedStripes = 0;
      for (let startRow = 0; startRow < bounds.height; startRow += plan.rows) {
        const rowCount = Math.min(plan.rows, bounds.height - startRow);
        const pixelCount = bounds.width * rowCount;
        const accumR = new Float32Array(pixelCount);
        const accumG = new Float32Array(pixelCount);
        const accumB = new Float32Array(pixelCount);
        const accumWeight = new Float32Array(pixelCount);
        const seamEvidence = new Float32Array(pixelCount);
        for (let storeIndex = 0; storeIndex < stores.length; storeIndex += 1) {
          const store = stores[storeIndex];
          let startX = Math.floor(PanoramaWorkflowService.panoramaProjectedOutputX(
            store.bounds.minimumX, bounds.width, bounds.height, bounds, projection, stores.length
          )) - 3;
          let endX = Math.ceil(PanoramaWorkflowService.panoramaProjectedOutputX(
            store.bounds.maximumX, bounds.width, bounds.height, bounds, projection, stores.length
          )) + 3;
          if (startX > endX) {
            const swap = startX;
            startX = endX;
            endX = swap;
          }
          startX = Math.max(0, startX);
          endX = Math.min(bounds.width - 1, endX);
          if (endX < startX) {
            continue;
          }
          const sourceRows = PanoramaWorkflowService.panoramaSourceRowRange(
            store, startRow, rowCount, startX, endX, bounds.width, bounds.height,
            bounds, projection, stores.length
          );
          if (sourceRows[1] <= sourceRows[0]) {
            continue;
          }
          const source = WorkflowExecutionRuntimeService.readRawRows(
            store.store, sourceRows[0], sourceRows[1] - sourceRows[0]
          );
          WorkflowRasterService.assertWorkingBytes(
            source.byteLength + pixelCount * 24, '全景 warp 条带'
          );
          const sample = new Float32Array(4);
          for (let localY = 0; localY < rowCount; localY += 1) {
            const outputY = startRow + localY;
            for (let outputX = startX; outputX <= endX; outputX += 1) {
              const global = PanoramaWorkflowService.panoramaProjectionPoint(
                outputX, outputY, bounds.width, bounds.height, bounds, projection, stores.length
              );
              if (global.x < store.bounds.minimumX - 1 || global.x > store.bounds.maximumX + 1 ||
                global.y < store.bounds.minimumY - 1 || global.y > store.bounds.maximumY + 1) {
                continue;
              }
              const sourcePoint = panoramaTransformPoint(store.inversePose, global);
              if (!PanoramaWorkflowService.samplePanoramaRawRows(
                source, store.store.width, sourceRows[0], sourceRows[1] - sourceRows[0],
                sourcePoint.x, sourcePoint.y, sample
              )) {
                continue;
              }
              const pixel = localY * bounds.width + outputX;
              const red = Math.max(0, Math.min(255, sample[0] * store.gains.red));
              const green = Math.max(0, Math.min(255, sample[1] * store.gains.green));
              const blue = Math.max(0, Math.min(255, sample[2] * store.gains.blue));
              let weight = PanoramaWorkflowService.panoramaEdgeWeight(
                sourcePoint.x, sourcePoint.y, store.store.width, store.store.height
              );
              const seamWeight = panoramaSeamCurrentWeight(store.seam, global.x, global.y, 42);
              weight *= 0.04 + seamWeight * 0.96;
              const existingWeight = accumWeight[pixel];
              if (existingWeight > 0.0001) {
                const existingRed = WorkflowRasterService.linearToSrgb(accumR[pixel] / existingWeight) * 255;
                const existingGreen = WorkflowRasterService.linearToSrgb(accumG[pixel] / existingWeight) * 255;
                const existingBlue = WorkflowRasterService.linearToSrgb(accumB[pixel] / existingWeight) * 255;
                const difference = (Math.abs(existingRed - red) + Math.abs(existingGreen - green) +
                  Math.abs(existingBlue - blue)) / 3;
                // 动态物体/近景视差处优先沿最小能量接缝单侧取样，静态低差异处宽羽化。
                const agreement = 1 / (1 + difference * difference / (46 * 46));
                weight *= 0.28 + agreement * 0.72;
                if (store.seam !== undefined && seamWeight > 0.35 && seamWeight < 0.65) {
                  seamEvidence[pixel] = Math.max(seamEvidence[pixel], 1 - Math.abs(seamWeight - 0.5) * 6.6);
                }
              }
              accumR[pixel] += WorkflowRasterService.srgbToLinear(red / 255) * weight;
              accumG[pixel] += WorkflowRasterService.srgbToLinear(green / 255) * weight;
              accumB[pixel] += WorkflowRasterService.srgbToLinear(blue / 255) * weight;
              accumWeight[pixel] += weight;
            }
            if (localY % ROWS_PER_YIELD === 0) {
              await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
            }
          }
        }
        const output = new Uint8Array(pixelCount * 4);
        const seamOutput = new Uint8Array(pixelCount * 4);
        for (let pixel = 0; pixel < pixelCount; pixel += 1) {
          if (accumWeight[pixel] <= 0.0001) {
            continue;
          }
          const offset = pixel * 4;
          output[offset] = WorkflowRasterService.byte(
            WorkflowRasterService.linearToSrgb(accumR[pixel] / accumWeight[pixel]) * 255
          );
          output[offset + 1] = WorkflowRasterService.byte(
            WorkflowRasterService.linearToSrgb(accumG[pixel] / accumWeight[pixel]) * 255
          );
          output[offset + 2] = WorkflowRasterService.byte(
            WorkflowRasterService.linearToSrgb(accumB[pixel] / accumWeight[pixel]) * 255
          );
          output[offset + 3] = 255;
          if (seamEvidence[pixel] > 0) {
            seamOutput[offset] = 20;
            seamOutput[offset + 1] = 220;
            seamOutput[offset + 2] = 255;
            seamOutput[offset + 3] = WorkflowRasterService.byte(seamEvidence[pixel] * 235);
          }
        }
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, output);
        WorkflowExecutionRuntimeService.writeAllBytes(seamTarget.fd, seamOutput);
        completedStripes += 1;
        await WorkflowExecutionRuntimeService.report(
          context, envelope, 'seam', completedStripes, stripeCount,
          `已完成 ${completedStripes} / ${stripeCount} 个全景 warp 与接缝条带`,
          WorkflowRasterService.assetIds(envelope), [], state
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      fileIo.fsyncSync(seamTarget.fd);
      fileIo.closeSync(seamTarget);
      seamTarget = undefined;
      WorkflowExecutionRuntimeService.assertRawSize(rawOutput, bounds.width, bounds.height, 4);
      WorkflowExecutionRuntimeService.assertRawSize(seamRawOutput, bounds.width, bounds.height, 4);
    } finally {
      if (target !== undefined) {
        try { fileIo.closeSync(target); } catch (_error) {}
      }
      if (seamTarget !== undefined) {
        try { fileIo.closeSync(seamTarget); } catch (_error) {}
      }
    }
  }

  static async findPanoramaRawContent(context: common.Context, envelope: WorkflowExecutionEnvelope,
    path: string, width: number, height: number, state: EngineCheckpointState): Promise<PanoramaRawCrop> {
    let minimumX = width;
    let minimumY = height;
    let maximumX = -1;
    let maximumY = -1;
    const store: RawRasterStore = { path, width, height };
    const plan = planWorkflowStripe(width, height, 4);
    for (let startRow = 0; startRow < height; startRow += plan.rows) {
      const rowCount = Math.min(plan.rows, height - startRow);
      const rows = WorkflowExecutionRuntimeService.readRawRows(store, startRow, rowCount);
      for (let localY = 0; localY < rowCount; localY += 1) {
        for (let x = 0; x < width; x += 1) {
          if (rows[(localY * width + x) * 4 + 3] === 0) {
            continue;
          }
          minimumX = Math.min(minimumX, x);
          minimumY = Math.min(minimumY, startRow + localY);
          maximumX = Math.max(maximumX, x);
          maximumY = Math.max(maximumY, startRow + localY);
        }
      }
      await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
    }
    if (maximumX < minimumX || maximumY < minimumY) {
      throw new WorkflowExecutionError('PANORAMA_EMPTY_AFTER_WARP', '全景 warp 后没有有效像素', true);
    }
    return {
      x: minimumX,
      y: minimumY,
      width: maximumX - minimumX + 1,
      height: maximumY - minimumY + 1
    };
  }

  static async copyPanoramaRawCrop(context: common.Context, envelope: WorkflowExecutionEnvelope,
    sourcePath: string, targetPath: string, sourceWidth: number, sourceHeight: number,
    crop: PanoramaRawCrop, state: EngineCheckpointState): Promise<void> {
    if (crop.x < 0 || crop.y < 0 || crop.width <= 0 || crop.height <= 0 ||
      crop.x + crop.width > sourceWidth || crop.y + crop.height > sourceHeight) {
      throw new WorkflowExecutionError('PANORAMA_CROP_INVALID', '全景自动裁切范围无效', false);
    }
    const sourceStore: RawRasterStore = { path: sourcePath, width: sourceWidth, height: sourceHeight };
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        targetPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const plan = planWorkflowStripe(crop.width, crop.height, 4);
      for (let localStart = 0; localStart < crop.height; localStart += plan.rows) {
        const rowCount = Math.min(plan.rows, crop.height - localStart);
        const sourceRows = WorkflowExecutionRuntimeService.readRawRows(sourceStore, crop.y + localStart, rowCount);
        const output = new Uint8Array(crop.width * rowCount * 4);
        for (let row = 0; row < rowCount; row += 1) {
          const sourceOffset = (row * sourceWidth + crop.x) * 4;
          output.set(
            sourceRows.subarray(sourceOffset, sourceOffset + crop.width * 4),
            row * crop.width * 4
          );
        }
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, output);
        await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionRuntimeService.assertRawSize(targetPath, crop.width, crop.height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

  static writePanoramaAlignmentManifest(
    envelope: WorkflowExecutionEnvelope,
    prepared: PreparedRaster,
    attempts: PanoramaGraphAttempt[],
    solution: PanoramaGraphSolution,
    poses: PanoramaSimilarityTransform[],
    stores: PanoramaWarpStore[],
    bounds: PanoramaTransformBounds,
    crop: PanoramaRawCrop,
    projection: string,
    coordinateScale: number,
    state: EngineCheckpointState
  ): string {
    const sourceRecords: PanoramaManifestSource[] = [];
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      const pose = poses[index];
      let gains: PanoramaChannelStatistics = { red: 1, green: 1, blue: 1 };
      for (let storeIndex = 0; storeIndex < stores.length; storeIndex += 1) {
        if (stores[storeIndex].frameIndex === index) {
          gains = stores[storeIndex].gains;
          break;
        }
      }
      sourceRecords.push({
        assetId: prepared.descriptors[index].asset.assetId,
        displayName: prepared.descriptors[index].asset.displayName,
        sourceWidth: prepared.descriptors[index].width,
        sourceHeight: prepared.descriptors[index].height,
        transform: { a: pose.a, b: pose.b, tx: pose.tx, ty: pose.ty },
        exposureWhiteBalanceGain: gains
      });
    }
    const pairRecords: PanoramaManifestPair[] = [];
    for (let index = 0; index < attempts.length; index += 1) {
      const attempt = attempts[index];
      let graphResidual = Number.NaN;
      let graphExcluded = false;
      for (let diagnosticIndex = 0; diagnosticIndex < solution.diagnostics.length; diagnosticIndex += 1) {
        const diagnostic = solution.diagnostics[diagnosticIndex];
        if (diagnostic.referenceIndex === attempt.referenceIndex &&
          diagnostic.currentIndex === attempt.currentIndex) {
          graphResidual = diagnostic.graphResidual * coordinateScale;
          graphExcluded = diagnostic.excluded;
          break;
        }
      }
      pairRecords.push({
        referenceAssetId: prepared.descriptors[attempt.referenceIndex].asset.assetId,
        currentAssetId: prepared.descriptors[attempt.currentIndex].asset.assetId,
        matchCount: attempt.estimate.matchCount,
        inlierCount: attempt.estimate.inlierCount,
        confidence: attempt.estimate.confidence,
        overlapRatio: attempt.estimate.overlapRatio,
        medianReprojectionResidualPixels: Number.isFinite(attempt.estimate.medianResidual)
          ? attempt.estimate.medianResidual * coordinateScale : null,
        p95ReprojectionResidualPixels: Number.isFinite(attempt.estimate.p95Residual)
          ? attempt.estimate.p95Residual * coordinateScale : null,
        graphResidualPixels: Number.isFinite(graphResidual) ? graphResidual : null,
        excludedByGlobalSolve: graphExcluded,
        rejectedReason: attempt.estimate.rejectedReason
      });
    }
    const seamRecords: PanoramaManifestSeam[] = [];
    for (let index = 0; index < stores.length; index += 1) {
      const seam = stores[index].seam;
      if (seam !== undefined) {
        seamRecords.push({
          assetId: prepared.descriptors[stores[index].frameIndex].asset.assetId,
          axis: seam.axis,
          sampleCount: seam.values.length,
          overlap: {
            minimumX: seam.overlapMinimumX,
            minimumY: seam.overlapMinimumY,
            maximumX: seam.overlapMaximumX,
            maximumY: seam.overlapMaximumY
          },
          meanNormalizedEnergy: seam.meanEnergy
        });
      }
    }
    const manifest: PanoramaAlignmentManifest = {
      kind: 'lumen-panorama-alignment',
      version: 1,
      jobId: envelope.job.jobId,
      taskId: envelope.task.taskId,
      assetSetId: envelope.assetSet.assetSetId,
      referenceAssetId: envelope.task.referenceAssetId,
      model: 'global-similarity-pose-graph',
      projection,
      outputWidth: crop.width,
      outputHeight: crop.height,
      uncroppedBounds: bounds,
      crop,
      globalMedianResidualPixels: solution.medianResidual * coordinateScale,
      globalP95ResidualPixels: solution.p95Residual * coordinateScale,
      excludedEdgeCount: solution.excludedEdgeCount,
      manualControlPoints: envelope.task.parameters.panoramaControlPoints ?? [],
      horizonDegrees: envelope.task.parameters.panoramaHorizonDegrees ?? 0,
      sources: sourceRecords,
      pairDiagnostics: pairRecords,
      seams: seamRecords,
      limitations: [
        '近景视差没有可靠的单一相似模型，需用接缝蒙版或控制点手动接管',
        '当前采用全局相似姿态图，不宣称单应性、镜头联合标定或完整 bundle adjustment',
        '融合为线性光宽羽化加高频内容差异抑制，不宣称完整拉普拉斯金字塔'
      ],
      createdAt: new Date().toISOString()
    };
    const path = `${state.outputDirectory}/panorama-alignment-${envelope.job.jobId}.json`;
    WorkflowExecutionRuntimeService.atomicWriteText(path, JSON.stringify(manifest, null, 2));
    return path;
  }

  static writeRasterFrame(path: string, frame: RasterFrame): void {
    let target: fileIo.File | undefined = undefined;
    try {
      target = fileIo.openSync(
        path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      const chunkBytes = 4 * 1024 * 1024;
      for (let offset = 0; offset < frame.pixels.length; offset += chunkBytes) {
        WorkflowExecutionRuntimeService.writeAllBytes(
          target.fd, frame.pixels.subarray(offset, Math.min(frame.pixels.length, offset + chunkBytes))
        );
      }
      fileIo.fsyncSync(target.fd);
      fileIo.closeSync(target);
      target = undefined;
      WorkflowExecutionRuntimeService.assertRawSize(path, frame.width, frame.height, 4);
    } finally {
      if (target !== undefined) {
        try {
          fileIo.closeSync(target);
        } catch (_error) {
        }
      }
    }
  }

}
