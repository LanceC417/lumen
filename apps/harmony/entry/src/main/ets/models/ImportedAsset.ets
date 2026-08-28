export type ImportSource = '图库' | '文件';

export interface ImportedAsset {
  source: ImportSource;
  originalUri?: string;
  uri: string;
  /** 已复位 EXIF 方向、可由 ArkUI 稳定显示的派生预览；原文件仍由 uri 保存。 */
  displayUri?: string;
  fileName: string;
  extension: string;
  isRawCandidate: boolean;
  sizeText: string;
  sizeBytes: number;
  modifiedTimeText: string;
  isOriginalPhoto: boolean;
  pixelWidth?: number;
  pixelHeight?: number;
  hasTransparency?: boolean;
}
