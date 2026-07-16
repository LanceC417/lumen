// 鸿蒙编辑器的图像信息读取结果结构。

export interface RawExifItem {
  label: string;
  value: string;
}

export interface RawProbeResult {
  status: string;
  imageInfo: string;
  previewStatus: string;
  exifItems: RawExifItem[];
}
