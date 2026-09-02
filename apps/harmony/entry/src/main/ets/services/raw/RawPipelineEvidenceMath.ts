export type ParsedRawWorkingPrecision = 'RGBA_F16' | 'RGBA_8888';
export type ParsedRawWorkingTransfer = 'SCENE_LINEAR' | 'SRGB_ENCODED';
export type ParsedRawWorkingPrimaries = 'REC2020_D65' | 'SRGB_D65' | 'UNKNOWN';
export type ParsedRawDecoderBackend = 'LIBRAW_SENSOR_LINEAR' | 'IMAGEKIT_RENDERED_RGB';
export type ParsedRawProcessingDomain = 'SCENE_LINEAR_REC2020' |
  'RENDERED_RGB_UNKNOWN_TRANSFER';
export type ParsedRawSourceSignalPrecisionStatus = 'VERIFIED' | 'UNVERIFIED';

export interface RawPipelineEvidenceDescriptor {
  decoderBackend: ParsedRawDecoderBackend;
  processingDomain: ParsedRawProcessingDomain;
  workingPrimaries: ParsedRawWorkingPrimaries;
  workingProfileVerified: boolean;
  workingStorageBitsPerChannel: number;
  sourceSignalPrecisionStatus: ParsedRawSourceSignalPrecisionStatus;
  sensorPipelineVerified: boolean;
  sceneLinearVerified: boolean;
  outputContainerBitsPerChannel?: number;
  outputContainerBitDepthVerified: boolean;
  outputEffectiveBitsPerChannel?: number;
  outputEffectiveBitDepthVerified: boolean;
  warnings: string[];
}

/**
 * 从可观察事实生成精度描述。
 *
 * ImageKit 返回 RGBA_F16 只能证明 PixelMap 使用半浮点存储，不能证明解码器从 RAW
 * 保留了超过 8 位的源信号，更不能证明它是 scene-linear。只有最终容器降到 8 位，
 * 或整个编辑缓冲明确为 RGBA_8888 时，才可给出“最终有效精度上限为 8 位”的结论。
 */
export function describeImageKitRawPipeline(workingPrecision: ParsedRawWorkingPrecision,
  outputContainerBitsPerChannel?: number): RawPipelineEvidenceDescriptor {
  if (workingPrecision !== 'RGBA_F16' && workingPrecision !== 'RGBA_8888') {
    throw new RangeError(`Unsupported RAW working precision: ${workingPrecision}`);
  }
  if (outputContainerBitsPerChannel !== undefined &&
    (!Number.isInteger(outputContainerBitsPerChannel) || outputContainerBitsPerChannel <= 0 ||
      outputContainerBitsPerChannel > 64)) {
    throw new RangeError('Output container precision must be an integer between 1 and 64');
  }
  const storageBits = workingPrecision === 'RGBA_F16' ? 16 : 8;
  let effectiveBits: number | undefined = undefined;
  if (outputContainerBitsPerChannel !== undefined && outputContainerBitsPerChannel <= 8) {
    effectiveBits = outputContainerBitsPerChannel;
  } else if (workingPrecision === 'RGBA_8888') {
    effectiveBits = 8;
  }
  const warnings: string[] = [
    '当前解码器只向 Lumen 返回已处理 RGB，没有暴露 Bayer/CFA 样本；黑白场、坏点、去马赛克和相机矩阵未由 Lumen 原生管线验证。',
    `${workingPrecision} 仅描述 PixelMap 存储格式；RAW 来源有效精度和 scene-linear 状态未验证。`
  ];
  if (outputContainerBitsPerChannel !== undefined && outputContainerBitsPerChannel > 8 &&
    effectiveBits === undefined) {
    warnings.push(
      `${outputContainerBitsPerChannel} 位输出只证明文件容器位深；在来源信号未验证前不会标记为有效高位深成片。`
    );
  }
  return {
    decoderBackend: 'IMAGEKIT_RENDERED_RGB',
    processingDomain: 'RENDERED_RGB_UNKNOWN_TRANSFER',
    workingPrimaries: 'UNKNOWN',
    workingProfileVerified: false,
    workingStorageBitsPerChannel: storageBits,
    sourceSignalPrecisionStatus: 'UNVERIFIED',
    sensorPipelineVerified: false,
    sceneLinearVerified: false,
    outputContainerBitsPerChannel,
    outputContainerBitDepthVerified: outputContainerBitsPerChannel !== undefined,
    outputEffectiveBitsPerChannel: effectiveBits,
    outputEffectiveBitDepthVerified: effectiveBits !== undefined,
    warnings
  };
}

/** 固定版本 LibRaw 解包、线性 16-bit TIFF 与最终容器共同形成可审计的精度证据。 */
export function describeNativeRawPipeline(workingPrecision: ParsedRawWorkingPrecision,
  sourceBitsPerSample: number, outputContainerBitsPerChannel?: number,
  workingTransfer: ParsedRawWorkingTransfer = workingPrecision === 'RGBA_F16'
    ? 'SCENE_LINEAR' : 'SRGB_ENCODED',
  workingPrimaries: ParsedRawWorkingPrimaries = workingPrecision === 'RGBA_F16'
    ? 'REC2020_D65' : 'SRGB_D65',
  workingProfileVerified: boolean = true): RawPipelineEvidenceDescriptor {
  if (workingPrecision !== 'RGBA_F16' && workingPrecision !== 'RGBA_8888') {
    throw new RangeError(`Unsupported RAW working precision: ${workingPrecision}`);
  }
  if (!Number.isInteger(sourceBitsPerSample) || sourceBitsPerSample < 8 || sourceBitsPerSample > 32) {
    throw new RangeError('Native RAW source precision must be an integer between 8 and 32');
  }
  if (outputContainerBitsPerChannel !== undefined &&
    (!Number.isInteger(outputContainerBitsPerChannel) || outputContainerBitsPerChannel <= 0 ||
      outputContainerBitsPerChannel > 64)) {
    throw new RangeError('Output container precision must be an integer between 1 and 64');
  }
  const storageBits = workingPrecision === 'RGBA_F16' ? 16 : 8;
  const outputBits = outputContainerBitsPerChannel === undefined
    ? undefined
    : Math.min(sourceBitsPerSample, storageBits, outputContainerBitsPerChannel);
  const warnings: string[] = [];
  if (workingPrecision === 'RGBA_8888') {
    warnings.push('当前设备把 Native 16-bit 基础 TIFF 降为 RGBA_8888 工作缓冲，最终有效精度上限为 8 位。');
  }
  if (workingTransfer !== 'SCENE_LINEAR') {
    warnings.push('Native 基础 TIFF 为线性，但当前工作缓冲不是已验证的 scene-linear；不能把基础文件证据冒充成工作缓冲证据。');
  }
  if (workingPrimaries !== (workingPrecision === 'RGBA_F16' ? 'REC2020_D65' : 'SRGB_D65') ||
    !workingProfileVerified) {
    warnings.push('ImageKit 工作缓冲的原色/profile 没有通过目标合同复检，不能宣称 Rec.2020 输入边界已验证。');
  }
  if (outputContainerBitsPerChannel !== undefined && outputContainerBitsPerChannel < sourceBitsPerSample) {
    warnings.push(`最终容器为 ${outputContainerBitsPerChannel} 位/通道，低于 RAW 源 ${sourceBitsPerSample} 位。`);
  }
  return {
    decoderBackend: 'LIBRAW_SENSOR_LINEAR',
    processingDomain: workingPrecision === 'RGBA_F16' && workingTransfer === 'SCENE_LINEAR' &&
      workingPrimaries === 'REC2020_D65' && workingProfileVerified
      ? 'SCENE_LINEAR_REC2020' : 'RENDERED_RGB_UNKNOWN_TRANSFER',
    workingPrimaries,
    workingProfileVerified,
    workingStorageBitsPerChannel: storageBits,
    sourceSignalPrecisionStatus: 'VERIFIED',
    sensorPipelineVerified: true,
    sceneLinearVerified: workingTransfer === 'SCENE_LINEAR' && workingPrimaries === 'REC2020_D65' &&
      workingProfileVerified,
    outputContainerBitsPerChannel,
    outputContainerBitDepthVerified: outputContainerBitsPerChannel !== undefined,
    outputEffectiveBitsPerChannel: outputBits,
    outputEffectiveBitDepthVerified: outputBits !== undefined,
    warnings
  };
}
