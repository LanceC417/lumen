import { RawDevelopmentCapability } from './RawDevelopmentContracts';
import { IMAGEKIT_LINEAR_REC2020_PROFILE_ID } from '../render/WorkingRasterColorContracts';

export interface RawCapabilityFactoryInput {
  apiLevel: number;
  sourceFormats: string[];
  outputFormats: string[];
  supportsDng: boolean;
  supportsPng: boolean;
  supportsTiff: boolean;
  maximumPixelMapBytes: number;
  maximumTileBytes: number;
  releaseReady: boolean;
}

/** 统一生成对外 RAW 能力声明，避免探测服务和 UI 各自维护不同口径。 */
export function createRawDevelopmentCapability(input: RawCapabilityFactoryInput): RawDevelopmentCapability {
  return {
    apiLevel: input.apiLevel,
    sourceFormats: input.sourceFormats,
    outputFormats: input.outputFormats,
    supportsDngByDeclaredMime: input.supportsDng,
    supportsPngOutput: input.supportsPng,
    supportsTiffOutput: input.supportsTiff,
    preferredWorkingPrecision: 'RGBA_F16',
    preferredWorkingPrimaries: 'REC2020_D65',
    preferredWorkingTransfer: 'SCENE_LINEAR',
    workingProfileId: IMAGEKIT_LINEAR_REC2020_PROFILE_ID,
    decoderBackend: 'LIBRAW_SENSOR_LINEAR',
    processingDomain: 'SCENE_LINEAR_REC2020',
    sensorMosaicAccessible: true,
    sensorPipelineVerified: true,
    sceneLinearVerified: true,
    sourceSignalPrecisionVerified: true,
    fullRawMvpReady: input.releaseReady,
    maximumPixelMapBytes: input.maximumPixelMapBytes,
    maximumTileBytes: input.maximumTileBytes,
    notes: [
      'RAW 由仓库固定版本 LibRaw 0.22.2 完成格式解包、黑白电平、去马赛克、相机白平衡/矩阵和高光重建。',
      'Native 基础输出固定为 Rec.2020/D65 线性 16-bit TIFF；ImageKit 依据 ICC 显式转换并复检工作 profile。',
      '相机白名单、ColorChecker 和目标设备内存/耗时仍由发布回归门禁决定，不以引擎可编译替代。'
    ]
  };
}
