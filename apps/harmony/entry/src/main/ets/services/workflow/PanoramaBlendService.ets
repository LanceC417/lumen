import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { WorkflowExecutionEnvelope } from '../../models/LandscapeWorkflow';
import {
  EngineCheckpointState,
  WorkflowExecutionRuntimeService
} from './WorkflowExecutionRuntimeService';
import { WorkflowRasterService } from './WorkflowRasterService';
import {
  WORKFLOW_MEMORY_BUDGET_BYTES,
  WORKFLOW_MAX_STRIPE_PIXELS
} from './WorkflowStripeMath';
import {
  panoramaSeamCurrentWeight,
  PanoramaPoint,
  PanoramaTransformBounds
} from './PanoramaAlignmentMath';
import { mapProjectivePoint } from './ProjectiveAlignmentMath';
import { estimateMultiBandBlendPeakBytes, MultiBandBlendOptions, planMultiBandStripes } from './MultiBandBlendMath';
import { PanoramaWarpStore } from './PanoramaWorkflowContracts';
import { panoramaApplyLinearGain } from './PanoramaPhotometricMath';
import { WorkflowTaskPoolService } from './WorkflowTaskPoolService';

// 大图融合按固定行数主动让出事件循环，避免长时间独占 ArkTS 执行线程。
const ROWS_PER_YIELD: number = 16;

/**
 * 全景像素合成服务。
 *
 * 该服务只负责逆单应采样、接缝蒙版和拉普拉斯金字塔融合，不参与特征匹配和图优化，
 * 从而让几何求解与高内存像素路径可以独立回归和维护。
 */
export class PanoramaBlendService {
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
    if (projection === 'perspective') return perspectiveX;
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
    const sampleXs = [outputStartX, outputStartX + (outputEndX - outputStartX) * 0.25,
      outputStartX + (outputEndX - outputStartX) * 0.5,
      outputStartX + (outputEndX - outputStartX) * 0.75, outputEndX];
    for (let rowIndex = 0; rowIndex < 2; rowIndex += 1) {
      const y = rowIndex === 0 ? startRow : endRow;
      for (let xIndex = 0; xIndex < sampleXs.length; xIndex += 1) {
        const global = PanoramaBlendService.panoramaProjectionPoint(
          sampleXs[xIndex], y, outputWidth, outputHeight, bounds, projection, frameCount
        );
        const source = mapProjectivePoint(store.inversePose, global);
        minimumY = Math.min(minimumY, source.y);
        maximumY = Math.max(maximumY, source.y);
      }
    }
    return [Math.max(0, Math.floor(minimumY) - 2),
      Math.min(store.store.height, Math.ceil(maximumY) + 3)];
  }

  static samplePanoramaRawRows(source: Uint8Array, width: number, startRow: number,
    rowCount: number, x: number, y: number, target: Float32Array): boolean {
    if (x < 0 || y < startRow || x > width - 1 || y > startRow + rowCount - 1) return false;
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
    // 必须按覆盖率预乘后再插值。原片 footprint 边界的 2×2 邻域会同时包含不透明
    // 样本和 alpha=0 的域外样本；直接对非预乘 RGB 插值会把隐藏的 0 混进可见颜色，
    // 使边界像素被压暗后仍以 alpha=255 写入，再经多带融合放大成暗带/过冲亮带。
    const offsets: number[] = [topLeft, topRight, bottomLeft, bottomRight];
    const weights: number[] = [(1 - fx) * (1 - fy), fx * (1 - fy), (1 - fx) * fy, fx * fy];
    let weightedAlpha = 0;
    let red = 0;
    let green = 0;
    let blue = 0;
    for (let index = 0; index < 4; index += 1) {
      const alpha = source[offsets[index] + 3] / 255;
      if (alpha <= 0) continue;
      const contribution = weights[index] * alpha;
      weightedAlpha += contribution;
      red += source[offsets[index]] * contribution;
      green += source[offsets[index] + 1] * contribution;
      blue += source[offsets[index] + 2] * contribution;
    }
    if (weightedAlpha <= 0) {
      target[0] = 0;
      target[1] = 0;
      target[2] = 0;
      target[3] = 0;
      return false;
    }
    target[0] = red / weightedAlpha;
    target[1] = green / weightedAlpha;
    target[2] = blue / weightedAlpha;
    target[3] = weightedAlpha * 255;
    return target[3] > 0.5;
  }

  static panoramaEdgeWeight(x: number, y: number, width: number, height: number): number {
    const distance = Math.min(x, y, width - 1 - x, height - 1 - y);
    return Math.max(0.03, Math.min(1,
      distance / Math.max(12, Math.min(72, Math.min(width, height) * 0.04))));
  }

  /**
   * 每帧先通过逆单应双线性 warp 到输出条带，再沿最小能量接缝构造软蒙版，并在
   * 有界条带内执行完整拉普拉斯金字塔融合。透明域在融合后显式恢复，避免金字塔
   * 边缘把画布外黑色带入有效像素。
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
    const plan = planMultiBandStripes(bounds.width, bounds.height, 5, WORKFLOW_MAX_STRIPE_PIXELS);
    const stripeCount = Math.ceil(bounds.height / plan.coreRows);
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
      for (let coreStartRow = 0; coreStartRow < bounds.height; coreStartRow += plan.coreRows) {
        const coreRowCount = Math.min(plan.coreRows, bounds.height - coreStartRow);
        const startRow = Math.max(0, coreStartRow - plan.haloRows);
        const endRow = Math.min(bounds.height, coreStartRow + coreRowCount + plan.haloRows);
        const rowCount = endRow - startRow;
        const pixelCount = bounds.width * rowCount;
        let composite = new Uint8Array(pixelCount * 4);
        const seamEvidence = new Float32Array(pixelCount);
        for (let storeIndex = 0; storeIndex < stores.length; storeIndex += 1) {
          const store = stores[storeIndex];
          let startX = Math.floor(PanoramaBlendService.panoramaProjectedOutputX(
            store.bounds.minimumX, bounds.width, bounds.height, bounds, projection, stores.length
          )) - 3;
          let endX = Math.ceil(PanoramaBlendService.panoramaProjectedOutputX(
            store.bounds.maximumX, bounds.width, bounds.height, bounds, projection, stores.length
          )) + 3;
          if (startX > endX) {
            const swap = startX;
            startX = endX;
            endX = swap;
          }
          startX = Math.max(0, startX);
          endX = Math.min(bounds.width - 1, endX);
          if (endX < startX) continue;
          const sourceRows = PanoramaBlendService.panoramaSourceRowRange(
            store, startRow, rowCount, startX, endX, bounds.width, bounds.height,
            bounds, projection, stores.length
          );
          if (sourceRows[1] <= sourceRows[0]) continue;
          const source = WorkflowExecutionRuntimeService.readRawRows(
            store.store, sourceRows[0], sourceRows[1] - sourceRows[0]
          );
          const blendPeakBytes = estimateMultiBandBlendPeakBytes(bounds.width, rowCount, plan.levels);
          const blendBudgetBytes = WORKFLOW_MEMORY_BUDGET_BYTES - source.byteLength - seamEvidence.byteLength;
          WorkflowRasterService.assertWorkingBytes(
            source.byteLength + seamEvidence.byteLength + blendPeakBytes, '全景 warp 与多频带融合条带'
          );
          const incoming = new Uint8Array(pixelCount * 4);
          const blendMask = new Uint8Array(pixelCount);
          const sample = new Float32Array(4);
          let incomingPixelCount = 0;
          for (let localY = 0; localY < rowCount; localY += 1) {
            const outputY = startRow + localY;
            for (let outputX = startX; outputX <= endX; outputX += 1) {
              const global = PanoramaBlendService.panoramaProjectionPoint(
                outputX, outputY, bounds.width, bounds.height, bounds, projection, stores.length
              );
              if (global.x < store.bounds.minimumX - 1 || global.x > store.bounds.maximumX + 1 ||
                global.y < store.bounds.minimumY - 1 || global.y > store.bounds.maximumY + 1) continue;
              const sourcePoint = mapProjectivePoint(store.inversePose, global);
              if (!PanoramaBlendService.samplePanoramaRawRows(
                source, store.store.width, sourceRows[0], sourceRows[1] - sourceRows[0],
                sourcePoint.x, sourcePoint.y, sample
              )) continue;
              const pixel = localY * bounds.width + outputX;
              const offset = pixel * 4;
              const red = panoramaApplyLinearGain(sample[0], store.gains.red);
              const green = panoramaApplyLinearGain(sample[1], store.gains.green);
              const blue = panoramaApplyLinearGain(sample[2], store.gains.blue);
              incoming[offset] = WorkflowRasterService.byte(red);
              incoming[offset + 1] = WorkflowRasterService.byte(green);
              incoming[offset + 2] = WorkflowRasterService.byte(blue);
              incoming[offset + 3] = 255;
              incomingPixelCount += 1;
              let weight = PanoramaBlendService.panoramaEdgeWeight(
                sourcePoint.x, sourcePoint.y, store.store.width, store.store.height
              );
              const seamWeight = panoramaSeamCurrentWeight(store.seam, global.x, global.y, 42);
              weight *= 0.04 + seamWeight * 0.96;
              if (composite[offset + 3] > 0) {
                const difference = (Math.abs(composite[offset] - red) +
                  Math.abs(composite[offset + 1] - green) + Math.abs(composite[offset + 2] - blue)) / 3;
                // 动态物体/近景视差处优先沿最小能量接缝单侧取样，静态低差异处宽羽化。
                const agreement = 1 / (1 + difference * difference / (46 * 46));
                weight *= 0.28 + agreement * 0.72;
                if (store.seam !== undefined && seamWeight > 0.35 && seamWeight < 0.65) {
                  seamEvidence[pixel] = Math.max(
                    seamEvidence[pixel], 1 - Math.abs(seamWeight - 0.5) * 6.6
                  );
                }
              } else {
                weight = 1;
              }
              blendMask[pixel] = WorkflowRasterService.byte(weight * 255);
            }
            if (localY % ROWS_PER_YIELD === 0) {
              await WorkflowExecutionRuntimeService.cooperate(context, envelope.job.jobId, state.outputDirectory);
            }
          }
          if (incomingPixelCount > 0) {
            // 金字塔是 CPU 密集计算，单纯包在 async 中不会离开 UI 线程。
            // 三个缓冲区由工作线程消费；这里只接收完整融合且已恢复透明域的新条带。
            composite = await PanoramaBlendService.blendStripeOffMainThread(
              context, envelope.job.jobId, state.outputDirectory,
              composite, incoming, blendMask, bounds.width, rowCount,
              { levels: plan.levels, maximumPixels: WORKFLOW_MAX_STRIPE_PIXELS, maximumBytes: blendBudgetBytes }
            );
          }
        }
        const seamOutput = new Uint8Array(pixelCount * 4);
        for (let pixel = 0; pixel < pixelCount; pixel += 1) {
          const offset = pixel * 4;
          if (seamEvidence[pixel] > 0) {
            seamOutput[offset] = 20;
            seamOutput[offset + 1] = 220;
            seamOutput[offset + 2] = 255;
            seamOutput[offset + 3] = WorkflowRasterService.byte(seamEvidence[pixel] * 235);
          }
        }
        // halo 只参与卷积，不重复写入产物；相邻条带的核心行连续且不含边界截断。
        const coreByteStart = (coreStartRow - startRow) * bounds.width * 4;
        const coreByteEnd = coreByteStart + coreRowCount * bounds.width * 4;
        WorkflowExecutionRuntimeService.writeAllBytes(target.fd, composite.subarray(coreByteStart, coreByteEnd));
        WorkflowExecutionRuntimeService.writeAllBytes(seamTarget.fd, seamOutput.subarray(coreByteStart, coreByteEnd));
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

  private static async blendStripeOffMainThread(
    context: common.Context, jobId: string, outputDirectory: string,
    previous: Uint8Array, incoming: Uint8Array, mask: Uint8Array,
    width: number, height: number, options: MultiBandBlendOptions
  ): Promise<Uint8Array> {
    await WorkflowExecutionRuntimeService.cooperate(context, jobId, outputDirectory);
    const token = WorkflowTaskPoolService.createCancelToken();
    // 轮询只通知工作线程中止，不并发执行 cooperate 的状态确认或临时文件清理。
    const stopPollTimer = setInterval((): void => {
      try {
        WorkflowExecutionRuntimeService.assertJobRunning(context, jobId);
      } catch (_error) {
        WorkflowTaskPoolService.cancel(token);
      }
    }, 200);
    try {
      let result: Uint8Array;
      try {
        result = await WorkflowTaskPoolService.blendPanoramaStripeOwned(
          previous, incoming, mask, width, height, options, token
        );
      } catch (error) {
        // 只转换计算期取消，避免二次确认已经由 cooperate 完成的暂停/取消状态。
        if (token.cancelled) {
          await WorkflowExecutionRuntimeService.cooperate(context, jobId, outputDirectory);
        }
        throw error as Error;
      }
      // 完成计算不代表仍被接受：取消/暂停必须先确认，旧条带不能继续写入产物。
      await WorkflowExecutionRuntimeService.cooperate(context, jobId, outputDirectory);
      return result;
    } finally {
      clearInterval(stopPollTimer);
    }
  }
}
