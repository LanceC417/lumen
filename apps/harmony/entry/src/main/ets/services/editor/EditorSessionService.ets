import { ImportedAsset } from '../../models/ImportedAsset';
import {
  CanvasViewport, ColorGradingAdjustments, EditorDocument, EditorLayer, EditorSession, HslAdjustments, LayerAdjustments,
  RawDevelopmentLayerSource, RgbCurveAdjustments, ShapeLayerSource, TextLayerSource, ToneCurvePoint
} from '../../models/EditorSession';
import { AdjustmentPipelineService } from '../render/AdjustmentPipelineService';
import { LayerMaskDescriptor } from '../../models/LayerMaskContracts';
import { GeometryTransformParameters, LensProfileProvenance } from '../../models/GeometryContracts';
import { SelectionDescriptor } from '../../models/SelectionContracts';
import { LayerLutSettings } from '../../models/CubeLut';
import { LayerParameterSyncSelection } from '../../models/LayerParameterSyncContracts';
import { copyLayerMaskGradientEdit, LayerMaskGradientEdit } from '../../models/LayerMaskGradientEditMath';
import { copyDocumentColorPipeline } from '../../models/DocumentColorPipeline';
import { WorkflowEditableResultMetadata } from '../../models/WorkflowEditableResult';
import { canEditLayerRasterAsset, canReplaceLayerRasterAsset } from './EditorSessionAssetMath';
import { repairSinglePhotoCanvasPresentation, singlePhotoCanvasRepairLayerId } from './CanvasPresentationRepairMath';
import { copySelectionDescriptor } from './SelectionDescriptorCopyMath';
import { applyLayerRasterColorEvidence, LayerRasterColorEvidence } from '../../models/EditorLayerTypes';
import { isValidSelectionDescriptor } from './SelectionRasterMath';
import { CubeLutRepositoryService } from './CubeLutRepositoryService';
import {
  ADJUSTMENT_LAYER_TYPE, buildLayerHierarchy,
  findLayerSiblingSwap, GROUP_LAYER_TYPE,
  LayerTreeNode,
  wouldCreateLayerGroupCycle
} from './LayerStructureMath';
import {
  alignLayers, distributeLayers,
  LayerAlignment, LayerDistribution,
  LayerPositionUpdate,
  LayerSelectionMode,
  LayoutLayer,
  moveLayersWithSnap,
  normalizeLayerSelection,
  SnappedLayerMove,
  updateLayerSelectionIds
} from './LayerLayoutMath';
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
const RENDER_CANVAS_WIDTH = 900;
const RENDER_CANVAS_HEIGHT = 600;
const LEGACY_RENDER_CANVAS_WIDTH = 520;
const LEGACY_RENDER_CANVAS_HEIGHT = 360;
const PREVIOUS_RENDER_CANVAS_WIDTH = 640;
const PREVIOUS_RENDER_CANVAS_HEIGHT = 426;
const MIN_LAYER_SIZE = 56;
const DEFAULT_SCALE = 1;
const DEFAULT_ROTATION = 0;
const DEFAULT_BLEND_MODE = 'normal';
const BLEND_OPTIONS = [
  'normal', 'multiply', 'screen', 'overlay', 'soft-light', 'hard-light', 'color', 'luminosity'
];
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
export interface EditorLayerMoveResult {
  session: EditorSession;
  snappedX: boolean;
  snappedY: boolean;
}
export class EditorSessionService {
  static createBlankSession(width: number = 6000, height: number = 4000, colorProfile: string = 'sRGB'): EditorSession {
    if (!Number.isFinite(width) || !Number.isFinite(height) || Math.floor(width) !== width || Math.floor(height) !== height ||
      width < 64 || height < 64 || width > 30000 || height > 30000) {
      throw new Error('画布尺寸必须是 64 到 30000 之间的整数像素');
    }
    const document = EditorSessionService.createDocument(undefined, '未命名项目', width, height, colorProfile);
    return EditorSessionService.createSession(document);
  }
  static createSessionFromAsset(asset: ImportedAsset): EditorSession {
    const lastDot = asset.fileName.lastIndexOf('.');
    const projectName = asset.fileName === '' ? '导入项目' : (lastDot > 0 ? asset.fileName.substring(0, lastDot) : asset.fileName);
    const document = EditorSessionService.createDocument(asset, projectName);
    return EditorSessionService.createSession(document);
  }
  static appendAssetAsLayer(session: EditorSession, asset: ImportedAsset): EditorSession {
    if (session.document.colorPipeline?.version === 2 && session.document.colorPipeline.inputReference === 'SCENE_REFERRED') throw new Error('scene-referred 项目不能直接加入普通显示编码素材；请先转换为已验证的 scene-linear Rec.2020 图层');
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
      selectedLayerIds: [selectedLayerId],
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: true
    };
  } /**
   * 把已验证的工作流输出作为带稳定来源标识的图层加入项目。
   * 相同 jobId + artifactId 已存在时直接返回副本，调用方可安全重试。
   */
  static appendWorkflowOutputLayer(session: EditorSession, asset: ImportedAsset, jobId: string,
    artifactId: string, layerName: string, workflowResult?: WorkflowEditableResultMetadata,
    defaultVisible: boolean = true): EditorSession {
    const normalizedJobId = jobId.trim();
    const normalizedArtifactId = artifactId.trim();
    if (normalizedJobId === '' || normalizedArtifactId === '' || asset.uri.trim() === '') {
      throw new Error('工作流结果来源无效');
    }
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      if (layer.sourceWorkflowJobId === normalizedJobId && layer.sourceArtifactId === normalizedArtifactId) {
        return EditorSessionService.cloneSession(session);
      }
    }
    const next = EditorSessionService.appendAssetAsLayer(session, asset);
    const selectedIndex = EditorSessionService.findLayerIndex(next.document.layers, next.selectedLayerId);
    if (selectedIndex < 0) {
      throw new Error('工作流结果图层创建失败');
    }
    const resultLayer = next.document.layers[selectedIndex];
    resultLayer.sourceWorkflowJobId = normalizedJobId;
    resultLayer.sourceArtifactId = normalizedArtifactId;
    resultLayer.workflowResult = workflowResult === undefined
      ? undefined
      : EditorSessionService.copyWorkflowResult(workflowResult);
    resultLayer.visible = defaultVisible;
    resultLayer.locked = !defaultVisible;
    if (!defaultVisible) {
      resultLayer.type = '工作流诊断';
      // 诊断只作为隐藏的辅助产物挂接，不能抢走成片或用户当前多选的精调焦点。
      next.selectedLayerId = session.selectedLayerId;
      next.selectedLayerIds = session.selectedLayerIds.slice();
    }
    const normalizedName = layerName.trim();
    if (normalizedName !== '') {
      resultLayer.name = normalizedName;
    }
    return next;
  }
  /** 为旧版已挂接的同一输出补写来源标识，不改变像素或变换。 */
  static claimWorkflowOutputLayer(session: EditorSession, layerId: string, jobId: string,
    artifactId: string, workflowResult?: WorkflowEditableResultMetadata,
    defaultVisible: boolean = true, layerName?: string): EditorSession {
    const normalizedJobId = jobId.trim();
    const normalizedArtifactId = artifactId.trim();
    if (normalizedJobId === '' || normalizedArtifactId === '') {
      throw new Error('工作流结果来源无效');
    }
    let found = false;
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      if ((layer.sourceWorkflowJobId !== undefined && layer.sourceWorkflowJobId !== normalizedJobId) ||
        (layer.sourceArtifactId !== undefined && layer.sourceArtifactId !== normalizedArtifactId)) {
        throw new Error('图层已关联其他工作流结果');
      }
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.sourceWorkflowJobId = normalizedJobId;
      nextLayer.sourceArtifactId = normalizedArtifactId;
      nextLayer.workflowResult = workflowResult === undefined
        ? nextLayer.workflowResult
        : EditorSessionService.copyWorkflowResult(workflowResult);
      if (layerName !== undefined && layerName.trim() !== '') {
        nextLayer.name = layerName.trim();
      }
      nextLayer.visible = defaultVisible;
      nextLayer.locked = !defaultVisible;
      if (!defaultVisible) {
        nextLayer.type = '工作流诊断';
      }
      found = true;
      return nextLayer;
    });
    if (!found) {
      throw new Error('待登记的工作流结果图层不存在');
    }
    return EditorSessionService.updateLayers(session, nextLayers);
  }
  static upsertRawDevelopmentLayer(session: EditorSession, source: RawDevelopmentLayerSource): EditorSession {
    if (source.rawSourceUri.trim() === '' || source.asset.uri.trim() === '' || source.asset.isRawCandidate) {
      throw new Error('RAW 显影图层参数无效');
    }
    if (session.document.colorPipeline?.version === 2 && session.document.colorPipeline.inputReference === 'SCENE_REFERRED' && !(source.workingPrecision === 'RGBA_F16' && source.workingPrimaries === 'REC2020_D65' && source.workingTransfer === 'SCENE_LINEAR' && source.workingProfileVerified === true)) throw new Error('scene-referred 项目只能加入已验证的 scene-linear Rec.2020 RAW 显影图层');
    const nextLayers: EditorLayer[] = [];
    let targetId = '';
    let replaced = false;
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const existing = session.document.layers[index];
      const nextLayer = EditorSessionService.copyLayer(existing);
      if (!replaced && existing.rawSourceUri === source.rawSourceUri) {
        nextLayer.assetUri = source.asset.uri;
        nextLayer.displayAssetUri = source.asset.displayUri;
        const rawSourceFileName = EditorSessionService.resolveRawSourceFileName(source, existing.rawSourceFileName);
        nextLayer.name = `${rawSourceFileName} RAW 显影`;
        nextLayer.type = 'RAW 显影';
        nextLayer.rawSourceUri = source.rawSourceUri;
        nextLayer.rawSourceFileName = rawSourceFileName;
        EditorSessionService.applyRawRecipe(nextLayer, source);
        targetId = nextLayer.id;
        replaced = true;
      }
      nextLayers.push(nextLayer);
    }
    if (!replaced) {
      const developedLayer = EditorSessionService.createAssetLayer(source.asset, nextLayers.length + 1);
      const rawSourceFileName = EditorSessionService.resolveRawSourceFileName(source);
      developedLayer.name = `${rawSourceFileName} RAW 显影`;
      developedLayer.type = 'RAW 显影';
      developedLayer.rawSourceUri = source.rawSourceUri;
      developedLayer.rawSourceFileName = rawSourceFileName;
      EditorSessionService.applyRawRecipe(developedLayer, source);
      nextLayers.push(developedLayer);
      targetId = developedLayer.id;
    }

    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.layers = nextLayers;
    if (nextDocument.width <= 0) {
      if (source.asset.pixelWidth === undefined || source.asset.pixelWidth <= 0) {
        throw new Error('RAW 显影结果缺少有效宽度，不能创建零尺寸项目');
      }
      nextDocument.width = source.asset.pixelWidth;
    }
    if (nextDocument.height <= 0) {
      if (source.asset.pixelHeight === undefined || source.asset.pixelHeight <= 0) {
        throw new Error('RAW 显影结果缺少有效高度，不能创建零尺寸项目');
      }
      nextDocument.height = source.asset.pixelHeight;
    }
    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: targetId,
      selectedLayerIds: [targetId],
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: true
    };
  }

  // 新建透明像素图层。assetUri 指向实际透明 PNG，确保保存、恢复和导出共享同一像素资产。
  static addBlankLayer(session: EditorSession, assetUri: string): EditorSession { if (session.document.colorPipeline?.version === 2 && session.document.colorPipeline.inputReference === 'SCENE_REFERRED') throw new Error('scene-referred 项目不能直接加入未验证的栅格图层');
    const nextLayers = session.document.layers.slice();
    const blankLayer = EditorSessionService.createBlankLayer(nextLayers.length + 1, assetUri);
    nextLayers.push(blankLayer);

    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.layers = nextLayers;
    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: blankLayer.id,
      selectedLayerIds: [blankLayer.id],
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: true
    };
  }

  // 文字和形状的 assetUri 必须来自真实栅格化结果；这里不接受无像素资产的“标签图层”。
  static addTextLayer(session: EditorSession, source: TextLayerSource): EditorSession {
    EditorSessionService.assertTextLayerSource(source);
    const nextLayers = session.document.layers.slice();
    const textLayer = EditorSessionService.createTextLayer(nextLayers.length + 1, source);
    nextLayers.push(textLayer);
    return EditorSessionService.selectAddedLayer(session, nextLayers, textLayer.id);
  }

  static addShapeLayer(session: EditorSession, source: ShapeLayerSource): EditorSession {
    EditorSessionService.assertShapeLayerSource(source);
    const nextLayers = session.document.layers.slice();
    const shapeLayer = EditorSessionService.createShapeLayer(nextLayers.length + 1, source);
    nextLayers.push(shapeLayer);
    return EditorSessionService.selectAddedLayer(session, nextLayers, shapeLayer.id);
  }

  /**
   * 新建真实图层组节点。组自身不持有像素，导出器会把子树先合成到隔离缓冲区，
   * 再统一应用组的显隐、不透明度、混合模式和蒙版。
   */
  static addLayerGroup(session: EditorSession, name: string = '图层组', parentGroupId?: string): EditorSession {
    const normalizedParentId = EditorSessionService.normalizeParentGroupId(session, parentGroupId);
    const nextLayers = session.document.layers.slice();
    const group = EditorSessionService.createGroupLayer(
      nextLayers.length + 1,
      EditorSessionService.normalizeLayerName(name, '图层组'),
      normalizedParentId
    );
    nextLayers.push(group);
    return EditorSessionService.selectAddedLayer(session, nextLayers, group.id);
  }

  /**
   * 调整图层不创建预烘焙图像；它只保存参数，并在合成时作用于同组中它下方的已合成结果。
   */
  static addAdjustmentLayer(
    session: EditorSession,
    adjustments?: LayerAdjustments,
    name: string = '调整图层',
    parentGroupId?: string
  ): EditorSession {
    const normalizedParentId = EditorSessionService.normalizeParentGroupId(session, parentGroupId);
    const nextLayers = session.document.layers.slice();
    const adjustmentLayer = EditorSessionService.createAdjustmentLayer(
      nextLayers.length + 1,
      EditorSessionService.normalizeLayerName(name, '调整图层'),
      adjustments,
      normalizedParentId
    );
    nextLayers.push(adjustmentLayer);
    return EditorSessionService.selectAddedLayer(session, nextLayers, adjustmentLayer.id);
  }

  /** 设置图层父组；传 undefined 会把图层移回根层。 */
  static setLayerParentGroup(session: EditorSession, layerId: string, parentGroupId?: string): EditorSession {
    const sourceIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (sourceIndex < 0 || session.document.layers[sourceIndex].locked) {
      return session;
    }
    const normalizedParentId = parentGroupId === undefined || parentGroupId.trim() === ''
      ? undefined
      : EditorSessionService.normalizeParentGroupId(session, parentGroupId);
    const source = session.document.layers[sourceIndex];
    if (source.parentGroupId === normalizedParentId) {
      return session;
    }
    if (normalizedParentId !== undefined &&
      wouldCreateLayerGroupCycle(session.document.layers, layerId, normalizedParentId)) {
      throw new Error('不能把图层组移入自己或其子组');
    }
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.parentGroupId = normalizedParentId;
      return nextLayer;
    });
    const hierarchy = buildLayerHierarchy(nextLayers);
    if (!hierarchy.valid) {
      throw new Error(`图层分组失败：${hierarchy.errorMessage}`);
    }
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static removeLayerFromGroup(session: EditorSession, layerId: string): EditorSession {
    return EditorSessionService.setLayerParentGroup(session, layerId, undefined);
  }

  static toggleLayerGroupCollapsed(session: EditorSession, layerId: string): EditorSession {
    const sourceIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (sourceIndex < 0 || session.document.layers[sourceIndex].type !== GROUP_LAYER_TYPE) {
      return session;
    }
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.groupCollapsed = layer.groupCollapsed !== true;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  // 更新时替换为一个全新的 PNG 引用，不覆盖旧文件。复制图层若仍引用旧 PNG，不会被连带修改。
  static updateTextLayer(session: EditorSession, layerId: string, source: TextLayerSource): EditorSession {
    EditorSessionService.assertTextLayerSource(source);
    const sourceIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (sourceIndex < 0 || session.document.layers[sourceIndex].locked ||
      session.document.layers[sourceIndex].type !== '文字') {
      return session;
    }
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      EditorSessionService.applyTextLayerSource(nextLayer, source);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static updateShapeLayer(session: EditorSession, layerId: string, source: ShapeLayerSource): EditorSession {
    EditorSessionService.assertShapeLayerSource(source);
    const sourceIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (sourceIndex < 0 || session.document.layers[sourceIndex].locked ||
      session.document.layers[sourceIndex].type !== '形状') {
      return session;
    }
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      EditorSessionService.applyShapeLayerSource(nextLayer, source);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  // 图层复制允许共享不可变像素资产；调用方只有在引用数归零后才能回收文件。
  static getAssetReferenceCount(session: EditorSession, assetUri: string): number {
    if (assetUri === '') {
      return 0;
    }
    let count = session.document.importedAsset.uri === assetUri ? 1 : 0;
    for (let index = 0; index < session.document.layers.length; index += 1) {
      if (session.document.layers[index].assetUri === assetUri) {
        count += 1;
      }
    }
    return count;
  }

  /** 把像素编辑结果挂回原图层：只替换像素引用与色彩证据，其余配方由 copyLayer 保留。 */
  static replaceLayerRasterAsset(session: EditorSession, layerId: string, assetUri: string,
    evidence?: LayerRasterColorEvidence): EditorSession {
    const sourceIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (sourceIndex < 0) {
      return session;
    }
    const sourceLayer = session.document.layers[sourceIndex];
    if (!canReplaceLayerRasterAsset(sourceLayer.type, sourceLayer.locked, sourceLayer.assetUri, assetUri)) {
      return session;
    }
    const normalizedAssetUri = assetUri.trim();
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.assetUri = normalizedAssetUri;
      nextLayer.displayAssetUri = undefined;
      applyLayerRasterColorEvidence(nextLayer, evidence);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  /**
   * 绑定一个派生显示资源，不改写原片引用，也不把后台预览生成记录为用户编辑历史。
   */
  static setLayerDisplayAssetUri(session: EditorSession, layerId: string, displayAssetUri?: string): EditorSession {
    const normalized = displayAssetUri === undefined ? '' : displayAssetUri.trim();
    let found = false;
    let sourceAssetUri = '';
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      found = true;
      sourceAssetUri = layer.assetUri;
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.displayAssetUri = normalized === '' ? undefined : normalized;
      return nextLayer;
    });
    if (!found) {
      throw new Error('找不到要更新显示预览的图层');
    }
    const next = EditorSessionService.updateLayers(session, nextLayers);
    if (next.document.importedAsset.uri === sourceAssetUri) {
      next.document.importedAsset = EditorSessionService.copyImportedAsset(next.document.importedAsset);
      next.document.importedAsset.displayUri = normalized === '' ? undefined : normalized;
    }
    next.dirty = session.dirty;
    return next;
  }

  /**
   * 活动选区随项目文档和历史快照保存。这里仅替换描述，不提前烘焙像素；栅格蒙版由
   * SelectionRasterizerService 按需派生，因此修改羽化或组合操作不会损伤原图。
   */
  static setSelection(session: EditorSession, descriptor: SelectionDescriptor): EditorSession {
    if (!isValidSelectionDescriptor(descriptor)) {
      throw new Error('活动选区描述无效，未写入项目');
    }
    const layerIndex = EditorSessionService.findLayerIndex(session.document.layers, descriptor.targetLayerId);
    if (layerIndex < 0) {
      throw new Error('活动选区引用的目标图层不存在');
    }
    const layer = session.document.layers[layerIndex];
    if (!canEditLayerRasterAsset(layer.type, layer.locked, layer.assetUri)) {
      throw new Error('活动选区只能绑定到未锁定的本地像素图层');
    }
    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.selection = copySelectionDescriptor(descriptor);
    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: session.selectedLayerId,
      selectedLayerIds: EditorSessionService.copySelectedLayerIds(session),
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: true
    };
  }

  static getSelection(session: EditorSession): SelectionDescriptor | undefined {
    return session.document.selection === undefined
      ? undefined
      : copySelectionDescriptor(session.document.selection);
  }

  static clearSelection(session: EditorSession): EditorSession {
    if (session.document.selection === undefined) {
      return session;
    }
    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.selection = undefined;
    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: session.selectedLayerId,
      selectedLayerIds: EditorSessionService.copySelectedLayerIds(session),
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: true
    };
  }

  static getMaskReferenceCount(session: EditorSession, maskUri: string): number {
    if (maskUri.trim() === '') {
      return 0;
    }
    let count = 0;
    for (let index = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      if (layer.maskUri === maskUri) {
        count += 1;
      }
      if (layer.maskGradientEdit?.baseMaskUri === maskUri) count += 1;
    }
    return count;
  }

  /**
   * 挂接已经由 RasterMaskService 实际写入并验证的不可变 PNG。
   * 图层复制可以共享同一 maskUri；后续笔刷编辑应生成新 URI 再调用本方法替换引用。
   */
  static attachLayerMask(
    session: EditorSession,
    layerId: string,
    descriptor: LayerMaskDescriptor,
    gradientEdit?: LayerMaskGradientEdit
  ): EditorSession {
    EditorSessionService.assertMaskDescriptor(descriptor);
    const copiedGradientEdit = copyLayerMaskGradientEdit(gradientEdit);
    let changed = false;
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      if (layer.locked) {
        return layer;
      }
      changed = true;
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.maskUri = descriptor.maskUri;
      nextLayer.maskEnabled = true;
      nextLayer.maskInverted = false;
      nextLayer.maskDensity = layer.maskDensity === undefined
        ? 1 : Math.max(0, Math.min(1, layer.maskDensity));
      nextLayer.maskWidth = descriptor.width;
      nextLayer.maskHeight = descriptor.height;
      nextLayer.maskKind = descriptor.kind;
      nextLayer.maskGradientEdit = copiedGradientEdit;
      return nextLayer;
    });
    return changed ? EditorSessionService.updateLayers(session, nextLayers) : session;
  }

  static removeLayerMask(session: EditorSession, layerId: string): EditorSession {
    let changed = false;
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      if (layer.locked || layer.maskUri === undefined || layer.maskUri.trim() === '') {
        return layer;
      }
      changed = true;
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.maskUri = undefined;
      nextLayer.maskEnabled = undefined;
      nextLayer.maskInverted = undefined;
      nextLayer.maskDensity = undefined;
      nextLayer.maskWidth = undefined;
      nextLayer.maskHeight = undefined;
      nextLayer.maskKind = undefined;
      nextLayer.maskGradientEdit = undefined;
      return nextLayer;
    });
    return changed ? EditorSessionService.updateLayers(session, nextLayers) : session;
  }

  static setLayerMaskEnabled(session: EditorSession, layerId: string, enabled: boolean): EditorSession {
    let changed = false;
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      if (layer.locked || layer.maskUri === undefined || layer.maskUri.trim() === '' ||
        layer.maskEnabled === enabled) {
        return layer;
      }
      changed = true;
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.maskEnabled = enabled;
      return nextLayer;
    });
    return changed ? EditorSessionService.updateLayers(session, nextLayers) : session;
  }

  static toggleLayerMaskEnabled(session: EditorSession, layerId: string): EditorSession {
    const layerIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (layerIndex < 0) {
      return session;
    }
    const layer = session.document.layers[layerIndex];
    if (layer.maskUri === undefined || layer.maskUri.trim() === '') {
      return session;
    }
    // 兼容只保存过 URI 的早期开发快照：缺少 enabled 时按已启用处理。
    return EditorSessionService.setLayerMaskEnabled(session, layerId, layer.maskEnabled === false);
  }

  static setLayerMaskInverted(session: EditorSession, layerId: string, inverted: boolean): EditorSession {
    let changed = false;
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      if (layer.locked || layer.maskUri === undefined || layer.maskUri.trim() === '' ||
        layer.maskInverted === inverted) {
        return layer;
      }
      changed = true;
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.maskInverted = inverted;
      return nextLayer;
    });
    return changed ? EditorSessionService.updateLayers(session, nextLayers) : session;
  }

  static toggleLayerMaskInverted(session: EditorSession, layerId: string): EditorSession {
    const layerIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (layerIndex < 0) {
      return session;
    }
    const layer = session.document.layers[layerIndex];
    if (layer.maskUri === undefined || layer.maskUri.trim() === '') {
      return session;
    }
    return EditorSessionService.setLayerMaskInverted(session, layerId, layer.maskInverted !== true);
  }

  static setLayerMaskDensity(session: EditorSession, layerId: string, density: number): EditorSession {
    if (!Number.isFinite(density)) {
      return session;
    }
    const normalized = Math.max(0, Math.min(1, density));
    let changed = false;
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      if (layer.locked || layer.maskUri === undefined || layer.maskUri.trim() === '' ||
        Math.abs((layer.maskDensity === undefined ? 1 : layer.maskDensity) - normalized) < 0.0001) {
        return layer;
      }
      changed = true;
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.maskDensity = normalized;
      return nextLayer;
    });
    return changed ? EditorSessionService.updateLayers(session, nextLayers) : session;
  }

  static updateViewport(session: EditorSession, viewport: CanvasViewport): EditorSession {
    return {
      // 视口是纯查看状态。双指缩放每秒会产生几十次更新，复制完整图层树既没有
      // 数据安全收益，也会迫使 ArkUI 重新协调所有 Image 节点并触发白帧。
      document: session.document,
      viewport: EditorSessionService.copyViewport(viewport),
      selectedLayerId: session.selectedLayerId,
      selectedLayerIds: EditorSessionService.copySelectedLayerIds(session),
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      // 缩放和平移属于查看状态，不应把文档标记为未保存。
      dirty: session.dirty
    };
  }

  static updateTool(session: EditorSession, activeTool: string): EditorSession {
    return {
      document: EditorSessionService.copyDocument(session.document),
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: session.selectedLayerId,
      selectedLayerIds: EditorSessionService.copySelectedLayerIds(session),
      activeTool,
      activePanel: session.activePanel,
      dirty: session.dirty
    };
  }

  static updateSelectedLayer(session: EditorSession, layerId: string): EditorSession {
    return {
      document: EditorSessionService.copyDocument(session.document),
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: layerId,
      selectedLayerIds: layerId === '' ? [] : [layerId],
      activeTool: session.activeTool,
      // 选择对象不应暗中切换检查器页签；页签只由用户明确操作改变。
      activePanel: session.activePanel,
      dirty: session.dirty
    };
  }

  static getSelectedLayerIds(session: EditorSession): string[] {
    return EditorSessionService.copySelectedLayerIds(session);
  }

  static updateLayerSelection(
    session: EditorSession,
    layerId: string,
    mode: LayerSelectionMode = 'replace',
    orderedLayerIds?: string[]
  ): EditorSession {
    const allLayerIds = session.document.layers.map((layer: EditorLayer): string => layer.id);
    const order = orderedLayerIds === undefined ? allLayerIds : orderedLayerIds.filter((id: string): boolean =>
      allLayerIds.indexOf(id) >= 0
    );
    const selectedLayerIds = updateLayerSelectionIds(
      session.selectedLayerIds,
      session.selectedLayerId,
      layerId,
      mode,
      order
    );
    let primaryId = layerId;
    if (selectedLayerIds.indexOf(primaryId) < 0) {
      primaryId = selectedLayerIds.length === 0 ? '' : selectedLayerIds[selectedLayerIds.length - 1];
    }
    return {
      document: EditorSessionService.copyDocument(session.document),
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: primaryId,
      selectedLayerIds,
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: session.dirty
    };
  }

  static alignSelectedLayers(session: EditorSession, alignment: LayerAlignment): EditorSession {
    const updates = alignLayers(
      EditorSessionService.toLayoutLayers(session.document.layers),
      EditorSessionService.copySelectedLayerIds(session),
      alignment
    );
    return EditorSessionService.applyPositionUpdates(session, updates);
  }

  static distributeSelectedLayers(session: EditorSession, direction: LayerDistribution): EditorSession {
    const updates = distributeLayers(
      EditorSessionService.toLayoutLayers(session.document.layers),
      EditorSessionService.copySelectedLayerIds(session),
      direction
    );
    return EditorSessionService.applyPositionUpdates(session, updates);
  }

  static moveSelectedLayersWithSnap(session: EditorSession, deltaX: number, deltaY: number,
    threshold: number = 6): EditorLayerMoveResult {
    const move: SnappedLayerMove = moveLayersWithSnap(
      EditorSessionService.toLayoutLayers(session.document.layers),
      EditorSessionService.copySelectedLayerIds(session),
      deltaX,
      deltaY,
      RENDER_CANVAS_WIDTH,
      RENDER_CANVAS_HEIGHT,
      threshold
    );
    return {
      session: EditorSessionService.applyPositionUpdates(session, move.updates),
      snappedX: move.snappedX,
      snappedY: move.snappedY
    };
  }

  static updateActivePanel(session: EditorSession, activePanel: string): EditorSession {
    return {
      document: EditorSessionService.copyDocument(session.document),
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: session.selectedLayerId,
      selectedLayerIds: EditorSessionService.copySelectedLayerIds(session),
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
        nextLayer.opacity = Math.max(0, Math.min(1, layer.opacity + delta));
        return nextLayer;
      }
    );

    if (!changed) {
      return session;
    }

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  // 检查器滑杆需要按绝对值写入透明度，避免连续拖动时累计误差。
  static setLayerOpacity(session: EditorSession, layerId: string, opacity: number): EditorSession {
    const nextOpacity = Math.max(0, Math.min(1, opacity));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.opacity = nextOpacity;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static moveLayerUp(session: EditorSession, layerId: string): EditorSession {
    const swap = findLayerSiblingSwap(session.document.layers, layerId, 'up');
    // 画布按数组顺序绘制，索引越大越靠上；分组后只和同一父组的兄弟交换。
    if (swap.sourceIndex < 0 || swap.targetIndex < 0) {
      return session;
    }

    const nextLayers = session.document.layers.slice();
    const upperLayer = nextLayers[swap.targetIndex];
    nextLayers[swap.targetIndex] = nextLayers[swap.sourceIndex];
    nextLayers[swap.sourceIndex] = upperLayer;

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static moveLayerDown(session: EditorSession, layerId: string): EditorSession {
    const swap = findLayerSiblingSwap(session.document.layers, layerId, 'down');
    if (swap.sourceIndex < 0 || swap.targetIndex < 0) {
      return session;
    }

    const nextLayers = session.document.layers.slice();
    const lowerLayer = nextLayers[swap.targetIndex];
    nextLayers[swap.targetIndex] = nextLayers[swap.sourceIndex];
    nextLayers[swap.sourceIndex] = lowerLayer;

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

  static setLayerClipToBelow(session: EditorSession, layerId: string, enabled: boolean): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      if (layer.locked || layer.type === GROUP_LAYER_TYPE || layer.type === ADJUSTMENT_LAYER_TYPE ||
        layer.type === '背景') {
        return layer;
      }
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.clipToBelow = enabled;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static renameLayer(session: EditorSession, layerId: string, nextName: string): EditorSession {
    const trimmedName = nextName.trim();
    if (trimmedName.length === 0) {
      return session;
    }

    const nextLayers = EditorSessionService.changeLayer(
      session.document.layers,
      layerId,
      (layer: EditorLayer) => {
        const nextLayer = EditorSessionService.copyLayer(layer);
        nextLayer.name = trimmedName;
        return nextLayer;
      }
    );

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static duplicateLayer(session: EditorSession, layerId: string): EditorSession {
    const sourceIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (sourceIndex < 0) {
      return session;
    }

    const sourceLayer = session.document.layers[sourceIndex];
    if (sourceLayer.type === GROUP_LAYER_TYPE) {
      const hierarchy = buildLayerHierarchy(session.document.layers);
      const sourceNode = hierarchy.nodesById.get(layerId);
      if (!hierarchy.valid || sourceNode === undefined) {
        throw new Error(`无法复制图层组：${hierarchy.errorMessage}`);
      }
      const subtreeIndexes: number[] = [];
      EditorSessionService.appendTreeNodeIndexes(sourceNode, subtreeIndexes);
      subtreeIndexes.sort((left: number, right: number): number => left - right);
      const copiedIds = new Map<string, string>();
      const stamp = Date.now();
      for (let index = 0; index < subtreeIndexes.length; index += 1) {
        const original = session.document.layers[subtreeIndexes[index]];
        copiedIds.set(original.id, `copy-${stamp}-${index}-${original.id}`);
      }
      const copiedLayers: EditorLayer[] = [];
      for (let index = 0; index < subtreeIndexes.length; index += 1) {
        const original = session.document.layers[subtreeIndexes[index]];
        const copied = EditorSessionService.copyLayer(original);
        copied.id = copiedIds.get(original.id) as string;
        copied.name = original.id === sourceLayer.id ? `${original.name}（副本）` : original.name;
        if (original.parentGroupId !== undefined && copiedIds.has(original.parentGroupId)) {
          copied.parentGroupId = copiedIds.get(original.parentGroupId);
        }
        if (copied.type !== GROUP_LAYER_TYPE && copied.type !== ADJUSTMENT_LAYER_TYPE) {
          copied.x = original.x + 12;
          copied.y = original.y + 12;
        }
        copiedLayers.push(copied);
      }
      const nextLayers = session.document.layers.concat(copiedLayers);
      return EditorSessionService.selectAddedLayer(
        session,
        nextLayers,
        copiedIds.get(sourceLayer.id) as string
      );
    }

    const duplicatedLayer = EditorSessionService.copyLayer(sourceLayer);
    duplicatedLayer.id = `copy-${Date.now()}-${sourceLayer.id}`;
    duplicatedLayer.name = `${sourceLayer.name}（副本）`;
    duplicatedLayer.x = sourceLayer.x + 12;
    duplicatedLayer.y = sourceLayer.y + 12;

    const nextLayers = session.document.layers.slice();
    nextLayers.splice(sourceIndex + 1, 0, duplicatedLayer);
    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.layers = nextLayers;

    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: duplicatedLayer.id,
      selectedLayerIds: [duplicatedLayer.id],
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: true
    };
  }

  static deleteLayer(session: EditorSession, layerId: string): EditorSession {
    const sourceIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (sourceIndex < 0) {
      return session;
    }

    const sourceLayer = session.document.layers[sourceIndex];
    if (sourceLayer.locked) {
      return session;
    }

    if (session.document.layers.length <= 1) {
      return session;
    }

    const removedIds = new Set<string>();
    removedIds.add(layerId);
    if (sourceLayer.type === GROUP_LAYER_TYPE) {
      const hierarchy = buildLayerHierarchy(session.document.layers);
      const sourceNode = hierarchy.nodesById.get(layerId);
      if (!hierarchy.valid || sourceNode === undefined) {
        throw new Error(`无法删除图层组：${hierarchy.errorMessage}`);
      }
      const subtreeIndexes: number[] = [];
      EditorSessionService.appendTreeNodeIndexes(sourceNode, subtreeIndexes);
      for (let index = 0; index < subtreeIndexes.length; index += 1) {
        const descendant = session.document.layers[subtreeIndexes[index]];
        if (descendant.locked) {
          return session;
        }
        removedIds.add(descendant.id);
      }
    }
    if (removedIds.size >= session.document.layers.length) {
      return session;
    }

    const nextLayers = session.document.layers.filter((layer: EditorLayer): boolean => !removedIds.has(layer.id));
    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.layers = nextLayers;
    // 活动选区绑定图层像素坐标。删除目标图层（含删除图层组子树）时必须同时清除，
    // 否则项目序列化后会留下无法恢复的悬空引用。
    if (nextDocument.selection !== undefined && removedIds.has(nextDocument.selection.targetLayerId)) {
      nextDocument.selection = undefined;
    }

    let nextSelectedLayerId = session.selectedLayerId;
    if (removedIds.has(nextSelectedLayerId)) {
      if (nextLayers.length > 0) {
        const fallbackIndex = Math.min(sourceIndex, nextLayers.length - 1);
        nextSelectedLayerId = nextLayers[fallbackIndex].id;
      } else {
        nextSelectedLayerId = '';
      }
    }

    const nextSession: EditorSession = {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: nextSelectedLayerId,
      selectedLayerIds: EditorSessionService.copySelectedLayerIds(session)
        .filter((id: string): boolean => !removedIds.has(id))
        .concat(EditorSessionService.copySelectedLayerIds(session).some((id: string): boolean => !removedIds.has(id)) ||
          nextSelectedLayerId === '' ? [] : [nextSelectedLayerId])
        .filter((id: string, index: number, ids: string[]): boolean => ids.indexOf(id) === index),
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: true
    };

    if (nextSelectedLayerId === '') {
      nextSession.selectedLayerId = nextDocument.layers.length > 0 ? nextDocument.layers[0].id : '';
      return nextSession;
    }

    return nextSession;
  }

  static moveLayerOffset(session: EditorSession, layerId: string, deltaX: number, deltaY: number): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.x = layer.x + deltaX;
      nextLayer.y = layer.y + deltaY;
      return nextLayer;
    });

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerPosition(session: EditorSession, layerId: string, x: number, y: number): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.x = Math.round(Math.max(-900, Math.min(900, x)));
      nextLayer.y = Math.round(Math.max(-600, Math.min(600, y)));
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static scaleLayer(session: EditorSession, layerId: string, deltaScale: number): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.scaleX = Math.max(0.2, Math.min(3, layer.scaleX + deltaScale));
      nextLayer.scaleY = Math.max(0.2, Math.min(3, layer.scaleY + deltaScale));
      return nextLayer;
    });

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerScale(session: EditorSession, layerId: string, scale: number): EditorSession {
    const boundedScale = Math.max(0.2, Math.min(3, scale));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.scaleX = boundedScale;
      nextLayer.scaleY = boundedScale;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static rotateLayer(session: EditorSession, layerId: string, deltaRotation: number): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.rotation = (layer.rotation + deltaRotation + 360) % 360;
      return nextLayer;
    });

    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerRotation(session: EditorSession, layerId: string, rotation: number): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.rotation = Math.max(-180, Math.min(180, rotation));
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerBrightness(session: EditorSession, layerId: string, brightness: number): EditorSession {
    const nextValue = Math.max(-100, Math.min(100, brightness));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.brightness = nextValue;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerExposure(session: EditorSession, layerId: string, exposure: number): EditorSession {
    const nextValue = Math.max(-5, Math.min(5, exposure));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      const adjustments = AdjustmentPipelineService.fromLayer(nextLayer);
      adjustments.exposure = nextValue;
      EditorSessionService.applyLayerAdjustments(nextLayer, adjustments);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerTemperature(session: EditorSession, layerId: string, temperature: number): EditorSession {
    const nextValue = Math.max(-100, Math.min(100, temperature));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      const adjustments = AdjustmentPipelineService.fromLayer(nextLayer);
      adjustments.temperature = nextValue;
      EditorSessionService.applyLayerAdjustments(nextLayer, adjustments);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerTint(session: EditorSession, layerId: string, tint: number): EditorSession {
    const nextValue = Math.max(-100, Math.min(100, tint));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      const adjustments = AdjustmentPipelineService.fromLayer(nextLayer);
      adjustments.tint = nextValue;
      EditorSessionService.applyLayerAdjustments(nextLayer, adjustments);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerContrast(session: EditorSession, layerId: string, contrast: number): EditorSession {
    const nextValue = Math.max(-100, Math.min(100, contrast));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      const adjustments = AdjustmentPipelineService.fromLayer(nextLayer);
      adjustments.contrast = nextValue;
      EditorSessionService.applyLayerAdjustments(nextLayer, adjustments);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerSaturation(session: EditorSession, layerId: string, saturation: number): EditorSession {
    const nextValue = Math.max(-100, Math.min(100, saturation));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      const adjustments = AdjustmentPipelineService.fromLayer(nextLayer);
      adjustments.saturation = nextValue;
      EditorSessionService.applyLayerAdjustments(nextLayer, adjustments);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static getLayerAdjustments(session: EditorSession, layerId: string): LayerAdjustments {
    const sourceIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (sourceIndex < 0) {
      return AdjustmentPipelineService.defaultAdjustments();
    }
    return AdjustmentPipelineService.fromLayer(session.document.layers[sourceIndex]);
  }

  // 写入一份完整配方，所有范围由统一渲染管线钳制。调用方无需直接修改原始图层对象。
  static setLayerAdjustments(
    session: EditorSession,
    layerId: string,
    adjustments: LayerAdjustments
  ): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      EditorSessionService.applyLayerAdjustments(nextLayer, adjustments);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  /** 绑定或移除不可变 LUT 文档引用；不会改写图层的 assetUri。 */
  static setLayerLut(
    session: EditorSession,
    layerId: string,
    settings?: LayerLutSettings
  ): EditorSession {
    if (settings !== undefined && !CubeLutRepositoryService.isValidLayerSettings(settings)) {
      throw new Error('图层 LUT 参数无效');
    }
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      if (layer.locked) {
        return layer;
      }
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.lut = settings === undefined
        ? undefined
        : CubeLutRepositoryService.copyLayerSettings(settings);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  /** 只更新强度；0 保留 LUT 引用以便无损恢复，但渲染严格旁路。 */
  static setLayerLutStrength(session: EditorSession, layerId: string, strength: number): EditorSession {
    if (!Number.isFinite(strength)) {
      throw new Error('LUT 强度必须是有限数值');
    }
    const layerIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (layerIndex < 0 || session.document.layers[layerIndex].lut === undefined) {
      return session;
    }
    const settings = CubeLutRepositoryService.copyLayerSettings(
      session.document.layers[layerIndex].lut as LayerLutSettings
    );
    settings.strength = Math.max(0, Math.min(1, strength));
    return EditorSessionService.setLayerLut(session, layerId, settings);
  }

  static setLayerHighlights(session: EditorSession, layerId: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.highlights = value;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerShadows(session: EditorSession, layerId: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.shadows = value;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerWhites(session: EditorSession, layerId: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.whites = value;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerBlacks(session: EditorSession, layerId: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.blacks = value;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerVibrance(session: EditorSession, layerId: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.vibrance = value;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerTexture(session: EditorSession, layerId: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.texture = value;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerClarity(session: EditorSession, layerId: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.clarity = value;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerDehaze(session: EditorSession, layerId: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.dehaze = value;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerSharpening(session: EditorSession, layerId: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.sharpening = value;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerNoiseReduction(session: EditorSession, layerId: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.noiseReduction = value;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerVignette(session: EditorSession, layerId: string, value: number): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.vignette = value;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerToneCurve(session: EditorSession, layerId: string, points: ToneCurvePoint[]): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.toneCurve = points;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerRgbCurves(session: EditorSession, layerId: string,
    curves: RgbCurveAdjustments): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.rgbCurves = curves;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerColorGrading(session: EditorSession, layerId: string,
    colorGrading: ColorGradingAdjustments): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.colorGrading = colorGrading;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerHsl(session: EditorSession, layerId: string, hsl: HslAdjustments): EditorSession {
    const adjustments = EditorSessionService.getLayerAdjustments(session, layerId);
    adjustments.hsl = hsl;
    return EditorSessionService.setLayerAdjustments(session, layerId, adjustments);
  }

  static setLayerGlow(session: EditorSession, layerId: string, glow: number): EditorSession {
    const nextValue = Math.max(0, Math.min(100, glow));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.glow = nextValue;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerHighlightBloom(session: EditorSession, layerId: string, strength: number): EditorSession {
    const nextValue = Math.max(0, Math.min(100, strength));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.highlightBloom = nextValue;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerGradientSmoothing(session: EditorSession, layerId: string, strength: number): EditorSession {
    const nextValue = Math.max(0, Math.min(100, strength));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.gradientSmoothing = nextValue;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static setLayerCropPercent(session: EditorSession, layerId: string, cropPercent: number): EditorSession {
    const nextValue = Math.max(0, Math.min(40, cropPercent));
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      const centerX = layer.x + layer.width / 2;
      const centerY = layer.y + layer.height / 2;
      nextLayer.cropPercent = nextValue;
      const ratio = 1 - nextValue / 100;
      const intrinsicWidth = layer.rasterWidth === undefined ? RENDER_CANVAS_WIDTH : layer.rasterWidth;
      const intrinsicHeight = layer.rasterHeight === undefined ? RENDER_CANVAS_HEIGHT : layer.rasterHeight;
      nextLayer.width = Math.max(1, Math.round(intrinsicWidth * ratio));
      nextLayer.height = Math.max(1, Math.round(intrinsicHeight * ratio));
      nextLayer.x = Math.round(centerX - nextLayer.width / 2);
      nextLayer.y = Math.round(centerY - nextLayer.height / 2);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static getLayerGeometry(session: EditorSession, layerId: string): GeometryTransformParameters {
    const layerIndex = EditorSessionService.findLayerIndex(session.document.layers, layerId);
    if (layerIndex < 0 || session.document.layers[layerIndex].geometry === undefined) {
      return {};
    }
    return EditorSessionService.copyGeometry(session.document.layers[layerIndex].geometry as GeometryTransformParameters);
  }
  static setLayerGeometry(
    session: EditorSession,
    layerId: string,
    geometry: GeometryTransformParameters
  ): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      if (layer.locked) {
        return layer;
      }
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.geometry = EditorSessionService.copyGeometry(geometry);
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static resetLayerTone(session: EditorSession, layerId: string): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      EditorSessionService.applyLayerAdjustments(nextLayer, AdjustmentPipelineService.neutralAdjustmentsForLayer(layer));
      nextLayer.brightness = 0;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static resetLayerEffects(session: EditorSession, layerId: string): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.glow = 0;
      nextLayer.highlightBloom = 0;
      nextLayer.gradientSmoothing = 0;
      nextLayer.opacity = 1;
      nextLayer.blendMode = DEFAULT_BLEND_MODE;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  /** 一次事务恢复所有非几何图像调整，避免分组重置遗漏旧光效或 LUT。 */
  static resetAllLayerAdjustments(session: EditorSession, layerId: string): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      EditorSessionService.applyLayerAdjustments(nextLayer, AdjustmentPipelineService.neutralAdjustmentsForLayer(layer));
      nextLayer.brightness = 0;
      nextLayer.glow = 0;
      nextLayer.highlightBloom = 0;
      nextLayer.gradientSmoothing = 0;
      nextLayer.opacity = 1;
      nextLayer.blendMode = DEFAULT_BLEND_MODE;
      nextLayer.lut = undefined;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  static resetLayerGeometry(session: EditorSession, layerId: string): EditorSession {
    const nextLayers = EditorSessionService.changeLayer(session.document.layers, layerId, (layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.cropPercent = 0;
      const intrinsicWidth = layer.rasterWidth === undefined ? RENDER_CANVAS_WIDTH : layer.rasterWidth;
      const intrinsicHeight = layer.rasterHeight === undefined ? RENDER_CANVAS_HEIGHT : layer.rasterHeight;
      nextLayer.width = intrinsicWidth;
      nextLayer.height = intrinsicHeight;
      nextLayer.x = layer.rasterWidth === undefined ? 0 : Math.round((RENDER_CANVAS_WIDTH - intrinsicWidth) / 2);
      nextLayer.y = layer.rasterHeight === undefined ? 0 : Math.round((RENDER_CANVAS_HEIGHT - intrinsicHeight) / 2);
      nextLayer.rotation = DEFAULT_ROTATION;
      nextLayer.scaleX = DEFAULT_SCALE;
      nextLayer.scaleY = DEFAULT_SCALE;
      nextLayer.geometry = undefined;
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
      selectedLayerIds: EditorSessionService.copySelectedLayerIds(session),
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: false
    };
  }

  /** 裁切提交时同步文档像素边界；源素材尺寸仍保留在 importedAsset / rasterWidth 中。 */
  static setDocumentDimensions(session: EditorSession, width: number, height: number): EditorSession {
    if (!Number.isFinite(width) || !Number.isFinite(height) || width < 1 || height < 1) return session;
    const nextWidth = Math.max(1, Math.round(width));
    const nextHeight = Math.max(1, Math.round(height));
    if (session.document.width === nextWidth && session.document.height === nextHeight) return session;
    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.width = nextWidth;
    nextDocument.height = nextHeight;
    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: session.selectedLayerId,
      selectedLayerIds: EditorSessionService.copySelectedLayerIds(session),
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: true
    };
  }

  static cloneSession(session: EditorSession): EditorSession {
    const document = EditorSessionService.copyDocument(session.document);
    document.importedAsset = EditorSessionService.copyImportedAsset(session.document.importedAsset);
    document.layers = session.document.layers.map((layer: EditorLayer): EditorLayer => EditorSessionService.copyLayer(layer));
    return {
      document,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: session.selectedLayerId,
      selectedLayerIds: EditorSessionService.copySelectedLayerIds(session),
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: session.dirty
    };
  }
  // 兼容测试设备已保存的 520×360、640×426 旧画布，并修复 S0 浏览误触位移。
  static normalizeCanvasLayout(session: EditorSession): EditorSession {
    let sourceWidth: number = 0;
    let sourceHeight: number = 0;
    for (let index: number = 0; index < session.document.layers.length; index += 1) {
      const layer = session.document.layers[index];
      const isCanvasLayer = layer.type === '背景' || layer.type === '图片' || layer.type === 'RAW';
      const isLegacyCanvas = layer.width === LEGACY_RENDER_CANVAS_WIDTH && layer.height === LEGACY_RENDER_CANVAS_HEIGHT;
      const isPreviousCanvas = layer.width === PREVIOUS_RENDER_CANVAS_WIDTH && layer.height === PREVIOUS_RENDER_CANVAS_HEIGHT;
      if (isCanvasLayer && (isLegacyCanvas || isPreviousCanvas)) {
        sourceWidth = layer.width;
        sourceHeight = layer.height;
        break;
      }
    }
    const hasCanvasMigration = sourceWidth > 0 && sourceHeight > 0;
    const ratioX = hasCanvasMigration ? RENDER_CANVAS_WIDTH / sourceWidth : 1;
    const ratioY = hasCanvasMigration ? RENDER_CANVAS_HEIGHT / sourceHeight : 1;
    const repairLayerId = singlePhotoCanvasRepairLayerId(session.document.layers);
    const nextLayers = session.document.layers.map((layer: EditorLayer) => {
      const nextLayer = EditorSessionService.copyLayer(layer);
      if (hasCanvasMigration) {
        nextLayer.x = Math.round(layer.x * ratioX);
        nextLayer.y = Math.round(layer.y * ratioY);
        nextLayer.width = Math.round(layer.width * ratioX);
        nextLayer.height = Math.round(layer.height * ratioY);
      }
      if (layer.id === repairLayerId) repairSinglePhotoCanvasPresentation(nextLayer);
      return nextLayer;
    });
    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.layers = nextLayers;
    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(DEFAULT_VIEWPORT),
      selectedLayerId: session.selectedLayerId,
      selectedLayerIds: EditorSessionService.copySelectedLayerIds(session),
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: session.dirty
    };
  }

  private static createSession(document: EditorDocument): EditorSession {
    const defaultViewport = EditorSessionService.copyViewport(DEFAULT_VIEWPORT);
    const selectedLayerId = document.hasImportedAsset ? document.layers[0].id : '';
    return {
      document,
      viewport: defaultViewport,
      // 空白项目不预选锁定背景层，避免启动后出现不符合直觉的蓝色选区。
      selectedLayerId,
      selectedLayerIds: selectedLayerId === '' ? [] : [selectedLayerId],
      activeTool: '浏览',
      activePanel: '图层',
      dirty: false
    };
  }

  private static createDocument(asset: ImportedAsset | undefined, projectName: string,
    blankWidth: number = 6000, blankHeight: number = 4000, blankColorProfile: string = 'sRGB'): EditorDocument {
    let baseLayers = EditorSessionService.createStarterLayers();
    if (asset !== undefined) {
      baseLayers = EditorSessionService.createImportedAssetLayers(asset);
    }

    const importedAsset = asset === undefined ? EMPTY_EDITOR_ASSET : asset;
    const hasImportedAsset = asset !== undefined;
    const documentWidth = asset === undefined ? blankWidth : (asset.pixelWidth === undefined ? 0 : asset.pixelWidth);
    const documentHeight = asset === undefined ? blankHeight : (asset.pixelHeight === undefined ? 0 : asset.pixelHeight);
    return {
      projectId: `local-${Date.now()}`,
      projectName,
      documentVersion: 1,
      width: documentWidth,
      height: documentHeight,
      colorProfile: asset === undefined ? blankColorProfile : '源文件色彩空间',
      hasImportedAsset,
      importedAsset,
      layers: baseLayers
    };
  }

  private static createStarterLayers(): EditorLayer[] {
    const backgroundMeta = EditorSessionService.createLayerMeta('背景', 1);

    const backgroundLayer: EditorLayer = {
      id: 'background-1',
      name: '背景',
      type: '背景',
      visible: true,
      locked: true,
      opacity: 1,
      assetUri: '',
      color: '#FFFFFF',
      x: backgroundMeta.x,
      y: backgroundMeta.y,
      width: backgroundMeta.width,
      height: backgroundMeta.height,
      rotation: backgroundMeta.rotation,
      scaleX: backgroundMeta.scaleX,
      scaleY: backgroundMeta.scaleY,
      blendMode: backgroundMeta.blendMode,
      adjustments: AdjustmentPipelineService.defaultAdjustments()
    };
    return [backgroundLayer];
  }

  private static createImportedAssetLayers(asset: ImportedAsset): EditorLayer[] {
    const assetLayer = EditorSessionService.createAssetLayer(asset, 1);
    return [assetLayer];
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
      displayAssetUri: asset.displayUri, hasTransparency: asset.hasTransparency,
      color: layerColor,
      x: assetMeta.x,
      y: assetMeta.y,
      width: assetMeta.width,
      height: assetMeta.height,
      rotation: assetMeta.rotation,
      scaleX: assetMeta.scaleX,
      scaleY: assetMeta.scaleY,
      blendMode: assetMeta.blendMode,
      adjustments: AdjustmentPipelineService.defaultAdjustments(),
      rawSourceUri: asset.isRawCandidate ? asset.uri : undefined,
      rawSourceFileName: asset.isRawCandidate ? asset.fileName : undefined
    };
  }

  private static createBlankLayer(index: number, assetUri: string): EditorLayer {
    const layerMeta = EditorSessionService.createLayerMeta('空白图层', index);
    return {
      id: `blank-${Date.now()}-${index}`,
      name: `图层 ${index}`,
      type: '空白图层',
      visible: true,
      locked: false,
      opacity: 1,
      assetUri,
      color: '#00000000',
      x: layerMeta.x,
      y: layerMeta.y,
      width: layerMeta.width,
      height: layerMeta.height,
      rotation: layerMeta.rotation,
      scaleX: layerMeta.scaleX,
      scaleY: layerMeta.scaleY,
      blendMode: layerMeta.blendMode,
      adjustments: AdjustmentPipelineService.defaultAdjustments()
    };
  }

  private static createGroupLayer(index: number, name: string, parentGroupId?: string): EditorLayer {
    const meta = EditorSessionService.createLayerMeta(GROUP_LAYER_TYPE, index);
    return {
      id: `group-${Date.now()}-${index}`,
      name,
      type: GROUP_LAYER_TYPE,
      visible: true,
      locked: false,
      opacity: 1,
      assetUri: '',
      color: '#64748B',
      x: meta.x,
      y: meta.y,
      width: meta.width,
      height: meta.height,
      rotation: meta.rotation,
      scaleX: meta.scaleX,
      scaleY: meta.scaleY,
      blendMode: meta.blendMode,
      parentGroupId,
      groupCollapsed: false,
      adjustments: AdjustmentPipelineService.defaultAdjustments()
    };
  }

  private static createAdjustmentLayer(
    index: number,
    name: string,
    adjustments?: LayerAdjustments,
    parentGroupId?: string
  ): EditorLayer {
    const meta = EditorSessionService.createLayerMeta(ADJUSTMENT_LAYER_TYPE, index);
    const layer: EditorLayer = {
      id: `adjustment-${Date.now()}-${index}`,
      name,
      type: ADJUSTMENT_LAYER_TYPE,
      visible: true,
      locked: false,
      opacity: 1,
      assetUri: '',
      color: '#F59E0B',
      x: meta.x,
      y: meta.y,
      width: meta.width,
      height: meta.height,
      rotation: meta.rotation,
      scaleX: meta.scaleX,
      scaleY: meta.scaleY,
      blendMode: meta.blendMode,
      parentGroupId,
      adjustments: AdjustmentPipelineService.normalizeAdjustments(adjustments)
    };
    EditorSessionService.applyLayerAdjustments(layer, layer.adjustments as LayerAdjustments);
    return layer;
  }

  private static createTextLayer(index: number, source: TextLayerSource): EditorLayer {
    const normalizedName = source.content.split('\n').join(' ').trim();
    const displayName = normalizedName.length > 16 ? `${normalizedName.substring(0, 16)}…` : normalizedName;
    return {
      id: `text-${Date.now()}-${index}`,
      name: displayName === '' ? `文字 ${index}` : displayName,
      type: '文字',
      visible: true,
      locked: false,
      opacity: 1,
      assetUri: source.assetUri,
      color: source.color,
      x: Math.round((RENDER_CANVAS_WIDTH - source.width) / 2),
      y: Math.round((RENDER_CANVAS_HEIGHT - source.height) / 2),
      width: source.width,
      height: source.height,
      rotation: DEFAULT_ROTATION,
      scaleX: DEFAULT_SCALE,
      scaleY: DEFAULT_SCALE,
      blendMode: DEFAULT_BLEND_MODE,
      adjustments: AdjustmentPipelineService.defaultAdjustments(),
      rasterWidth: source.width,
      rasterHeight: source.height,
      textContent: source.content,
      fontSize: source.fontSize,
      textColor: source.color,
      textFontFamily: source.fontFamily === undefined || source.fontFamily.trim() === ''
        ? 'HarmonyOS Sans' : source.fontFamily.trim(),
      textFontUri: source.fontUri === undefined ? '' : source.fontUri.trim(),
      textFontSource: source.fontSource === undefined ? 'default' : source.fontSource,
      textFontWeight: source.fontWeight,
      textAlignment: source.alignment,
      textLetterSpacing: source.letterSpacing,
      textLineHeight: source.lineHeight,
      textShadowEnabled: source.shadowEnabled,
      textShadowColor: source.shadowColor,
      textShadowBlur: source.shadowBlur,
      textShadowOffsetX: source.shadowOffsetX,
      textShadowOffsetY: source.shadowOffsetY
    };
  }

  private static createShapeLayer(index: number, source: ShapeLayerSource): EditorLayer {
    let displayName = '矩形';
    if (source.shapeType === 'circle') displayName = '圆形';
    if (source.shapeType === 'line') displayName = '直线';
    if (source.shapeType === 'arrow') displayName = '箭头';
    return {
      id: `shape-${Date.now()}-${index}`,
      name: `${displayName} ${index}`,
      type: '形状',
      visible: true,
      locked: false,
      opacity: 1,
      assetUri: source.assetUri,
      color: source.shapeType === 'line' || source.shapeType === 'arrow' ? source.strokeColor : source.fillColor,
      x: Math.round((RENDER_CANVAS_WIDTH - source.width) / 2),
      y: Math.round((RENDER_CANVAS_HEIGHT - source.height) / 2),
      width: source.width,
      height: source.height,
      rotation: DEFAULT_ROTATION,
      scaleX: DEFAULT_SCALE,
      scaleY: DEFAULT_SCALE,
      blendMode: DEFAULT_BLEND_MODE,
      adjustments: AdjustmentPipelineService.defaultAdjustments(),
      rasterWidth: source.width,
      rasterHeight: source.height,
      shapeType: source.shapeType,
      fillColor: source.fillColor,
      strokeColor: source.strokeColor,
      strokeWidth: source.strokeWidth
    };
  }

  private static applyTextLayerSource(layer: EditorLayer, source: TextLayerSource): void {
    const centerX = layer.x + layer.width / 2;
    const centerY = layer.y + layer.height / 2;
    layer.assetUri = source.assetUri;
    layer.color = source.color;
    layer.width = source.width;
    layer.height = source.height;
    layer.x = Math.round(centerX - source.width / 2);
    layer.y = Math.round(centerY - source.height / 2);
    layer.rasterWidth = source.width;
    layer.rasterHeight = source.height;
    layer.textContent = source.content;
    layer.fontSize = source.fontSize;
    layer.textColor = source.color;
    layer.textFontFamily = source.fontFamily === undefined || source.fontFamily.trim() === ''
      ? 'HarmonyOS Sans' : source.fontFamily.trim();
    layer.textFontUri = source.fontUri === undefined ? '' : source.fontUri.trim();
    layer.textFontSource = source.fontSource === undefined ? 'default' : source.fontSource;
    layer.textFontWeight = source.fontWeight;
    layer.textAlignment = source.alignment;
    layer.textLetterSpacing = source.letterSpacing;
    layer.textLineHeight = source.lineHeight;
    layer.textShadowEnabled = source.shadowEnabled;
    layer.textShadowColor = source.shadowColor;
    layer.textShadowBlur = source.shadowBlur;
    layer.textShadowOffsetX = source.shadowOffsetX;
    layer.textShadowOffsetY = source.shadowOffsetY;
    layer.cropPercent = 0;
  }

  private static applyShapeLayerSource(layer: EditorLayer, source: ShapeLayerSource): void {
    const centerX = layer.x + layer.width / 2;
    const centerY = layer.y + layer.height / 2;
    layer.assetUri = source.assetUri;
    layer.color = source.shapeType === 'line' || source.shapeType === 'arrow' ? source.strokeColor : source.fillColor;
    layer.width = source.width;
    layer.height = source.height;
    layer.x = Math.round(centerX - source.width / 2);
    layer.y = Math.round(centerY - source.height / 2);
    layer.rasterWidth = source.width;
    layer.rasterHeight = source.height;
    layer.shapeType = source.shapeType;
    layer.fillColor = source.fillColor;
    layer.strokeColor = source.strokeColor;
    layer.strokeWidth = source.strokeWidth;
    layer.cropPercent = 0;
  }

  private static assertTextLayerSource(source: TextLayerSource): void {
    EditorSessionService.assertRasterSource(source.assetUri, source.width, source.height);
    if (source.content.trim() === '' || !Number.isFinite(source.fontSize) ||
      source.fontSize < 8 || source.fontSize > 240 || source.color.trim() === '' ||
      (source.fontWeight !== 'regular' && source.fontWeight !== 'medium' && source.fontWeight !== 'bold') ||
      (source.alignment !== 'left' && source.alignment !== 'center' && source.alignment !== 'right') ||
      (source.fontSource !== undefined && source.fontSource !== 'default' &&
        source.fontSource !== 'system' && source.fontSource !== 'imported') ||
      (source.fontSource !== undefined && source.fontSource !== 'default' &&
        (source.fontUri === undefined || source.fontUri.trim() === ''))) {
      throw new Error('文字图层参数无效');
    }
  }

  private static assertShapeLayerSource(source: ShapeLayerSource): void {
    EditorSessionService.assertRasterSource(source.assetUri, source.width, source.height);
    if ((source.shapeType !== 'rectangle' && source.shapeType !== 'circle' &&
      source.shapeType !== 'line' && source.shapeType !== 'arrow') || source.fillColor.trim() === '' ||
      source.strokeColor.trim() === '' || !Number.isFinite(source.strokeWidth) || source.strokeWidth < 0) {
      throw new Error('形状图层参数无效');
    }
  }

  private static assertRasterSource(assetUri: string, width: number, height: number): void {
    if (assetUri.trim() === '' || !Number.isFinite(width) || !Number.isFinite(height) ||
      width < 1 || height < 1 || Math.floor(width) !== width || Math.floor(height) !== height) {
      throw new Error('图层像素资产无效');
    }
  }

  private static selectAddedLayer(session: EditorSession, layers: EditorLayer[], selectedLayerId: string): EditorSession { if (session.document.colorPipeline?.version === 2 && session.document.colorPipeline.inputReference === 'SCENE_REFERRED' && layers.some((layer: EditorLayer): boolean => layer.assetUri.trim() !== '' && !(layer.rawWorkingPrecision === 'RGBA_F16' && layer.rawWorkingPrimaries === 'REC2020_D65' && layer.rawWorkingTransfer === 'SCENE_LINEAR' && layer.rawWorkingProfileVerified === true))) throw new Error('scene-referred 项目只能包含已验证的 scene-linear Rec.2020 图层');
    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.layers = layers;
    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId,
      selectedLayerIds: selectedLayerId === '' ? [] : [selectedLayerId],
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: true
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
    if (layerType === '背景' || layerType === '图片' || layerType === 'RAW' || layerType === '空白图层' ||
      layerType === GROUP_LAYER_TYPE || layerType === ADJUSTMENT_LAYER_TYPE) {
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
    return {
      zoom: viewport.zoom,
      offsetX: viewport.offsetX,
      offsetY: viewport.offsetY,
      rotation: viewport.rotation
    };
  }

  private static copyImportedAsset(asset: ImportedAsset): ImportedAsset {
    return {
      source: asset.source,
      originalUri: asset.originalUri,
      uri: asset.uri,
      displayUri: asset.displayUri,
      fileName: asset.fileName,
      extension: asset.extension,
      isRawCandidate: asset.isRawCandidate,
      sizeText: asset.sizeText,
      sizeBytes: asset.sizeBytes,
      modifiedTimeText: asset.modifiedTimeText,
      isOriginalPhoto: asset.isOriginalPhoto,
      pixelWidth: asset.pixelWidth,
      pixelHeight: asset.pixelHeight, hasTransparency: asset.hasTransparency
    };
  }
  private static applyRawRecipe(layer: EditorLayer, source: RawDevelopmentLayerSource): void {
    layer.rawExposureEv = source.exposureEv;
    layer.rawTemperatureKelvin = source.temperatureKelvin;
    layer.rawTint = source.tint;
    layer.rawHighlightProtection = source.highlightProtection;
    layer.rawWorkingPrecision = source.workingPrecision;
    layer.rawWorkingPrimaries = source.workingPrimaries;
    layer.rawWorkingTransfer = source.workingTransfer;
    layer.rawWorkingProfileId = source.workingProfileId;
    layer.rawWorkingProfileVerified = source.workingProfileVerified;
    layer.rawOutputBitsPerChannel = source.outputBitsPerChannel;
    EditorSessionService.applyLayerAdjustments(layer, AdjustmentPipelineService.neutralAdjustmentsForLayer(layer));
    layer.brightness = 0;
    layer.glow = 0;
  }
  private static resolveRawSourceFileName(source: RawDevelopmentLayerSource, existingName?: string): string {
    if (source.rawSourceFileName !== undefined && source.rawSourceFileName.trim() !== '') {
      return source.rawSourceFileName.trim();
    }
    if (existingName !== undefined && existingName.trim() !== '') {
      return existingName.trim();
    }
    return source.asset.fileName.trim() === '' ? 'RAW 原片' : source.asset.fileName.trim();
  }
  private static applyLayerAdjustments(layer: EditorLayer, input: LayerAdjustments): void {
    const normalized = AdjustmentPipelineService.normalizeAdjustments(input);
    layer.adjustments = normalized;
    // 兼容当前检查器与旧项目字段；它们只是同一配方的镜像，不会写回像素资产。
    layer.exposure = normalized.exposure;
    layer.temperature = normalized.temperature;
    layer.tint = normalized.tint;
    layer.contrast = normalized.contrast;
    layer.saturation = normalized.saturation;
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
      displayAssetUri: layer.displayAssetUri, hasTransparency: layer.hasTransparency,
      color: layer.color,
      x: layer.x,
      y: layer.y,
      width: layer.width,
      height: layer.height,
      rotation: layer.rotation,
      scaleX: layer.scaleX,
      scaleY: layer.scaleY,
      blendMode: layer.blendMode,
      clipToBelow: layer.clipToBelow === true,
      parentGroupId: layer.parentGroupId,
      groupCollapsed: layer.type === GROUP_LAYER_TYPE ? layer.groupCollapsed === true : undefined,
      exposure: layer.exposure === undefined ? 0 : layer.exposure,
      temperature: layer.temperature === undefined ? 0 : layer.temperature,
      tint: layer.tint === undefined ? 0 : layer.tint,
      brightness: layer.brightness === undefined ? 0 : layer.brightness,
      contrast: layer.contrast === undefined ? 0 : layer.contrast,
      saturation: layer.saturation === undefined ? 0 : layer.saturation,
      glow: layer.glow === undefined ? 0 : layer.glow,
      highlightBloom: layer.highlightBloom === undefined ? 0 : layer.highlightBloom,
      gradientSmoothing: layer.gradientSmoothing === undefined ? 0 : layer.gradientSmoothing,
      cropPercent: layer.cropPercent === undefined ? 0 : layer.cropPercent,
      adjustments: AdjustmentPipelineService.fromLayer(layer),
      rasterWidth: layer.rasterWidth,
      rasterHeight: layer.rasterHeight,
      textContent: layer.textContent,
      fontSize: layer.fontSize,
      textColor: layer.textColor,
      textFontFamily: layer.textFontFamily,
      textFontUri: layer.textFontUri,
      textFontSource: layer.textFontSource,
      textFontWeight: layer.textFontWeight,
      textAlignment: layer.textAlignment,
      textLetterSpacing: layer.textLetterSpacing,
      textLineHeight: layer.textLineHeight,
      textShadowEnabled: layer.textShadowEnabled,
      textShadowColor: layer.textShadowColor,
      textShadowBlur: layer.textShadowBlur,
      textShadowOffsetX: layer.textShadowOffsetX,
      textShadowOffsetY: layer.textShadowOffsetY,
      shapeType: layer.shapeType,
      fillColor: layer.fillColor,
      strokeColor: layer.strokeColor,
      strokeWidth: layer.strokeWidth,
      rawSourceUri: layer.rawSourceUri,
      rawSourceFileName: layer.rawSourceFileName,
      rawExposureEv: layer.rawExposureEv,
      rawTemperatureKelvin: layer.rawTemperatureKelvin,
      rawTint: layer.rawTint,
      rawHighlightProtection: layer.rawHighlightProtection,
      rawWorkingPrecision: layer.rawWorkingPrecision,
      rawWorkingPrimaries: layer.rawWorkingPrimaries,
      rawWorkingTransfer: layer.rawWorkingTransfer,
      rawWorkingProfileId: layer.rawWorkingProfileId,
      rawWorkingProfileVerified: layer.rawWorkingProfileVerified,
      rawOutputBitsPerChannel: layer.rawOutputBitsPerChannel,
      maskUri: layer.maskUri,
      maskEnabled: layer.maskUri === undefined || layer.maskUri.trim() === ''
        ? undefined
        : layer.maskEnabled !== false,
      maskInverted: layer.maskUri === undefined || layer.maskUri.trim() === ''
        ? undefined
        : layer.maskInverted === true,
      maskDensity: layer.maskUri === undefined || layer.maskUri.trim() === ''
        ? undefined
        : Math.max(0, Math.min(1, layer.maskDensity === undefined ? 1 : layer.maskDensity)),
      maskWidth: layer.maskWidth,
      maskHeight: layer.maskHeight,
      maskKind: layer.maskKind,
      maskGradientEdit: copyLayerMaskGradientEdit(layer.maskGradientEdit),
      geometry: layer.geometry === undefined
        ? undefined
        : EditorSessionService.copyGeometry(layer.geometry),
      lut: layer.lut === undefined
        ? undefined
        : CubeLutRepositoryService.copyLayerSettings(layer.lut),
      sourceWorkflowJobId: layer.sourceWorkflowJobId,
      sourceArtifactId: layer.sourceArtifactId,
      workflowResult: layer.workflowResult === undefined
        ? undefined
        : EditorSessionService.copyWorkflowResult(layer.workflowResult)
    };
    EditorSessionService.applyLayerAdjustments(copied, copied.adjustments as LayerAdjustments);
    return copied;
  }

  private static copyWorkflowResult(metadata: WorkflowEditableResultMetadata): WorkflowEditableResultMetadata {
    return JSON.parse(JSON.stringify(metadata)) as WorkflowEditableResultMetadata;
  }

  private static copyGeometry(geometry: GeometryTransformParameters): GeometryTransformParameters {
    return {
      lens: geometry.lens === undefined ? undefined : {
        k1: geometry.lens.k1,
        k2: geometry.lens.k2,
        k3: geometry.lens.k3,
        p1: geometry.lens.p1,
        p2: geometry.lens.p2
      },
      chromaticAberration: geometry.chromaticAberration === undefined ? undefined : {
        redScale: geometry.chromaticAberration.redScale,
        blueScale: geometry.chromaticAberration.blueScale
      },
      vignette: geometry.vignette === undefined ? undefined : {
        amount: geometry.vignette.amount,
        falloff: geometry.vignette.falloff
      },
      lensProfile: geometry.lensProfile === undefined ? undefined : JSON.parse(JSON.stringify(geometry.lensProfile)) as LensProfileProvenance,
      rotationDegrees: geometry.rotationDegrees,
      horizonDegrees: geometry.horizonDegrees,
      verticalPerspective: geometry.verticalPerspective,
      horizontalPerspective: geometry.horizontalPerspective,
      scale: geometry.scale,
      crop: geometry.crop === undefined ? undefined : {
        left: geometry.crop.left,
        top: geometry.crop.top,
        right: geometry.crop.right,
        bottom: geometry.crop.bottom
      }
    };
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
      importedAsset: EditorSessionService.copyImportedAsset(document.importedAsset),
      colorPipeline: document.colorPipeline === undefined
        ? undefined : copyDocumentColorPipeline(document.colorPipeline),
      layers: document.layers,
      selection: document.selection === undefined ? undefined : copySelectionDescriptor(document.selection),
      lastParameterSyncSelection: document.lastParameterSyncSelection === undefined
        ? undefined
        : EditorSessionService.copyParameterSyncSelection(document.lastParameterSyncSelection)
    };
    return copied;
  }

  private static copyParameterSyncSelection(selection: LayerParameterSyncSelection): LayerParameterSyncSelection {
    return {
      exposure: selection.exposure,
      whiteBalance: selection.whiteBalance,
      tone: selection.tone,
      color: selection.color,
      toneCurve: selection.toneCurve,
      hsl: selection.hsl,
      landscapeDetail: selection.landscapeDetail,
      lut: selection.lut,
      lens: selection.lens,
      perspective: selection.perspective,
      crop: selection.crop,
      localAdjustments: selection.localAdjustments
    };
  }

  private static assertMaskDescriptor(descriptor: LayerMaskDescriptor): void {
    if (descriptor.maskUri.trim() === '' || !Number.isInteger(descriptor.width) ||
      !Number.isInteger(descriptor.height) || descriptor.width <= 0 || descriptor.height <= 0 ||
      descriptor.pixelCount !== descriptor.width * descriptor.height || descriptor.format !== 'PNG') {
      throw new Error('局部蒙版描述无效，未挂接到图层');
    }
  }

  private static normalizeParentGroupId(session: EditorSession, parentGroupId?: string): string | undefined {
    if (parentGroupId === undefined || parentGroupId.trim() === '') {
      return undefined;
    }
    const normalized = parentGroupId.trim();
    const parentIndex = EditorSessionService.findLayerIndex(session.document.layers, normalized);
    if (parentIndex < 0 || session.document.layers[parentIndex].type !== GROUP_LAYER_TYPE) {
      throw new Error('目标父节点不是有效的图层组');
    }
    return normalized;
  }

  private static normalizeLayerName(name: string, fallback: string): string {
    const trimmed = name.trim();
    return trimmed === '' ? fallback : trimmed;
  }

  private static appendTreeNodeIndexes(node: LayerTreeNode, result: number[]): void {
    result.push(node.layerIndex);
    for (let index = 0; index < node.children.length; index += 1) {
      EditorSessionService.appendTreeNodeIndexes(node.children[index], result);
    }
  }

  private static findLayerIndex(layers: EditorLayer[], layerId: string): number {
    return layers.findIndex((item: EditorLayer) => item.id === layerId);
  }

  private static toLayoutLayers(layers: EditorLayer[]): LayoutLayer[] {
    return layers.map((layer: EditorLayer): LayoutLayer => ({
      id: layer.id,
      x: layer.x,
      y: layer.y,
      width: layer.width,
      height: layer.height,
      scaleX: layer.scaleX,
      scaleY: layer.scaleY,
      rotation: layer.rotation,
      visible: layer.visible,
      locked: layer.locked || layer.type === GROUP_LAYER_TYPE || layer.type === ADJUSTMENT_LAYER_TYPE
    }));
  }

  private static applyPositionUpdates(session: EditorSession,
    updates: LayerPositionUpdate[]): EditorSession {
    if (updates.length === 0) {
      return session;
    }
    const nextLayers = session.document.layers.map((layer: EditorLayer): EditorLayer => {
      const update = updates.find((candidate: LayerPositionUpdate): boolean =>
        candidate.id === layer.id
      );
      if (update === undefined || layer.locked) {
        return layer;
      }
      const nextLayer = EditorSessionService.copyLayer(layer);
      nextLayer.x = update.x;
      nextLayer.y = update.y;
      return nextLayer;
    });
    return EditorSessionService.updateLayers(session, nextLayers);
  }

  private static copySelectedLayerIds(session: EditorSession): string[] {
    const orderedIds = session.document.layers.map((layer: EditorLayer): string => layer.id);
    return normalizeLayerSelection(session.selectedLayerIds, session.selectedLayerId, orderedIds);
  }

  private static updateLayers(session: EditorSession, layers: EditorLayer[]): EditorSession { if (session.document.colorPipeline?.version === 2 && session.document.colorPipeline.inputReference === 'SCENE_REFERRED' && layers.some((layer: EditorLayer): boolean => layer.assetUri.trim() !== '' && !(layer.rawWorkingPrecision === 'RGBA_F16' && layer.rawWorkingPrimaries === 'REC2020_D65' && layer.rawWorkingTransfer === 'SCENE_LINEAR' && layer.rawWorkingProfileVerified === true))) throw new Error('scene-referred 项目只能包含已验证的 scene-linear Rec.2020 图层');
    const nextDocument = EditorSessionService.copyDocument(session.document);
    nextDocument.layers = layers;
    return {
      document: nextDocument,
      viewport: EditorSessionService.copyViewport(session.viewport),
      selectedLayerId: session.selectedLayerId,
      selectedLayerIds: EditorSessionService.copySelectedLayerIds(session),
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
