export type ExportPrecisionBits = 8 | 16;

export interface ExportPrecisionDescriptor {
  containerBitsPerChannel: ExportPrecisionBits;
  effectiveBitsPerChannel: ExportPrecisionBits;
  promotedFromLowerPrecision: boolean;
  reducedToContainerPrecision: boolean;
  warning: string;
}

/**
 * 区分“文件容器样本宽度”和“渲染数据真实有效精度”。
 *
 * 16-bit TIFF 可以是完全合法的 16-bit 整数文件，但若上游只有 RGBA8888，value * 257
 * 只会扩展数值域，不会恢复已经丢失的色阶。调用方必须分别展示两者，不能把容器位深
 * 当作高位深编辑管线已经成立的证据。
 */
export function describeExportPrecision(format: string,
  workingBitsPerChannel: ExportPrecisionBits): ExportPrecisionDescriptor {
  if (format !== 'JPEG' && format !== 'PNG' && format !== 'TIFF') {
    throw new RangeError(`Unsupported export format: ${format}`);
  }
  if (workingBitsPerChannel !== 8 && workingBitsPerChannel !== 16) {
    throw new RangeError('Working precision must be 8 or 16 bits per channel');
  }
  const containerBitsPerChannel: ExportPrecisionBits = format === 'TIFF' ? 16 : 8;
  const effectiveBitsPerChannel: ExportPrecisionBits = workingBitsPerChannel < containerBitsPerChannel
    ? workingBitsPerChannel : containerBitsPerChannel;
  const promotedFromLowerPrecision = containerBitsPerChannel > effectiveBitsPerChannel;
  const reducedToContainerPrecision = workingBitsPerChannel > containerBitsPerChannel;
  return {
    containerBitsPerChannel,
    effectiveBitsPerChannel,
    promotedFromLowerPrecision,
    reducedToContainerPrecision,
    warning: promotedFromLowerPrecision
      ? `${containerBitsPerChannel} 位容器由 ${effectiveBitsPerChannel} 位/通道渲染结果扩展写入，` +
        '文件格式有效但不会恢复上游已丢失的图像精度。'
      : (reducedToContainerPrecision
        ? `${workingBitsPerChannel} 位/通道渲染结果被 ${containerBitsPerChannel} 位容器量化写入。`
        : '')
  };
}
