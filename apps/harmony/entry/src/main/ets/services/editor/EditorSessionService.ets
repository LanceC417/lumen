import { ImportedAsset } from '../../models/ImportedAsset';
import { CanvasViewport, EditorDocument, EditorLayer, EditorSession } from '../../models/EditorSession';

const EMPTY_EDITOR_ASSET: ImportedAsset = {
  source: '文件',
  uri: '',
  fileName: '',
  extension: '',
  isRawCandidate: false,
  sizeText: '',
  sizeBytes: 0,
  modifiedTimeText: '',
  isOriginalPhoto: false
};

const DEFAULT_VIEWPORT: CanvasViewport = {
  zoom: 1,
  offsetX: 0,
  offsetY: 0,
  rotation: 0
};

const RENDER_CANVAS_WIDTH = 520;
const RENDER_CANVAS_HEIGHT = 360;
const MIN_LAYER_SIZE = 56;
const DEFAULT_SCALE = 1;
const DEFAULT_ROTATION = 0;
const DEFAULT_BLEND_MODE = 'normal';
const BLEND_OPTIONS = ['normal', 'screen', 'multiply', 'overlay'];

interface LayerBounds {
  x: number;
  y: number;
  width: number;
  height: number;
}

interface LayerMeta extends LayerBounds {
  rotation: number;
  scaleX: number;
  scaleY: number;
  blendMode: string;
}

export class EditorSessionService {
  static createBlankSession(): EditorSession {
    const document = EditorSessionService.createDocument(undefined, '未命名项目');
    return EditorSessionService.createSession(document);
  }

  static createSessionFromAsset(asset: ImportedAsset): EditorSession {
    const projectName = asset.fileName === '' ? '导入项目' : asset.fileName;
    const document = EditorSessionService.createDocument(asset, projectName);
    return EditorSessionService.createSession(document);
  }

  static appendAssetAsLayer(session: EditorSession, asset: ImportedAsset): EditorSession {
    const nextLayers = session.document.layers.slice();
    nextLayers.push(EditorSessionService.createAssetLayer(asset, session.document.layers.length + 1));

    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.hasImportedAsset = true;
    if (!session.document.hasImportedAsset) {
      nextDocument.importedAsset = asset;
    }
    nextDocument.layers = nextLayers;

    const selectedLayerIndex = nextLayers.length - 1;
    const selectedLayerId = nextLayers[selectedLayerIndex].id;
    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId,
      activeTool: session.activeTool,
      activePanel: '图层',
      dirty: true
    };
  }

  static updateViewport(session: EditorSession, viewport: CanvasViewport): EditorSession {
    return {
      document: EditorSessionService.copyDocument(session.document),
      viewport: EditorSessionService.copyViewport(viewport),
      selectedLayerId: session.selectedLayerId,
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: true
    };
  }

  static updateTool(session: EditorSession, activeTool: string): EditorSession {
    return {
      document: EditorSessionService.copyDocument(session.document),
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: session.selectedLayerId,
      activeTool,
      activePanel: session.activePanel,
      dirty: true
    };
  }

  static updateSelectedLayer(session: EditorSession, layerId: string): EditorSession {
    return {
      document: EditorSessionService.copyDocument(session.document),
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: layerId,
      activeTool: session.activeTool,
      activePanel: '图层',
      dirty: true
    };
  }

  static updateActivePanel(session: EditorSession, activePanel: string): EditorSession {
    return {
      document: EditorSessionService.copyDocument(session.document),
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: session.selectedLayerId,
      activeTool: session.activeTool,
      activePanel,
      dirty: session.dirty
    };
  }

  static updateLayerVisibility(session: EditorSession, layerId: string): EditorSession {
    let changed = false;
    const nextLayers = EditorSessionService.changeLayer(
      session.document.layers,
      layerId,
      (layer: EditorLayer) => {
        changed = true;
        const nextLayer = EditorSessionService.copyLayer(layer);
        nextLayer.visible = !layer.visible;
        return nextLayer;
      }
    );

    if (!changed) {
      return session;
    }

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static updateLayerOpacity(session: EditorSession, layerId: string, delta: number): EditorSession {
    let changed = false;
    const nextLayers = EditorSessionService.changeLayer(
      session.document.layers,
      layerId,
      (layer: EditorLayer) => {
        changed = true;
        const nextLayer = EditorSessionService.copyLayer(layer);
        nextLayer.opacity = Math.max(0.1, Math.min(1, layer.opacity + delta));
        return nextLayer;
      }
    );

    if (!changed) {
      return session;
    }

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static moveLayerUp(session: EditorSession, layerId: string): EditorSession {
    const sourceIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (sourceIndex <= 0) {
      return session;
    }

    const nextLayers = session.document.layers.slice();
    const upperLayer = nextLayers[sourceIndex - 1];
    nextLayers[sourceIndex - 1] = nextLayers[sourceIndex];
    nextLayers[sourceIndex] = upperLayer;

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static moveLayerDown(session: EditorSession, layerId: string): EditorSession {
    const sourceIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (sourceIndex < 0 || sourceIndex >= session.document.layers.length - 1) {
      return session;
    }

    const nextLayers = session.document.layers.slice();
    const lowerLayer = nextLayers[sourceIndex + 1];
    nextLayers[sourceIndex + 1] = nextLayers[sourceIndex];
    nextLayers[sourceIndex] = lowerLayer;

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static toggleLayerLock(session: EditorSession, layerId: string): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.locked = !layer.locked;
      return nextLayer;
    });

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static cycleLayerBlendMode(session: EditorSession, layerId: string): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.blendMode = EditorSessionService.getNextBlendMode(layer.blendMode);
      return nextLayer;
    });

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static markSaved(session: EditorSession): EditorSession {
    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.documentVersion = session.document.documentVersion + 1;
    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: session.selectedLayerId,
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: false
    };
  }

  static cloneSession(session: EditorSession): EditorSession {
    return JSON.parse(JSON.stringify(session)) as EditorSession;
  }

  private static createSession(document: EditorDocument): EditorSession {
    const defaultViewport = EditorSessionService.copyViewport(DEFAULT_VIEWPORT);
    return {
      document,
      viewport: defaultViewport,
      selectedLayerId: document.layers[0].id,
      activeTool: '移动',
      activePanel: '图层',
      dirty: false
    };
  }

  private static createDocument(asset: ImportedAsset | undefined, projectName: string): EditorDocument {
    let baseLayers = EditorSessionService.createStarterLayers();
    if (asset !== undefined) {
      baseLayers = EditorSessionService.createImportedAssetLayers(asset);
    }

    const importedAsset = asset === undefined ? EMPTY_EDITOR_ASSET : asset;
    const hasImportedAsset = asset !== undefined;
    return {
      projectId: `local-${Date.now()}`,
      projectName,
      documentVersion: 1,
      width: 6000,
      height: 4000,
      colorProfile: 'Display P3',
      hasImportedAsset,
      importedAsset,
      layers: baseLayers
    };
  }

  private static createStarterLayers(): EditorLayer[] {
    const backgroundMeta = EditorSessionService.createLayerMeta('背景', 1);
    const shapeMeta = EditorSessionService.createLayerMeta('形状', 2);

    const backgroundLayer: EditorLayer = {
      id: 'background-1',
      name: '空白背景',
      type: '背景',
      visible: true,
      locked: true,
      opacity: 1,
      assetUri: '',
      color: '#E2E8F0',
      x: backgroundMeta.x,
      y: backgroundMeta.y,
      width: backgroundMeta.width,
      height: backgroundMeta.height,
      rotation: backgroundMeta.rotation,
      scaleX: backgroundMeta.scaleX,
      scaleY: backgroundMeta.scaleY,
      blendMode: backgroundMeta.blendMode
    };

    const shapeLayer: EditorLayer = {
      id: 'shape-1',
      name: '形状图层',
      type: '形状',
      visible: true,
      locked: false,
      opacity: 0.86,
      assetUri: '',
      color: '#2563EB',
      x: shapeMeta.x,
      y: shapeMeta.y,
      width: shapeMeta.width,
      height: shapeMeta.height,
      rotation: shapeMeta.rotation,
      scaleX: shapeMeta.scaleX,
      scaleY: shapeMeta.scaleY,
      blendMode: shapeMeta.blendMode
    };

    return [backgroundLayer, shapeLayer];
  }

  private static createImportedAssetLayers(asset: ImportedAsset): EditorLayer[] {
    const assetLayer = EditorSessionService.createAssetLayer(asset, 1);
    const adjustmentMeta = EditorSessionService.createLayerMeta('调整', 4);
    const textMeta = EditorSessionService.createLayerMeta('文字', 5);
    const adjustmentLayer: EditorLayer = {
      id: 'adjustment-1',
      name: '基础调色',
      type: '调整',
      visible: true,
      locked: false,
      opacity: 0.72,
      assetUri: '',
      color: '#10B981',
      x: adjustmentMeta.x,
      y: adjustmentMeta.y,
      width: adjustmentMeta.width,
      height: adjustmentMeta.height,
      rotation: adjustmentMeta.rotation,
      scaleX: adjustmentMeta.scaleX,
      scaleY: adjustmentMeta.scaleY,
      blendMode: adjustmentMeta.blendMode
    };

    const textLayer: EditorLayer = {
      id: 'text-1',
      name: '文字标记',
      type: '文字',
      visible: true,
      locked: false,
      opacity: 0.9,
      assetUri: '',
      color: '#F97316',
      x: textMeta.x,
      y: textMeta.y,
      width: textMeta.width,
      height: textMeta.height,
      rotation: textMeta.rotation,
      scaleX: textMeta.scaleX,
      scaleY: textMeta.scaleY,
      blendMode: textMeta.blendMode
    };

    return [assetLayer, adjustmentLayer, textLayer];
  }

  private static createAssetLayer(asset: ImportedAsset, index: number): EditorLayer {
    const assetMeta = EditorSessionService.createLayerMeta(asset.isRawCandidate ? 'RAW' : '图片', index);
    const layerName = asset.isRawCandidate ? `${asset.fileName} RAW 原片` : `${asset.fileName} 图片图层`;
    const layerType = asset.isRawCandidate ? 'RAW' : '图片';
    const layerColor = asset.isRawCandidate ? '#A7F3D0' : '#93C5FD';

    return {
      id: `asset-${Date.now()}-${index}`,
      name: layerName,
      type: layerType,
      visible: true,
      locked: false,
      opacity: 1,
      assetUri: asset.uri,
      color: layerColor,
      x: assetMeta.x,
      y: assetMeta.y,
      width: assetMeta.width,
      height: assetMeta.height,
      rotation: assetMeta.rotation,
      scaleX: assetMeta.scaleX,
      scaleY: assetMeta.scaleY,
      blendMode: assetMeta.blendMode
    };
  }

  private static createLayerMeta(layerType: string, index: number): LayerMeta {
    const bounds = EditorSessionService.createLayerBounds(layerType, index);
    return {
      x: bounds.x,
      y: bounds.y,
      width: bounds.width,
      height: bounds.height,
      rotation: DEFAULT_ROTATION,
      scaleX: DEFAULT_SCALE,
      scaleY: DEFAULT_SCALE,
      blendMode: DEFAULT_BLEND_MODE
    };
  }

  private static createLayerBounds(layerType: string, index: number): LayerBounds {
    if (layerType === '背景' || layerType === '图片' || layerType === 'RAW') {
      return {
        x: 0,
        y: 0,
        width: RENDER_CANVAS_WIDTH,
        height: RENDER_CANVAS_HEIGHT
      };
    }

    const inset = Math.min(64, index * 12);
    const width = Math.max(MIN_LAYER_SIZE, Math.max(100, RENDER_CANVAS_WIDTH - inset));
    const height = Math.max(40, Math.round(RENDER_CANVAS_HEIGHT - inset * 0.78));
    return {
      x: inset,
      y: Math.min(70, inset * 0.6),
      width,
      height
    };
  }

  private static getNextBlendMode(currentBlendMode: string): string {
    const index = BLEND_OPTIONS.findIndex((item: string) => item === currentBlendMode);
    const nextIndex = index >= 0 ? index + 1 : 0;
    return BLEND_OPTIONS[nextIndex % BLEND_OPTIONS.length];
  }

  private static copyViewport(viewport: CanvasViewport): CanvasViewport {
    const copied: CanvasViewport = {
      zoom: viewport.zoom,
      offsetX: viewport.offsetX,
      offsetY: viewport.offsetY,
      rotation: viewport.rotation
    };
    return copied;
  }

  private static copyLayer(layer: EditorLayer): EditorLayer {
    const copied: EditorLayer = {
      id: layer.id,
      name: layer.name,
      type: layer.type,
      visible: layer.visible,
      locked: layer.locked,
      opacity: layer.opacity,
      assetUri: layer.assetUri,
      color: layer.color,
      x: layer.x,
      y: layer.y,
      width: layer.width,
      height: layer.height,
      rotation: layer.rotation,
      scaleX: layer.scaleX,
      scaleY: layer.scaleY,
      blendMode: layer.blendMode
    };
    return copied;
  }

  private static copyDocument(document: EditorDocument): EditorDocument {
    const copied: EditorDocument = {
      projectId: document.projectId,
      projectName: document.projectName,
      documentVersion: document.documentVersion,
      width: document.width,
      height: document.height,
      colorProfile: document.colorProfile,
      hasImportedAsset: document.hasImportedAsset,
      importedAsset: document.importedAsset,
      layers: document.layers
    };
    return copied;
  }

  private static findLayerIndex(layers: EditorLayer[], layerId: string): number {
    return layers.findIndex((item: EditorLayer) => item.id === layerId);
  }

  private static updateLayers(session: EditorSession, layers: EditorLayer[]): EditorSession {
    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.layers = layers;
    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: session.selectedLayerId,
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: true
    };
  }

  private static changeLayer(
    layers: EditorLayer[],
    layerId: string,
    update: (layer: EditorLayer) => EditorLayer
  ): EditorLayer[] {
    const nextLayers = layers.slice();
    let index = 0;
    while (index < nextLayers.length) {
      if (nextLayers[index].id === layerId) {
        nextLayers[index] = update(nextLayers[index]);
        break;
      }
      index++;
    }
    return nextLayers;
  }
}
