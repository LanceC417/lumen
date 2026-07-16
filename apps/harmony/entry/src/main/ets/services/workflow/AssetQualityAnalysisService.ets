import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import {
  AssetSet,
  WorkflowAsset,
  WorkflowAssetQualityAnalysis,
  WorkflowDiagnostic
} from '../../models/LandscapeWorkflow';
import {
  analyzeRgbaQuality,
  AssetQualityMetrics,
  createLumaGridSignature,
  qualityReasonCodes,
  recommendReferenceAsset,
  ReferenceCandidate
} from './AssetQualityMath';

const ASSET_ANALYSIS_VERSION: number = 2;
const ANALYSIS_LONG_EDGE: number = 256;

interface AnalysisSize {
  width: number;
  height: number;
}

interface ImageInfoValue {
  size: AnalysisSize;
}

interface AnalysisPixels {
  pixels: Uint8Array;
  width: number;
  height: number;
}

interface SourceHandle {
  file: fileIo.File;
  source: image.ImageSource;
}

/**
 * 在本机缩略图上完成素材质量分析与参考帧推荐。分析结论会进入 AssetSet 持久化，
 * 工作流执行只消费用户最终选中的素材与参考帧，不依赖页面临时状态。
 */
export class AssetQualityAnalysisService {
  static async analyze(assetSet: AssetSet): Promise<void> {
    const candidates: ReferenceCandidate[] = [];
    for (let index = 0; index < assetSet.assets.length; index += 1) {
      const asset = assetSet.assets[index];
      asset.included = asset.state === 'available';
      AssetQualityAnalysisService.removeAnalysisDiagnostics(asset);
      if (asset.state !== 'available' || asset.localUri === '') {
        asset.qualityAnalysis = AssetQualityAnalysisService.unavailableAnalysis('素材不可用');
        continue;
      }
      try {
        const decoded = await AssetQualityAnalysisService.decodeThumbnail(asset.localUri);
        const metrics = analyzeRgbaQuality(decoded.pixels, decoded.width, decoded.height);
        asset.qualityAnalysis = AssetQualityAnalysisService.readyAnalysis(
          metrics,
          createLumaGridSignature(decoded.pixels, decoded.width, decoded.height)
        );
        candidates.push({
          assetId: asset.assetId,
          meanLuminance: metrics.meanLuminance,
          contrast: metrics.contrast,
          sharpness: metrics.sharpness,
          noiseLevel: metrics.noiseLevel,
          clippingRatio: metrics.shadowClippingRatio + metrics.highlightClippingRatio,
          qualityScore: metrics.qualityScore
        });
        AssetQualityAnalysisService.appendQualityDiagnostics(asset, metrics);
      } catch (error) {
        const reason = (error as Error).message.trim() === '' ? '当前设备无法分析这张素材' : (error as Error).message;
        asset.qualityAnalysis = AssetQualityAnalysisService.unavailableAnalysis(reason);
        asset.diagnostics.push(AssetQualityAnalysisService.diagnostic(
          'warning', 'QUALITY_ANALYSIS_UNAVAILABLE', asset.assetId,
          `${asset.displayName} 暂时无法完成质量分析`, '仍可参与处理；也可以换一张可解码素材作为参考帧。'
        ));
      }
    }
    assetSet.analysisVersion = ASSET_ANALYSIS_VERSION;
    assetSet.recommendedReferenceAssetId = recommendReferenceAsset(candidates, assetSet.workflowKind);
  }

  private static async decodeThumbnail(path: string): Promise<AnalysisPixels> {
    const handle = AssetQualityAnalysisService.openSource(path);
    let pixelMap: image.PixelMap | undefined = undefined;
    try {
      const info = await handle.source.getImageInfo(0) as ImageInfoValue;
      const size = AssetQualityAnalysisService.fitLongEdge(info.size.width, info.size.height, ANALYSIS_LONG_EDGE);
      pixelMap = await handle.source.createPixelMap({
        desiredSize: size,
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false
      });
      const decodedInfo = await pixelMap.getImageInfo() as ImageInfoValue;
      const buffer = new ArrayBuffer(decodedInfo.size.width * decodedInfo.size.height * 4);
      await pixelMap.readPixelsToBuffer(buffer);
      return {
        pixels: new Uint8Array(buffer),
        width: decodedInfo.size.width,
        height: decodedInfo.size.height
      };
    } finally {
      if (pixelMap !== undefined) {
        try {
          await pixelMap.release();
        } catch (_error) {
        }
      }
      await AssetQualityAnalysisService.closeSource(handle);
    }
  }

  private static openSource(path: string): SourceHandle {
    let opened: fileIo.File | undefined = undefined;
    try {
      opened = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const source = image.createImageSource(opened.fd);
      if (source === undefined) {
        throw new Error('系统没有可用的图像解码器');
      }
      return { file: opened, source };
    } catch (error) {
      if (opened !== undefined) {
        try {
          fileIo.closeSync(opened);
        } catch (_closeError) {
        }
      }
      throw new Error((error as Error).message);
    }
  }

  private static async closeSource(handle: SourceHandle): Promise<void> {
    try {
      await handle.source.release();
    } catch (_error) {
    }
    try {
      fileIo.closeSync(handle.file);
    } catch (_error) {
    }
  }

  private static fitLongEdge(width: number, height: number, longEdge: number): AnalysisSize {
    if (width <= 0 || height <= 0) {
      throw new Error('素材没有有效像素尺寸');
    }
    if (width >= height) {
      return { width: longEdge, height: Math.max(2, Math.round(height * longEdge / width)) };
    }
    return { width: Math.max(2, Math.round(width * longEdge / height)), height: longEdge };
  }

  private static readyAnalysis(metrics: AssetQualityMetrics, visualSignature: number[]): WorkflowAssetQualityAnalysis {
    return {
      analysisVersion: ASSET_ANALYSIS_VERSION,
      status: 'analyzed',
      meanLuminance: metrics.meanLuminance,
      contrast: metrics.contrast,
      sharpness: metrics.sharpness,
      noiseLevel: metrics.noiseLevel,
      shadowClippingRatio: metrics.shadowClippingRatio,
      highlightClippingRatio: metrics.highlightClippingRatio,
      qualityScore: metrics.qualityScore,
      reasonCodes: qualityReasonCodes(metrics),
      visualSignature,
      evaluatedAt: new Date().toISOString()
    };
  }

  private static unavailableAnalysis(reason: string): WorkflowAssetQualityAnalysis {
    return {
      analysisVersion: ASSET_ANALYSIS_VERSION,
      status: 'unavailable',
      meanLuminance: 0,
      contrast: 0,
      sharpness: 0,
      noiseLevel: 0,
      shadowClippingRatio: 0,
      highlightClippingRatio: 0,
      qualityScore: 0,
      reasonCodes: [],
      evaluatedAt: new Date().toISOString(),
      unavailableReason: reason
    };
  }

  private static appendQualityDiagnostics(asset: WorkflowAsset, metrics: AssetQualityMetrics): void {
    if (metrics.qualityScore < 28) {
      asset.diagnostics.push(AssetQualityAnalysisService.diagnostic(
        'warning', 'LOW_QUALITY_SCORE', asset.assetId,
        `${asset.displayName} 可能存在明显模糊或曝光问题`, '放大检查后决定是否让它参与处理。'
      ));
    }
    if (metrics.highlightClippingRatio > 0.15) {
      asset.diagnostics.push(AssetQualityAnalysisService.diagnostic(
        'warning', 'HIGHLIGHT_CLIPPING', asset.assetId,
        `${asset.displayName} 有较多高光区域达到白场`, 'HDR 或延时任务中可保留，但不建议作为默认参考帧。'
      ));
    }
    if (metrics.noiseLevel > 0.48) {
      asset.diagnostics.push(AssetQualityAnalysisService.diagnostic(
        'warning', 'HIGH_NOISE', asset.assetId,
        `${asset.displayName} 的平坦区域存在较强高频噪声`, '降噪堆栈可保留；其他任务建议优先选择噪声更低的参考帧。'
      ));
    }
  }

  private static removeAnalysisDiagnostics(asset: WorkflowAsset): void {
    asset.diagnostics = asset.diagnostics.filter((item: WorkflowDiagnostic): boolean =>
      item.code !== 'QUALITY_ANALYSIS_UNAVAILABLE' && item.code !== 'LOW_QUALITY_SCORE' &&
      item.code !== 'HIGHLIGHT_CLIPPING' && item.code !== 'HIGH_NOISE');
  }

  private static diagnostic(severity: 'info' | 'warning', code: string, subjectId: string,
    message: string, recoverySuggestion: string): WorkflowDiagnostic {
    return {
      id: util.generateRandomUUID(),
      occurredAt: new Date().toISOString(),
      severity,
      scope: 'asset',
      code,
      subjectId,
      message,
      recoverySuggestion
    };
  }
}
