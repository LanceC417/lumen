import { RawDevelopmentCapability } from './RawDevelopmentContracts';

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
    decoderBackend: 'LIBRAW_SENSOR_LINEAR',
    processingDomain: 'SCENE_LINEAR_CAMERA_PROFILED_RGB',
    sensorMosaicAccessible: true,
    sensorPipelineVerified: true,
    sceneLinearVerified: true,
    sourceSignalPrecisionVerified: true,
    fullRawMvpReady: input.releaseReady,
    maximumPixelMapBytes: input.maximumPixelMapBytes,
    maximumTileBytes: input.maximumTileBytes,
    notes: [
      'RAW 由仓库固定版本 LibRaw 0.22.2 完成格式解包、黑白电平、去马赛克、相机白平衡/矩阵和高光重建。',
      'Native 基础输出固定为线性 16-bit TIFF，交互预览与最终导出从同一基础像素派生。',
      '相机白名单、ColorChecker 和目标设备内存/耗时仍由发布回归门禁决定，不以引擎可编译替代。'
    ]
  };
}
