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

export interface RenderProbeResult {
  status: string;
  scale: number;
  offsetX: number;
  offsetY: number;
}

export interface LayerPreviewItem {
  id: string;
  name: string;
  visible: boolean;
  opacity: number;
  color: string;
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface ProjectSessionResult {
  status: string;
  path: string;
  documentVersion: number;
  layerCount: number;
  importedUri: string;
}

export interface ProjectRoundTripResult {
  status: string;
  path: string;
  layerCount: number;
  documentVersion: number;
  importedUri: string;
}

export interface ExportPreviewResult {
  path: string;
  format: string;
  width: number;
  height: number;
  exportedAt: string;
}
