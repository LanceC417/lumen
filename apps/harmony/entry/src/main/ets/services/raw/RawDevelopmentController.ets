import { common } from '@kit.AbilityKit';
import { EditorSession } from '../../models/EditorSession';
import { RawOutputFormat } from '../../models/RawOutputContracts';
import { EditorSessionService } from '../editor/EditorSessionService';
import { ImportService } from '../import/ImportService';
import {
  RawDevelopmentCancelToken,
  RawDevelopmentCapability,
  RawDevelopmentProgress,
  RawDevelopmentResult
} from './RawDevelopmentContracts';
import { RawDevelopmentService } from './RawDevelopmentService';

export interface RawDevelopmentControllerInput {
  sourceUri: string;
  sourceFileName: string;
  outputFormat: RawOutputFormat;
  exposureEv: number;
  temperatureKelvin: number;
  tint: number;
  highlightProtection: number;
}

export interface RawDevelopmentControllerOutcome {
  session: EditorSession;
  result: RawDevelopmentResult;
  statusMessage: string;
  dialogMessage: string;
}

/**
 * 全分辨率 RAW 显影控制器。
 *
 * 显影、托管输出和 RAW 图层更新必须作为一个完整事务顺序执行；页面只显示进度并发布最终会话。
 * 取消令牌由控制器持有，避免弹窗关闭后页面仍遗留一个可复用的旧令牌。
 */
export class RawDevelopmentController {
  private cancelToken: RawDevelopmentCancelToken | undefined = undefined;

  static capability(): RawDevelopmentCapability {
    return RawDevelopmentService.capability();
  }

  cancel(): boolean {
    if (this.cancelToken === undefined) return false;
    this.cancelToken.cancelled = true;
    return true;
  }

  async develop(context: common.Context, session: EditorSession, input: RawDevelopmentControllerInput,
    onProgress: (progress: number, message: string) => void): Promise<RawDevelopmentControllerOutcome> {
    if (this.cancelToken !== undefined) {
      throw new Error('已有 RAW 显影任务正在运行');
    }
    const token: RawDevelopmentCancelToken = { cancelled: false };
    this.cancelToken = token;
    try {
      const result = await RawDevelopmentService.develop({
        context,
        uri: input.sourceUri,
        fileName: input.sourceFileName,
        outputFormat: input.outputFormat,
        outputBaseName: input.sourceFileName,
        allowPngFallback: true,
        adjustments: {
          exposureEv: input.exposureEv,
          temperatureKelvin: Math.round(input.temperatureKelvin),
          tint: input.tint,
          highlightProtection: input.highlightProtection / 100
        },
        cancelToken: token
      }, (progress: RawDevelopmentProgress): void => {
        onProgress(progress.total <= 0 ? 0 : progress.completed / progress.total, progress.message);
      });
      const resultAsset = await ImportService.createManagedAsset(result.path);
      const nextSession = EditorSessionService.upsertRawDevelopmentLayer(session, {
        asset: resultAsset,
        rawSourceUri: input.sourceUri,
        rawSourceFileName: input.sourceFileName,
        exposureEv: result.adjustments.exposureEv,
        temperatureKelvin: result.adjustments.temperatureKelvin,
        tint: result.adjustments.tint,
        highlightProtection: result.adjustments.highlightProtection,
        workingPrecision: result.workingPrecision,
        workingPrimaries: result.workingPrimaries,
        workingTransfer: result.workingTransfer,
        workingProfileId: result.workingProfileId,
        workingProfileVerified: result.workingProfileVerified,
        outputBitsPerChannel: result.outputBitsPerChannel
      });
      const containerBits = result.outputContainerBitsPerChannel === undefined
        ? '输出容器位深未报告' : `${result.outputContainerBitsPerChannel} 位容器`;
      const effectiveBits = result.outputEffectiveBitsPerChannel === undefined
        ? '来源有效精度未验证' : `有效精度 ${result.outputEffectiveBitsPerChannel} 位/通道`;
      const workingStorage = result.workingPrecision === 'RGBA_F16'
        ? '16 位浮点存储缓冲' : '8 位存储缓冲';
      return {
        session: nextSession,
        result,
        statusMessage: `RAW 显影完成 · ${workingStorage} · ${containerBits} · ${effectiveBits}`,
        dialogMessage: result.warnings.length === 0 ? 'RAW 显影完成' : result.warnings[0]
      };
    } finally {
      if (this.cancelToken === token) this.cancelToken = undefined;
    }
  }
}
