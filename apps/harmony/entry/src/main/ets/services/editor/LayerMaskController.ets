import { common } from '@kit.AbilityKit';
import { EditorLayer, EditorSession } from '../../models/EditorSession';
import { LayerMaskGradientEdit } from '../../models/LayerMaskGradientEditMath';
import {
  LayerMaskDescriptor,
  LinearGradientMaskSpec,
  MaskBrushPoint,
  MaskBrushStroke,
  MaskCombineMode,
  MaskSize,
  RadialGradientMaskSpec,
  RasterMaskError,
  SemanticMaskProgress,
  SkyMaskSpec,
  StarMaskSpec
} from '../../models/LayerMaskContracts';
import { EditorSessionService } from './EditorSessionService';
import { RasterMaskService, SemanticMaskCancelToken } from './RasterMaskService';

interface LayerMaskClipboardEntry {
  descriptor: LayerMaskDescriptor;
  enabled: boolean;
  inverted: boolean;
  density: number;
  gradientEdit?: LayerMaskGradientEdit;
}

export interface LayerMaskControllerSettings {
  combineMode: string;
  paintMode: string;
  brushRadius: number;
  brushHardness: number;
  brushFlow: number;
  luminanceMinimum: number;
  luminanceMaximum: number;
  luminanceFeather: number;
  targetRed: number;
  targetGreen: number;
  targetBlue: number;
  colorTolerance: number;
  colorFeather: number;
  skySensitivity: number;
  skyFeather: number;
  skyEdgeProtection: number;
  starSensitivity: number;
  starRadius: number;
  starMinimumBrightness: number;
}

/** 页面响应式字段与蒙版像素服务之间的最小连接面。 */
export interface LayerMaskControllerBridge {
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  getSelectedLayer: () => EditorLayer | undefined;
  getLayer: (layerId: string) => EditorLayer | undefined;
  getPreferredMaskSize: () => MaskSize;
  getSettings: () => LayerMaskControllerSettings;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  removeAdjustmentPreview: (layerId: string) => void;
  requestAdjustmentPreview: () => void;
  setBusy: (busy: boolean) => void;
  setMessage: (message: string) => void;
  setStatus: (message: string) => void;
  setSemanticProgress: (progress: number) => void;
  setPaintMode: (mode: string) => void;
  setDialogVisible: (visible: boolean) => void;
  setHasCopiedMask: (hasCopied: boolean) => void;
}

/**
 * 图层蒙版业务控制器。
 *
 * 页面保留触摸坐标采样和弹窗显示字段；像素生成、组合、乐观锁、复制粘贴与取消语义识别
 * 全部在这里完成。这样新人排查“蒙版覆盖了错误图层”时只需阅读一个有明确输入输出的模块。
 */
export class LayerMaskController {
  private clipboard: LayerMaskClipboardEntry | undefined = undefined;
  private semanticToken: SemanticMaskCancelToken | undefined = undefined;

  hasClipboard(): boolean {
    return this.clipboard !== undefined;
  }

  semanticRunning(): boolean {
    return this.semanticToken !== undefined;
  }

  resetForOpen(bridge: LayerMaskControllerBridge): void {
    if (this.semanticToken !== undefined) {
      RasterMaskService.cancelSemantic(this.semanticToken);
      this.semanticToken = undefined;
    }
    bridge.setSemanticProgress(0);
  }

  async copySelected(bridge: LayerMaskControllerBridge): Promise<void> {
    const layer = bridge.getSelectedLayer();
    if (layer === undefined || layer.maskUri === undefined || layer.maskUri.trim() === '') {
      bridge.setMessage('当前图层没有可复制的蒙版');
      return;
    }
    const targetLayerId = layer.id;
    const maskUri = layer.maskUri;
    const expectedSize: MaskSize | undefined = layer.maskWidth === undefined || layer.maskHeight === undefined
      ? undefined : { width: layer.maskWidth, height: layer.maskHeight };
    bridge.setBusy(true);
    bridge.setMessage('正在验证蒙版像素');
    try {
      const descriptor = await RasterMaskService.validate(maskUri, expectedSize);
      const current = bridge.getLayer(targetLayerId);
      if (current === undefined || current.maskUri !== maskUri) {
        bridge.setMessage('复制期间目标蒙版已改变，请重试');
        return;
      }
      this.clipboard = {
        descriptor,
        enabled: current.maskEnabled !== false,
        inverted: current.maskInverted === true,
        density: current.maskDensity === undefined ? 1 : Math.max(0, Math.min(1, current.maskDensity)),
        gradientEdit: LayerMaskController.copyGradientEdit(current.maskGradientEdit)
      };
      bridge.setHasCopiedMask(true);
      bridge.setMessage(`已复制 ${descriptor.width} × ${descriptor.height} 蒙版`);
    } catch (error) {
      bridge.setMessage(LayerMaskController.errorMessage(error as Error));
    } finally {
      bridge.setBusy(false);
    }
  }

  async pasteSelected(bridge: LayerMaskControllerBridge): Promise<void> {
    const layer = bridge.getSelectedLayer();
    const clipboard = this.clipboard;
    if (layer === undefined || clipboard === undefined) {
      bridge.setMessage('还没有可粘贴的蒙版');
      return;
    }
    if (layer.locked) {
      bridge.setMessage('请先解锁目标图层');
      return;
    }
    const targetLayerId = layer.id;
    const targetMaskUri = layer.maskUri === undefined ? '' : layer.maskUri;
    const targetMaskWidth = layer.maskWidth;
    const targetMaskHeight = layer.maskHeight;
    if (layer.maskWidth !== undefined && layer.maskHeight !== undefined &&
      (layer.maskWidth !== clipboard.descriptor.width || layer.maskHeight !== clipboard.descriptor.height)) {
      bridge.setMessage(`目标蒙版为 ${layer.maskWidth} × ${layer.maskHeight}，与复制的 ` +
        `${clipboard.descriptor.width} × ${clipboard.descriptor.height} 不一致`);
      return;
    }
    bridge.setBusy(true);
    bridge.setMessage('正在核对并粘贴蒙版');
    try {
      const descriptor = await RasterMaskService.validate(clipboard.descriptor.maskUri, {
        width: clipboard.descriptor.width,
        height: clipboard.descriptor.height
      });
      const current = bridge.getLayer(targetLayerId);
      const currentMaskUri = current === undefined || current.maskUri === undefined ? '' : current.maskUri;
      if (current === undefined || current.locked || currentMaskUri !== targetMaskUri ||
        current.maskWidth !== targetMaskWidth || current.maskHeight !== targetMaskHeight) {
        bridge.setMessage('粘贴期间目标图层已改变');
        return;
      }
      let nextSession = EditorSessionService.attachLayerMask(
        bridge.getSession(), targetLayerId, descriptor, LayerMaskController.copyGradientEdit(clipboard.gradientEdit)
      );
      nextSession = EditorSessionService.setLayerMaskEnabled(nextSession, targetLayerId, clipboard.enabled);
      nextSession = EditorSessionService.setLayerMaskInverted(nextSession, targetLayerId, clipboard.inverted);
      nextSession = EditorSessionService.setLayerMaskDensity(nextSession, targetLayerId, clipboard.density);
      if (nextSession === bridge.getSession()) {
        bridge.setMessage('当前图层无法粘贴蒙版');
        return;
      }
      bridge.updateSession(nextSession);
      bridge.removeAdjustmentPreview(targetLayerId);
      if (bridge.getSession().selectedLayerId === targetLayerId) {
        bridge.requestAdjustmentPreview();
      }
      bridge.setMessage('蒙版已粘贴；像素文件保持不可变共享');
      bridge.setStatus('蒙版已粘贴；像素文件保持不可变共享');
    } catch (error) {
      bridge.setMessage(LayerMaskController.errorMessage(error as Error));
    } finally {
      bridge.setBusy(false);
    }
  }

  async createSolid(bridge: LayerMaskControllerBridge, selected: boolean): Promise<void> {
    const context = bridge.getContext();
    const layer = bridge.getSelectedLayer();
    if (context === undefined || layer === undefined) return;
    bridge.setBusy(true);
    bridge.setMessage(selected ? '正在创建全显蒙版' : '正在创建全隐蒙版');
    try {
      const descriptor = await RasterMaskService.createBlank(context, bridge.getPreferredMaskSize(), selected);
      await this.applyGenerated(
        bridge, descriptor, selected ? '已创建全显蒙版' : '已创建全隐蒙版',
        layer.id, layer.maskUri === undefined ? '' : layer.maskUri, bridge.getSettings().combineMode
      );
      bridge.setPaintMode(selected ? 'erase' : 'add');
    } catch (error) {
      bridge.setMessage(LayerMaskController.errorMessage(error as Error));
    } finally {
      bridge.setBusy(false);
    }
  }

  async createLinear(bridge: LayerMaskControllerBridge): Promise<void> {
    const layer = bridge.getSelectedLayer();
    if (layer === undefined) return;
    const size = LayerMaskController.maskSize(layer);
    const spec: LinearGradientMaskSpec = {
      startX: size.width / 2, startY: 0, endX: size.width / 2, endY: size.height,
      hardness: 0.25, invert: false
    };
    await this.createLinearWithSpec(
      bridge, spec, undefined, LayerMaskController.linearGradientEdit(spec, size),
      '已生成从上到下的线性渐变蒙版'
    );
  }

  async createLinearWithSpec(bridge: LayerMaskControllerBridge, spec: LinearGradientMaskSpec,
    combinationBaseMaskUri?: string,
    gradientEdit?: LayerMaskGradientEdit,
    successMessage: string = '已生成可编辑的线性渐变蒙版'): Promise<void> {
    const context = bridge.getContext();
    const layer = bridge.getSelectedLayer();
    if (context === undefined || layer === undefined) return;
    const size = LayerMaskController.maskSize(layer);
    bridge.setBusy(true);
    bridge.setMessage('正在生成线性渐变');
    try {
      const descriptor = await RasterMaskService.createLinearGradient(context, size, spec);
      await this.applyGenerated(bridge, descriptor, successMessage,
        layer.id, layer.maskUri === undefined ? '' : layer.maskUri, bridge.getSettings().combineMode,
        combinationBaseMaskUri, gradientEdit === undefined
          ? LayerMaskController.linearGradientEdit(spec, size) : gradientEdit);
    } catch (error) {
      bridge.setMessage(LayerMaskController.errorMessage(error as Error));
    } finally {
      bridge.setBusy(false);
    }
  }

  async createRadial(bridge: LayerMaskControllerBridge): Promise<void> {
    const layer = bridge.getSelectedLayer();
    if (layer === undefined) return;
    const size = LayerMaskController.maskSize(layer);
    const spec: RadialGradientMaskSpec = {
      centerX: size.width / 2, centerY: size.height / 2,
      radiusX: size.width * 0.42, radiusY: size.height * 0.42,
      hardness: 0.2, invert: false
    };
    await this.createRadialWithSpec(
      bridge, spec, undefined, LayerMaskController.radialGradientEdit(spec, size),
      '已生成居中的径向渐变蒙版'
    );
  }

  async createRadialWithSpec(bridge: LayerMaskControllerBridge, spec: RadialGradientMaskSpec,
    combinationBaseMaskUri?: string,
    gradientEdit?: LayerMaskGradientEdit,
    successMessage: string = '已生成可编辑的径向渐变蒙版'): Promise<void> {
    const context = bridge.getContext();
    const layer = bridge.getSelectedLayer();
    if (context === undefined || layer === undefined) return;
    const size = LayerMaskController.maskSize(layer);
    bridge.setBusy(true);
    bridge.setMessage('正在生成径向渐变');
    try {
      const descriptor = await RasterMaskService.createRadialGradient(context, size, spec);
      await this.applyGenerated(bridge, descriptor, successMessage,
        layer.id, layer.maskUri === undefined ? '' : layer.maskUri, bridge.getSettings().combineMode,
        combinationBaseMaskUri, gradientEdit === undefined
          ? LayerMaskController.radialGradientEdit(spec, size) : gradientEdit);
    } catch (error) {
      bridge.setMessage(LayerMaskController.errorMessage(error as Error));
    } finally {
      bridge.setBusy(false);
    }
  }

  async createLuminance(bridge: LayerMaskControllerBridge): Promise<void> {
    const context = bridge.getContext();
    const layer = bridge.getSelectedLayer();
    if (context === undefined || layer === undefined) return;
    if (layer.assetUri.trim() === '') {
      bridge.setMessage('亮度范围需要像素图层；组与调整图层可使用画笔、线性或径向蒙版');
      return;
    }
    const settings = bridge.getSettings();
    bridge.setBusy(true);
    bridge.setMessage('正在分析画面亮度');
    try {
      const descriptor = await RasterMaskService.createLuminanceRange(context, layer.assetUri, {
        minimum: Math.round(Math.min(settings.luminanceMinimum, settings.luminanceMaximum)),
        maximum: Math.round(Math.max(settings.luminanceMinimum, settings.luminanceMaximum)),
        feather: Math.round(settings.luminanceFeather), invert: false
      });
      await this.applyGenerated(bridge, descriptor, '亮度范围蒙版已按原图像素生成',
        layer.id, layer.maskUri === undefined ? '' : layer.maskUri, settings.combineMode);
    } catch (error) {
      bridge.setMessage(LayerMaskController.errorMessage(error as Error));
    } finally {
      bridge.setBusy(false);
    }
  }

  async createColor(bridge: LayerMaskControllerBridge): Promise<void> {
    const context = bridge.getContext();
    const layer = bridge.getSelectedLayer();
    if (context === undefined || layer === undefined) return;
    if (layer.assetUri.trim() === '') {
      bridge.setMessage('颜色范围需要像素图层；组与调整图层可使用画笔、线性或径向蒙版');
      return;
    }
    const settings = bridge.getSettings();
    bridge.setBusy(true);
    bridge.setMessage('正在分析画面颜色');
    try {
      const descriptor = await RasterMaskService.createColorRange(context, layer.assetUri, {
        target: {
          red: Math.round(settings.targetRed),
          green: Math.round(settings.targetGreen),
          blue: Math.round(settings.targetBlue)
        },
        tolerance: settings.colorTolerance, feather: settings.colorFeather, invert: false
      });
      await this.applyGenerated(bridge, descriptor, '颜色范围蒙版已按原图像素生成',
        layer.id, layer.maskUri === undefined ? '' : layer.maskUri, settings.combineMode);
    } catch (error) {
      bridge.setMessage(LayerMaskController.errorMessage(error as Error));
    } finally {
      bridge.setBusy(false);
    }
  }

  cancelSemantic(bridge: LayerMaskControllerBridge): void {
    if (this.semanticToken === undefined) return;
    RasterMaskService.cancelSemantic(this.semanticToken);
    bridge.setMessage('正在安全停止识别');
  }

  async createSemantic(bridge: LayerMaskControllerBridge, kind: string): Promise<void> {
    if (this.semanticToken !== undefined) {
      bridge.setMessage('已有识别任务正在运行，可先停止后再重试');
      return;
    }
    const context = bridge.getContext();
    const layer = bridge.getSelectedLayer();
    if (context === undefined || layer === undefined) return;
    if (layer.assetUri.trim() === '') {
      bridge.setMessage('天空、地景和星点识别需要直接读取像素图层');
      return;
    }
    const settings = bridge.getSettings();
    const token = RasterMaskService.createSemanticCancelToken();
    this.semanticToken = token;
    bridge.setSemanticProgress(0);
    bridge.setBusy(true);
    const initialMessage = kind === 'sky' ? '正在识别天空' :
      (kind === 'ground' ? '正在识别地景' : '正在识别星点');
    bridge.setMessage(initialMessage);
    bridge.setStatus(initialMessage);
    const progressHandler = (progress: SemanticMaskProgress): void => {
      if (this.semanticToken === token && !token.cancelled) {
        bridge.setSemanticProgress(progress.fraction);
        const phaseLabel = progress.phase === 'decoding' ? '读取照片' :
          (progress.phase === 'analyzing' ? '分析区域' :
            (progress.phase === 'feathering' ? '细化边缘' : '保存蒙版'));
        bridge.setMessage(`${initialMessage} · ${phaseLabel} ${Math.round(progress.fraction * 100)}%`);
      }
    };
    try {
      let descriptor: LayerMaskDescriptor;
      if (kind === 'sky' || kind === 'ground') {
        const skySpec: SkyMaskSpec = {
          sensitivity: settings.skySensitivity / 100,
          featherRadius: Math.round(settings.skyFeather),
          edgeProtection: settings.skyEdgeProtection / 100
        };
        descriptor = kind === 'sky'
          ? await RasterMaskService.createSkyMask(context, layer.assetUri, skySpec, token, progressHandler)
          : await RasterMaskService.createGroundMask(context, layer.assetUri, skySpec, token, progressHandler);
      } else {
        const starSpec: StarMaskSpec = {
          sensitivity: settings.starSensitivity / 100,
          radius: settings.starRadius,
          minimumBrightness: Math.round(settings.starMinimumBrightness),
          colorProtection: RasterMaskService.defaultStarMaskSpec().colorProtection
        };
        descriptor = await RasterMaskService.createStarMask(context, layer.assetUri, starSpec, token, progressHandler);
      }
      if (token.cancelled || this.semanticToken !== token) return;
      const message = kind === 'sky' ? '天空蒙版已生成，可继续用画笔修边' :
        (kind === 'ground' ? '地景蒙版已生成，可继续用画笔修边' : '星点蒙版已生成，可继续增减范围');
      bridge.setSemanticProgress(1);
      await this.applyGenerated(bridge, descriptor, message, layer.id,
        layer.maskUri === undefined ? '' : layer.maskUri, settings.combineMode);
    } catch (error) {
      const maskError = error as RasterMaskError;
      const failureMessage = maskError.code === 'CANCELLED'
        ? '识别已停止' : LayerMaskController.errorMessage(maskError as Error);
      bridge.setMessage(failureMessage);
      bridge.setStatus(failureMessage);
    } finally {
      if (this.semanticToken === token) {
        this.semanticToken = undefined;
        bridge.setBusy(false);
      }
    }
  }

  toggleEnabled(bridge: LayerMaskControllerBridge): void {
    const session = bridge.getSession();
    const next = EditorSessionService.toggleLayerMaskEnabled(session, session.selectedLayerId);
    if (next === session) return;
    bridge.updateSession(next);
    bridge.requestAdjustmentPreview();
    const layer = bridge.getSelectedLayer();
    bridge.setMessage(layer !== undefined && layer.maskEnabled !== false ? '蒙版已启用' : '蒙版已停用');
  }

  toggleInverted(bridge: LayerMaskControllerBridge): void {
    const session = bridge.getSession();
    const next = EditorSessionService.toggleLayerMaskInverted(session, session.selectedLayerId);
    if (next === session) return;
    bridge.updateSession(next);
    bridge.requestAdjustmentPreview();
    bridge.setMessage('蒙版反相状态已更新');
  }

  remove(bridge: LayerMaskControllerBridge): void {
    const session = bridge.getSession();
    const next = EditorSessionService.removeLayerMask(session, session.selectedLayerId);
    if (next === session) return;
    bridge.updateSession(next);
    bridge.requestAdjustmentPreview();
    bridge.setMessage('蒙版已移除');
    bridge.setDialogVisible(false);
    bridge.setStatus('图层蒙版已移除');
  }

  async commitBrushStroke(bridge: LayerMaskControllerBridge,
    points: MaskBrushPoint[], previewWidth: number): Promise<void> {
    const context = bridge.getContext();
    const layer = bridge.getSelectedLayer();
    if (context === undefined || layer === undefined || layer.maskUri === undefined ||
      layer.maskUri.trim() === '' || points.length === 0) return;
    const settings = bridge.getSettings();
    const size = LayerMaskController.maskSize(layer);
    const stroke: MaskBrushStroke = {
      points,
      radius: Math.max(1, settings.brushRadius / previewWidth * size.width),
      hardness: settings.brushHardness / 100,
      flow: settings.brushFlow / 100,
      mode: settings.paintMode === 'erase' ? 'erase' : 'add'
    };
    bridge.setBusy(true);
    bridge.setMessage('正在写入蒙版笔触');
    try {
      const descriptor = await RasterMaskService.applyBrushStroke(context, layer.maskUri, stroke);
      this.applyDescriptor(bridge, descriptor,
        settings.paintMode === 'erase' ? '已擦除蒙版区域' : '已添加蒙版区域', layer.id);
    } catch (error) {
      bridge.setMessage(LayerMaskController.errorMessage(error as Error));
    } finally {
      bridge.setBusy(false);
    }
  }

  private applyDescriptor(bridge: LayerMaskControllerBridge, descriptor: LayerMaskDescriptor,
    message: string, layerId: string, gradientEdit?: LayerMaskGradientEdit): void {
    const currentSession = bridge.getSession();
    const nextSession = EditorSessionService.attachLayerMask(currentSession, layerId, descriptor, gradientEdit);
    if (nextSession === currentSession) {
      bridge.setMessage('当前图层无法挂接蒙版');
      return;
    }
    bridge.updateSession(nextSession);
    bridge.removeAdjustmentPreview(layerId);
    if (bridge.getSession().selectedLayerId === layerId) bridge.requestAdjustmentPreview();
    bridge.setMessage(message);
    bridge.setStatus(message);
  }

  private async applyGenerated(bridge: LayerMaskControllerBridge, descriptor: LayerMaskDescriptor,
    message: string, targetLayerId: string, baseMaskUri: string, combineMode: string,
    combinationBaseMaskUri?: string, gradientEdit?: LayerMaskGradientEdit): Promise<void> {
    const context = bridge.getContext();
    if (context === undefined) return;
    const targetBeforeCombine = bridge.getLayer(targetLayerId);
    const currentBase = targetBeforeCombine === undefined || targetBeforeCombine.maskUri === undefined
      ? '' : targetBeforeCombine.maskUri;
    if (targetBeforeCombine === undefined || targetBeforeCombine.locked || currentBase !== baseMaskUri) {
      bridge.setMessage('生成期间目标图层或原蒙版已改变，请重试');
      return;
    }
    let resolved = descriptor;
    let resolvedMessage = message;
    const combineSourceUri = combinationBaseMaskUri === undefined ? baseMaskUri : combinationBaseMaskUri;
    const combinesWithBase = combineSourceUri.trim() !== '' && combineMode !== 'replace';
    if (combinesWithBase) {
      resolved = await RasterMaskService.combine(
        context, combineSourceUri, descriptor.maskUri, combineMode as MaskCombineMode
      );
      const operation = combineMode === 'union' ? '并入' : (combineMode === 'intersection' ? '相交' : '减去');
      resolvedMessage = `${message}，已与原蒙版${operation}`;
    }
    const targetBeforeCommit = bridge.getLayer(targetLayerId);
    const commitBase = targetBeforeCommit === undefined || targetBeforeCommit.maskUri === undefined
      ? '' : targetBeforeCommit.maskUri;
    if (targetBeforeCommit === undefined || targetBeforeCommit.locked || commitBase !== baseMaskUri) {
      bridge.setMessage('处理期间目标图层或原蒙版已改变，未覆盖现有蒙版');
      return;
    }
    const committedGradientEdit = gradientEdit === undefined ? undefined : {
      mode: gradientEdit.mode,
      startX: gradientEdit.startX,
      startY: gradientEdit.startY,
      endX: gradientEdit.endX,
      endY: gradientEdit.endY,
      hardness: gradientEdit.hardness,
      combineMode: combinesWithBase ? combineMode as 'union' | 'intersection' | 'subtract' : 'replace',
      baseMaskUri: combinesWithBase ? combineSourceUri : undefined
    } as LayerMaskGradientEdit;
    this.applyDescriptor(bridge, resolved, resolvedMessage, targetLayerId, committedGradientEdit);
  }

  private static linearGradientEdit(spec: LinearGradientMaskSpec, size: MaskSize): LayerMaskGradientEdit {
    return {
      mode: 'linear',
      startX: Math.max(0, Math.min(1, spec.startX / Math.max(1, size.width))),
      startY: Math.max(0, Math.min(1, spec.startY / Math.max(1, size.height))),
      endX: Math.max(0, Math.min(1, spec.endX / Math.max(1, size.width))),
      endY: Math.max(0, Math.min(1, spec.endY / Math.max(1, size.height))),
      hardness: Math.max(0, Math.min(1, spec.hardness)),
      combineMode: 'replace'
    };
  }

  private static radialGradientEdit(spec: RadialGradientMaskSpec, size: MaskSize): LayerMaskGradientEdit {
    const startX = Math.max(0, Math.min(1, spec.centerX / Math.max(1, size.width)));
    const startY = Math.max(0, Math.min(1, spec.centerY / Math.max(1, size.height)));
    return {
      mode: 'radial',
      startX,
      startY,
      endX: Math.max(0, Math.min(1, startX + spec.radiusX / Math.max(1, size.width))),
      endY: Math.max(0, Math.min(1, startY + spec.radiusY / Math.max(1, size.height))),
      hardness: Math.max(0, Math.min(1, spec.hardness)),
      combineMode: 'replace'
    };
  }

  private static copyGradientEdit(value?: LayerMaskGradientEdit): LayerMaskGradientEdit | undefined {
    return value === undefined ? undefined : {
      mode: value.mode,
      startX: value.startX,
      startY: value.startY,
      endX: value.endX,
      endY: value.endY,
      hardness: value.hardness,
      combineMode: value.combineMode,
      baseMaskUri: value.baseMaskUri
    };
  }

  static maskSize(layer: EditorLayer | undefined, fallback?: MaskSize): MaskSize {
    return layer !== undefined && layer.maskWidth !== undefined && layer.maskHeight !== undefined
      ? { width: layer.maskWidth, height: layer.maskHeight }
      : (fallback === undefined ? { width: 900, height: 600 } : fallback);
  }

  static errorMessage(error: Error): string {
    const maskError = error as RasterMaskError;
    return maskError.message === '' ? '局部蒙版处理失败' : maskError.message;
  }
}
