import { ImportedAsset } from './ImportedAsset';

export interface EditorLayer {
  id: string;
  name: string;
  type: string;
  visible: boolean;
  locked: boolean;
  opacity: number;
  assetUri: string;
  color: string;
  x: number;
  y: number;
  width: number;
  height: number;
  rotation: number;
  scaleX: number;
  scaleY: number;
  blendMode: string;
}

export interface CanvasViewport {
  zoom: number;
  offsetX: number;
  offsetY: number;
  rotation: number;
}

export interface EditorDocument {
  projectId: string;
  projectName: string;
  documentVersion: number;
  width: number;
  height: number;
  colorProfile: string;
  hasImportedAsset: boolean;
  importedAsset: ImportedAsset;
  layers: EditorLayer[];
}

export interface EditorSession {
  document: EditorDocument;
  viewport: CanvasViewport;
  selectedLayerId: string;
  activeTool: string;
  activePanel: string;
  dirty: boolean;
}

export interface ContinuationPayload {
  schemaVersion: number;
  projectId: string;
  projectName: string;
  documentVersion: number;
  selectedLayerId: string;
  activeTool: string;
  activePanel: string;
  dirty: boolean;
  viewport: CanvasViewport;
  assetUri: string;
  assetDigestHint: string;
  createdAtText: string;
}
