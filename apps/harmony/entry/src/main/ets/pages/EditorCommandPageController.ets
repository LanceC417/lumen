import {
  LumenEditorDockActionId
} from '../components/LumenEditorBottomDock';
import { LumenHomeWorkflowKind } from '../components/LumenHomeComponents';
import { LumenLayerMaskAction } from '../components/LumenLayerMaskDialog';
import {
  EditorDesktopModifierState,
  EditorKeyboardController
} from '../services/editor/EditorKeyboardController';
import { EditorKeyboardAction } from '../services/editor/EditorKeyboardMath';
import { desktopEditorInputEnabled } from '../services/editor/EditorInputPolicy';
import {
  LayerAlignment,
  LayerDistribution
} from '../services/editor/LayerLayoutMath';

export interface EditorCommandPageBridge {
  currentView: () => string;
  shortcutBlocked: () => boolean;
  chromeVisible: () => boolean;
  modifiers: () => EditorDesktopModifierState;
  setModifiers: (modifiers: EditorDesktopModifierState) => void;
  setSpacePressed: (pressed: boolean) => void;
  setStatus: (message: string) => void;
  toggleCommandPalette: () => void;
  save: () => void;
  importFile: () => void;
  importClipboard: () => void;
  openExport: () => void;
  undo: () => void;
  redo: () => void;
  duplicateLayer: () => void;
  resetCanvas: () => void;
  zoom: (delta: number) => void;
  toggleChrome: () => void;
  toggleInspector: () => void;
  hideChrome: () => void;
  moveLayer: (deltaX: number, deltaY: number) => void;
  deleteLayer: () => void;
  selectWorkflow: (kind: LumenHomeWorkflowKind) => void;
  activateAdjustment: (section: string) => void;
  openLut: () => void;
  openParameterSync: () => void;
  openRawDevelopment: () => void;
  openSelectionBrush: () => void;
  openHeal: () => void;
  openClone: () => void;
  openMask: () => void;
  maskAction: (action: LumenLayerMaskAction) => void;
  rotateLayer: (delta: number) => void;
  createBlankLayer: () => void;
  openTextLayer: () => void;
  openShapeLayer: () => void;
  alignLayers: (alignment: LayerAlignment, label: string) => void;
  distributeLayers: (direction: LayerDistribution, label: string) => void;
  openBatchExport: () => void;
}

/** 键盘与 Pad 工具栏共用的语义命令分发器。 */
export class EditorCommandPageController {
  handleKey(event: KeyEvent, bridge: EditorCommandPageBridge): boolean {
    // 不消费键盘事件，让触控唤起的数值输入框继续由系统处理输入。
    if (!desktopEditorInputEnabled()) return false;
    if (bridge.currentView() !== 'editor') return false;
    const resolution = EditorKeyboardController.resolve(
      event,
      bridge.modifiers(),
      bridge.shortcutBlocked(),
      bridge.chromeVisible()
    );
    bridge.setModifiers(resolution.modifiers);
    if (!resolution.decision.handled) return false;
    this.applyKeyboard(bridge, resolution.decision.action,
      resolution.decision.moveX, resolution.decision.moveY);
    return true;
  }

  private applyKeyboard(bridge: EditorCommandPageBridge, action: EditorKeyboardAction,
    moveX: number, moveY: number): void {
    if (action === 'space-start') {
      bridge.setSpacePressed(true);
      bridge.setStatus('可使用画布缩放与平移手势');
    } else if (action === 'space-end') bridge.setSpacePressed(false);
    else if (action === 'toggle-command-palette') bridge.toggleCommandPalette();
    else if (action === 'save') bridge.save();
    else if (action === 'import') bridge.importFile();
    else if (action === 'paste') bridge.setStatus('当前版本请使用“打开照片”导入 JPEG 或 PNG');
    else if (action === 'export') bridge.openExport();
    else if (action === 'undo') bridge.undo();
    else if (action === 'redo') bridge.redo();
    else if (action === 'duplicate-layer') bridge.duplicateLayer();
    else if (action === 'fit-canvas') bridge.resetCanvas();
    else if (action === 'zoom-in') bridge.zoom(0.1);
    else if (action === 'zoom-out') bridge.zoom(-0.1);
    else if (action === 'toggle-chrome') bridge.setStatus('顶部栏保持显示');
    else if (action === 'toggle-inspector') bridge.toggleInspector();
    else if (action === 'hide-chrome') bridge.setStatus('顶部栏保持显示');
    else if (action === 'move-layer') bridge.moveLayer(moveX, moveY);
    else if (action === 'delete-layer') bridge.deleteLayer();
  }

  handleDock(id: LumenEditorDockActionId, bridge: EditorCommandPageBridge): void {
    if (id === 'hdr' || id === 'focus-stack' || id === 'stack' || id === 'panorama' || id === 'timelapse') {
      bridge.selectWorkflow(id);
      return;
    }
    if (id === 'star-reduction') {
      bridge.selectWorkflow('milky-way-star-reduction');
      return;
    }
    if (id === 'tone' || id === 'effects' || id === 'geometry') {
      bridge.activateAdjustment(id);
      return;
    }
    if (id === 'lut') bridge.openLut();
    else if (id === 'parameter-sync') bridge.openParameterSync();
    else if (id === 'raw-development') bridge.openRawDevelopment();
    else if (id === 'selection-brush') bridge.openSelectionBrush();
    else if (id === 'heal') bridge.openHeal();
    else if (id === 'clone') bridge.openClone();
    else if (id === 'mask-brush') bridge.openMask();
    else if (id === 'luminance-mask') bridge.maskAction('luminance');
    else if (id === 'linear-mask') bridge.maskAction('linear');
    else if (id === 'radial-mask') bridge.maskAction('radial');
    else if (id === 'sky-mask') bridge.maskAction('semantic-sky');
    else if (id === 'ground-mask') bridge.maskAction('semantic-ground');
    else if (id === 'star-mask') bridge.maskAction('semantic-stars');
    else if (id === 'toggle-mask') bridge.maskAction('toggle-enabled');
    else if (id === 'invert-mask') bridge.maskAction('invert');
    else if (id === 'remove-mask') bridge.maskAction('remove');
    else if (id === 'rotate-left') bridge.rotateLayer(-90);
    else if (id === 'rotate-right') bridge.rotateLayer(90);
    else if (id === 'fit-canvas') bridge.resetCanvas();
    else if (id === 'blank-layer') bridge.createBlankLayer();
    else if (id === 'image-layer') bridge.importFile();
    else if (id === 'clipboard-layer') bridge.importClipboard();
    else if (id === 'text-layer') bridge.openTextLayer();
    else if (id === 'shape-layer') bridge.openShapeLayer();
    else if (id === 'align-left') bridge.alignLayers('left', '左对齐');
    else if (id === 'align-center-horizontal') bridge.alignLayers('center-horizontal', '水平居中');
    else if (id === 'align-right') bridge.alignLayers('right', '右对齐');
    else if (id === 'align-top') bridge.alignLayers('top', '顶部对齐');
    else if (id === 'align-center-vertical') bridge.alignLayers('center-vertical', '垂直居中');
    else if (id === 'align-bottom') bridge.alignLayers('bottom', '底部对齐');
    else if (id === 'distribute-horizontal') bridge.distributeLayers('horizontal', '水平分布');
    else if (id === 'distribute-vertical') bridge.distributeLayers('vertical', '垂直分布');
    else if (id === 'undo') bridge.undo();
    else if (id === 'redo') bridge.redo();
    else if (id === 'batch-export') bridge.openBatchExport();
  }
}
