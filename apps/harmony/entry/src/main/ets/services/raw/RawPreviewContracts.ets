import { common } from '@kit.AbilityKit';
import {
  RawDevelopmentAdjustments,
  RawDevelopmentProgressHandler
} from './RawDevelopmentContracts';

export type RawPreviewErrorCode =
  'INVALID_REQUEST' |
  'INVALID_SIZE' |
  'CANCELLED' |
  'STALE_REQUEST' |
  'PREVIEW_FAILED';

/** consumerId 建议使用编辑会话/图层 ID；version 必须由调用方单调递增。 */
export interface RawPreviewToken {
  consumerId: string;
  version: number;
  cancelled: boolean;
}

export interface RawPreviewRequest {
  context: common.Context;
  uri: string;
  fileName?: string;
  adjustments: RawDevelopmentAdjustments;
  /** 64..2048，推荐 Pad 工作台使用 1200..1600。 */
  maximumLongEdge: number;
  onProgress?: RawDevelopmentProgressHandler;
}

export interface RawPreviewResult {
  uri: string;
  /** 真实 RAW 低分辨率解码、未应用滑块参数的 PNG，可用于“按住查看未调整”。 */
  neutralUri: string;
  width: number;
  height: number;
  sourceUri: string;
  fileName: string;
  maximumLongEdge: number;
  adjustments: RawDevelopmentAdjustments;
  /** 调参后显示空间的接近黑场比例，不代表 RAW 传感器原始欠曝比例。 */
  shadowClippingRatio: number;
  /** 调参后显示空间的接近白场比例，不代表 RAW 传感器原始过曝比例。 */
  highlightClippingRatio: number;
  clippingSampleCount: number;
  bytesWritten: number;
  durationMs: number;
  warnings: string[];
  consumerId: string;
  requestVersion: number;
  cacheKey: string;
  fromCache: boolean;
  baseDecodeReused: boolean;
  deduplicated: boolean;
}

export class RawPreviewError extends Error {
  readonly code: RawPreviewErrorCode;
  readonly recoverable: boolean;

  constructor(code: RawPreviewErrorCode, message: string, recoverable: boolean = true) {
    super(message);
    this.name = 'RawPreviewError';
    this.code = code;
    this.recoverable = recoverable;
  }
}
