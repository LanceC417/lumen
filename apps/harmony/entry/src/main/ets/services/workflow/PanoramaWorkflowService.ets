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
  estimatePanoramaPreparedPair,
  panoramaSeamCurrentWeight,
  preparePanoramaFeatures,
  rotatePanoramaPoses,
  solvePanoramaGraph,
  PanoramaChannelStatistics,
  PanoramaGraphEdge,
  PanoramaGraphSolution,
  PanoramaPairEstimate,
  PanoramaPointMatch,
  PanoramaPreparedFeatures,
  PanoramaSeamPath,
  PanoramaSimilarityTransform,
  PanoramaTransformBounds
} from './PanoramaAlignmentMath';
import {
  composeProjectiveTransforms,
  invertProjectiveTransform,
  mapProjectivePoint,
  scaleProjectiveTransform,
  solveProjectivePoseGraph,
  ProjectiveGraphEdge,
  ProjectivePoint as ProjectiveMapPoint,
  ProjectiveTransform
} from './ProjectiveAlignmentMath';
import { PanoramaBlendService } from './PanoramaBlendService';
import { resolvePanoramaProjection } from './PanoramaProjectionPolicy';
import { PanoramaWarpStore } from './PanoramaWorkflowContracts';
import {
  createPanoramaColorProxy,
  estimatePanoramaOverlapGains,
  panoramaPhotometricProxyEdge,
  PanoramaColorProxy
} from './PanoramaPhotometricMath';

const MAX_PANORAMA_PIXELS: number = WORKFLOW_MAX_PANORAMA_OUTPUT_PIXELS;

interface PanoramaGraphAttempt {
  referenceIndex: number;
  currentIndex: number;
  estimate: PanoramaPairEstimate;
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
    const projectionDecision = resolvePanoramaProjection(envelope.task.parameters.panoramaProjection);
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
          projectiveTransform: estimate.projectiveTransform,
          projectiveConfidence: estimate.projectiveConfidence,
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
    const projectiveEdges = PanoramaWorkflowService.panoramaProjectiveEdges(edges, solution);
    const projectiveSolution = solveProjectivePoseGraph(
      prepared.descriptors.length, projectiveEdges, referenceIndex,
      solution.renderOrder, solution.parentIndices
    );
    const horizonDegrees = envelope.task.parameters.panoramaHorizonDegrees ?? 0;
    const thumbnailPoses = rotatePanoramaPoses(solution.poses, horizonDegrees * Math.PI / 180);
    const horizonRadians = horizonDegrees * Math.PI / 180;
    const horizonTransform: ProjectiveTransform = {
      h: [Math.cos(horizonRadians), -Math.sin(horizonRadians), 0,
        Math.sin(horizonRadians), Math.cos(horizonRadians), 0, 0, 0, 1]
    };
    const projectiveThumbnailPoses: ProjectiveTransform[] = [];
    for (let poseIndex = 0; poseIndex < projectiveSolution.poses.length; poseIndex += 1) {
      projectiveThumbnailPoses.push(composeProjectiveTransforms(
        horizonTransform, projectiveSolution.poses[poseIndex]
      ));
    }
    const targetHeight = prepared.descriptors[referenceIndex].height;
    const coordinateScale = targetHeight / prepared.thumbnails[referenceIndex].height;
    const fullPoses: ProjectiveTransform[] = [];
    for (let poseIndex = 0; poseIndex < projectiveThumbnailPoses.length; poseIndex += 1) {
      fullPoses.push(scaleProjectiveTransform(
        projectiveThumbnailPoses[poseIndex], coordinateScale, coordinateScale,
        coordinateScale, coordinateScale
      ));
    }
    const fullSimilarityPoses = thumbnailPoses.map(
      (pose: PanoramaSimilarityTransform): PanoramaSimilarityTransform => ({
        a: pose.a,
        b: pose.b,
        tx: pose.tx * coordinateScale,
        ty: pose.ty * coordinateScale
      })
    );
    const fullWidths = prepared.descriptors.map((descriptor: RasterDescriptor): number =>
      Math.max(1, Math.round(descriptor.width * targetHeight / descriptor.height)));
    const fullHeights = prepared.descriptors.map((_descriptor: RasterDescriptor): number => targetHeight);
    const bounds = PanoramaWorkflowService.calculateProjectiveBounds(fullPoses, fullWidths, fullHeights);
    WorkflowRasterService.assertPixelCount(bounds.width, bounds.height, MAX_PANORAMA_PIXELS, '全景输出');
    await WorkflowExecutionRuntimeService.report(
      context, envelope, 'solve', 1, 1,
      `全局求解完成：${edges.length} 条约束，剔除 ${solution.excludedEdgeCount} 条异常边，` +
      `缩略图中位残差 ${PanoramaWorkflowService.finiteFixed(solution.medianResidual, 2)} px`,
      WorkflowRasterService.assetIds(envelope), [], state
    );

    const scratchPaths: string[] = [];
    const storesByFrame: (RawRasterStore | undefined)[] = new Array(prepared.descriptors.length);
    const proxiesByFrame: (PanoramaColorProxy | undefined)[] = new Array(prepared.descriptors.length);
    const proxyEdge = panoramaPhotometricProxyEdge(prepared.descriptors.length);
    try {
      for (let orderIndex = 0; orderIndex < solution.renderOrder.length; orderIndex += 1) {
        const frameIndex = solution.renderOrder[orderIndex];
        await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
        WorkflowRasterService.assertStripedDecodeBudget(fullWidths[frameIndex], targetHeight, '全景单帧');
        const frame = await WorkflowRasterService.decodePanoramaFrame(prepared.descriptors[frameIndex], targetHeight);
        const path = WorkflowExecutionRuntimeService.scratchPath(state, `panorama-warp-source-${frameIndex}`, 'rgba');
        scratchPaths.push(path);
        PanoramaWorkflowService.writeRasterFrame(path, frame);
        storesByFrame[frameIndex] = { path, width: frame.width, height: frame.height };
        proxiesByFrame[frameIndex] = createPanoramaColorProxy(frame.pixels, frame.width, frame.height, proxyEdge);
        await WorkflowExecutionRuntimeService.report(
          context, envelope, 'warp', orderIndex + 1, solution.renderOrder.length,
          `已准备 ${orderIndex + 1} / ${solution.renderOrder.length} 张全分辨率 warp 来源`,
          WorkflowRasterService.firstAssetIds(envelope, orderIndex + 1), [], state
        );
      }
      const warpStores: PanoramaWarpStore[] = [];
      const gainsByFrame: (PanoramaChannelStatistics | undefined)[] = new Array(prepared.descriptors.length);
      for (let orderIndex = 0; orderIndex < solution.renderOrder.length; orderIndex += 1) {
        const frameIndex = solution.renderOrder[orderIndex];
        const parentIndex = solution.parentIndices[frameIndex];
        const seam = parentIndex < 0 ? undefined : buildPanoramaSeamPath(
          prepared.thumbnails[parentIndex], prepared.thumbnails[frameIndex],
          thumbnailPoses[parentIndex], thumbnailPoses[frameIndex]
        );
        const pose = fullPoses[frameIndex];
        let gains: PanoramaChannelStatistics = { red: 1, green: 1, blue: 1 };
        let photometricSampleCount = 0;
        if (parentIndex >= 0) {
          const currentToParent = composeProjectiveTransforms(invertProjectiveTransform(fullPoses[parentIndex]), pose);
          const estimate = estimatePanoramaOverlapGains(proxiesByFrame[parentIndex] as PanoramaColorProxy,
            proxiesByFrame[frameIndex] as PanoramaColorProxy, currentToParent);
          photometricSampleCount = estimate.sampleCount;
          if (estimate.sampleCount > 0) {
            const parentGain: PanoramaChannelStatistics = gainsByFrame[parentIndex] ?? { red: 1, green: 1, blue: 1 };
            gains = {
              red: Math.max(0.25, Math.min(4, parentGain.red * estimate.gains.red)),
              green: Math.max(0.25, Math.min(4, parentGain.green * estimate.gains.green)),
              blue: Math.max(0.25, Math.min(4, parentGain.blue * estimate.gains.blue))
            };
          }
        }
        gainsByFrame[frameIndex] = gains;
        warpStores.push({
          frameIndex,
          store: storesByFrame[frameIndex] as RawRasterStore,
          pose,
          inversePose: invertProjectiveTransform(pose),
          bounds: PanoramaWorkflowService.calculateProjectiveBounds(
            [pose], [fullWidths[frameIndex]], [fullHeights[frameIndex]]
          ),
          gains,
          photometricSampleCount,
          seam: seam === undefined ? undefined : PanoramaWorkflowService.scalePanoramaSeam(seam, coordinateScale)
        });
      }
      // 后续全分辨率金字塔不再需要色彩代理，及时解除引用而非叠加在融合峰值上。
      proxiesByFrame.length = 0;
      const rawOutput = WorkflowExecutionRuntimeService.scratchPath(state, 'panorama-graph-result', 'rgba');
      const seamRawOutput = WorkflowExecutionRuntimeService.scratchPath(state, 'panorama-graph-seams', 'rgba');
      scratchPaths.push(rawOutput, seamRawOutput);
      const effectiveProjection = projectionDecision.effective;
      await PanoramaBlendService.composePanoramaGraphStriped(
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
        envelope, prepared, attempts, solution, fullSimilarityPoses, fullPoses, warpStores, bounds, crop,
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

  /** 相似图先负责稳健剔边和连通性，保留下来的边再进入 8 自由度单应图。 */
  static panoramaProjectiveEdges(edges: PanoramaGraphEdge[],
    solution: PanoramaGraphSolution): ProjectiveGraphEdge[] {
    const result: ProjectiveGraphEdge[] = [];
    for (let edgeIndex = 0; edgeIndex < edges.length; edgeIndex += 1) {
      const edge = edges[edgeIndex];
      let excluded = false;
      for (let diagnosticIndex = 0; diagnosticIndex < solution.diagnostics.length; diagnosticIndex += 1) {
        const diagnostic = solution.diagnostics[diagnosticIndex];
        if (diagnostic.referenceIndex === edge.referenceIndex &&
          diagnostic.currentIndex === edge.currentIndex) {
          excluded = diagnostic.excluded;
          break;
        }
      }
      if (excluded) continue;
      const fallback: ProjectiveTransform = {
        h: [edge.transform.a, -edge.transform.b, edge.transform.tx,
          edge.transform.b, edge.transform.a, edge.transform.ty, 0, 0, 1]
      };
      result.push({
        referenceIndex: edge.referenceIndex,
        currentIndex: edge.currentIndex,
        transform: edge.projectiveTransform === undefined ? fallback : edge.projectiveTransform,
        confidence: edge.projectiveTransform === undefined
          ? edge.confidence * 0.65 : Math.max(edge.confidence, edge.projectiveConfidence),
        inlierCount: edge.inlierCount
      });
    }
    return result;
  }

  static calculateProjectiveBounds(poses: ProjectiveTransform[], widths: number[],
    heights: number[]): PanoramaTransformBounds {
    if (poses.length === 0 || poses.length !== widths.length || poses.length !== heights.length) {
      throw new RangeError('Panorama projective bounds are incomplete');
    }
    let minimumX = Number.POSITIVE_INFINITY;
    let minimumY = Number.POSITIVE_INFINITY;
    let maximumX = Number.NEGATIVE_INFINITY;
    let maximumY = Number.NEGATIVE_INFINITY;
    for (let index = 0; index < poses.length; index += 1) {
      const corners: ProjectiveMapPoint[] = [
        { x: 0, y: 0 }, { x: widths[index], y: 0 },
        { x: widths[index], y: heights[index] }, { x: 0, y: heights[index] }
      ];
      for (let cornerIndex = 0; cornerIndex < corners.length; cornerIndex += 1) {
        const point = mapProjectivePoint(poses[index], corners[cornerIndex]);
        if (!Number.isFinite(point.x) || !Number.isFinite(point.y)) {
          throw new RangeError('Panorama projective pose crosses infinity');
        }
        minimumX = Math.min(minimumX, point.x);
        minimumY = Math.min(minimumY, point.y);
        maximumX = Math.max(maximumX, point.x);
        maximumY = Math.max(maximumY, point.y);
      }
    }
    minimumX = Math.floor(minimumX);
    minimumY = Math.floor(minimumY);
    maximumX = Math.ceil(maximumX);
    maximumY = Math.ceil(maximumY);
    const width = maximumX - minimumX;
    const height = maximumY - minimumY;
    const pixelCount = width * height;
    if (!Number.isSafeInteger(pixelCount) || width <= 0 || height <= 0) {
      throw new RangeError('Panorama projective bounds are invalid');
    }
    return { minimumX, minimumY, maximumX, maximumY, width, height, pixelCount };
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
    similarityPoses: PanoramaSimilarityTransform[],
    projectivePoses: ProjectiveTransform[],
    stores: PanoramaWarpStore[],
    bounds: PanoramaTransformBounds,
    crop: PanoramaRawCrop,
    projection: string,
    coordinateScale: number,
    state: EngineCheckpointState
  ): string {
    const sourceRecords: PanoramaManifestSource[] = [];
    for (let index = 0; index < prepared.descriptors.length; index += 1) {
      const similarityPose = similarityPoses[index];
      const projectivePose = projectivePoses[index];
      let gains: PanoramaChannelStatistics = { red: 1, green: 1, blue: 1 };
      let photometricSampleCount = 0;
      for (let storeIndex = 0; storeIndex < stores.length; storeIndex += 1) {
        if (stores[storeIndex].frameIndex === index) {
          gains = stores[storeIndex].gains;
          photometricSampleCount = stores[storeIndex].photometricSampleCount ?? 0;
          break;
        }
      }
      sourceRecords.push({
        assetId: prepared.descriptors[index].asset.assetId,
        displayName: prepared.descriptors[index].asset.displayName,
        sourceWidth: prepared.descriptors[index].width,
        sourceHeight: prepared.descriptors[index].height,
        transform: {
          a: similarityPose.a,
          b: similarityPose.b,
          tx: similarityPose.tx,
          ty: similarityPose.ty
        },
        projectiveTransform: { h: projectivePose.h.slice() },
        exposureWhiteBalanceGain: gains,
        photometricSampleCount,
        photometricWorkingSpace: 'linear-sRGB'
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
        projectiveConfidence: attempt.estimate.projectiveConfidence,
        projectiveModelUsed: attempt.estimate.projectiveTransform !== undefined,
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
      version: 2,
      jobId: envelope.job.jobId,
      taskId: envelope.task.taskId,
      assetSetId: envelope.assetSet.assetSetId,
      referenceAssetId: envelope.task.referenceAssetId,
      model: 'robust-similarity-topology-plus-global-projective-pose-graph',
      projection,
      requestedProjection: envelope.task.parameters.panoramaProjection ?? 'auto',
      projectionFallbackReason: resolvePanoramaProjection(envelope.task.parameters.panoramaProjection).notice,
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
        '曝光与白平衡使用单应重叠样本的线性光稳健比值；无可靠样本保持单位增益，不从全帧构图猜色',
        '当前使用透视平面投影；没有提供未经标定的柱面、球面或 360° 输出',
        '近景视差无法由单一单应完全解释，仍需内容接缝或控制点接管',
        '相似姿态图负责稳健连通与异常边剔除，保留边再进行全局单应迭代优化',
        '融合采用受硬内存门禁约束的五层拉普拉斯金字塔，条带边界仍需标准样片检查'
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
