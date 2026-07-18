import { common } from '@kit.AbilityKit';
import {
  createDefaultLumenGeneralLayerDraft,
  LumenGeneralLayerDraft
} from '../components/LumenGeneralLayerDialog';
import { EditorSession } from '../models/EditorSession';
import { FontChoice } from '../models/FontContracts';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { GeneralLayerService } from '../services/editor/GeneralLayerService';
import { BlankLayerService } from '../services/render/BlankLayerService';
import { ShapeRasterSpec, TextRasterSpec } from '../services/render/RasterLayerService';
import { EditorPageQuery } from './EditorPageQuery';
import { EditorChromePageState, LayerCreationPageState } from './IndexPageState';

export interface LayerCreationPageBridge {
  state: LayerCreationPageState;
  chrome: EditorChromePageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  gateAddLayer: () => boolean;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  syncDraft: (session: EditorSession) => void;
  collectFontChoices: (draft: LumenGeneralLayerDraft) => FontChoice[];
  registerFont: (family: string, uri: string) => void;
}

/** 透明、文字和形状图层的创建与更新控制器。 */
export class LayerCreationPageController {
  async createBlank(bridge: LayerCreationPageBridge): Promise<void> {
    if (!bridge.gateAddLayer()) return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.chrome.editorStatusMessage = '无法创建图层，请重新打开项目后再试';
      return;
    }
    try {
      const assetUri = await BlankLayerService.createTransparentAsset(context);
      const next = EditorSessionService.addBlankLayer(bridge.getSession(), assetUri);
      bridge.updateSession(next);
      bridge.syncDraft(next);
      bridge.chrome.editorStatusMessage = `已新建透明图层：${EditorPageQuery.layerName(next, next.selectedLayerId)}`;
    } catch (error) {
      bridge.chrome.editorStatusMessage = (error as Error).message;
    }
  }

  openText(bridge: LayerCreationPageBridge, editSelected: boolean = false): void {
    if (!editSelected && !bridge.gateAddLayer()) return;
    const session = bridge.getSession();
    const selected = EditorPageQuery.layer(session, session.selectedLayerId);
    bridge.state.generalLayerEditingId = editSelected && selected !== undefined && selected.type === '文字'
      ? selected.id : '';
    const draft = createDefaultLumenGeneralLayerDraft();
    if (bridge.state.generalLayerEditingId !== '' && selected !== undefined) {
      draft.textContent = selected.textContent ?? '文字';
      draft.textFontSize = selected.fontSize ?? 64;
      draft.textColor = selected.textColor ?? '#FFFFFF';
      draft.textFontFamily = selected.textFontFamily ?? 'HarmonyOS Sans';
      draft.textFontUri = selected.textFontUri ?? '';
      const source = selected.textFontSource ?? 'default';
      draft.textFontSource = source === 'system' || source === 'imported' ? source : 'default';
      draft.textFontWeight = selected.textFontWeight ?? 'regular';
      draft.textAlignment = selected.textAlignment ?? 'left';
      draft.textLetterSpacing = selected.textLetterSpacing ?? 0;
      draft.textLineHeight = selected.textLineHeight ?? 1.35;
      draft.textShadowEnabled = selected.textShadowEnabled ?? false;
      draft.textShadowColor = selected.textShadowColor ?? '#80000000';
      draft.textShadowBlur = selected.textShadowBlur ?? 8;
      draft.textShadowOffsetX = selected.textShadowOffsetX ?? 4;
      draft.textShadowOffsetY = selected.textShadowOffsetY ?? 4;
    }
    bridge.state.generalLayerDraft = draft;
    bridge.state.generalLayerMessage = '';
    bridge.state.textLayerFontChoices = bridge.collectFontChoices(draft);
    if (draft.textFontSource === 'imported' && draft.textFontUri !== '') {
      bridge.registerFont(draft.textFontFamily, draft.textFontUri);
    }
    bridge.state.generalLayerDialogMode = 'text';
  }

  openShape(bridge: LayerCreationPageBridge, editSelected: boolean = false): void {
    if (!editSelected && !bridge.gateAddLayer()) return;
    const session = bridge.getSession();
    const selected = EditorPageQuery.layer(session, session.selectedLayerId);
    bridge.state.generalLayerEditingId = editSelected && selected !== undefined && selected.type === '形状'
      ? selected.id : '';
    const draft = createDefaultLumenGeneralLayerDraft();
    if (bridge.state.generalLayerEditingId !== '' && selected !== undefined) {
      draft.shapeType = selected.shapeType ?? 'rectangle';
      draft.shapeFillColor = selected.fillColor ?? '#2C8CFF';
      draft.shapeStrokeColor = selected.strokeColor ?? '#FFFFFF';
      draft.shapeStrokeWidth = selected.strokeWidth ?? 0;
      draft.shapeWidth = selected.rasterWidth ?? 640;
      draft.shapeHeight = selected.rasterHeight ?? 360;
    }
    bridge.state.generalLayerDraft = draft;
    bridge.state.generalLayerMessage = '';
    bridge.state.generalLayerDialogMode = 'shape';
  }

  async confirm(bridge: LayerCreationPageBridge, draft: LumenGeneralLayerDraft): Promise<void> {
    if (bridge.state.generalLayerBusy || bridge.state.generalLayerDialogMode === '') return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.generalLayerMessage = '无法访问本地素材目录，请重新打开项目';
      return;
    }
    bridge.state.generalLayerBusy = true;
    try {
      let next: EditorSession;
      if (bridge.state.generalLayerDialogMode === 'text') {
        const spec: TextRasterSpec = {
          content: draft.textContent,
          fontSize: Math.round(draft.textFontSize),
          color: draft.textColor.trim(),
          fontFamily: draft.textFontFamily,
          fontUri: draft.textFontUri,
          fontSource: draft.textFontSource,
          fontWeight: draft.textFontWeight,
          alignment: draft.textAlignment,
          letterSpacing: draft.textLetterSpacing,
          lineHeight: draft.textLineHeight,
          shadowEnabled: draft.textShadowEnabled,
          shadowColor: draft.textShadowColor.trim(),
          shadowBlur: draft.textShadowBlur,
          shadowOffsetX: draft.textShadowOffsetX,
          shadowOffsetY: draft.textShadowOffsetY
        };
        next = bridge.state.generalLayerEditingId === ''
          ? await GeneralLayerService.createTextLayer(context, bridge.getSession(), spec)
          : await GeneralLayerService.updateTextLayer(
            context, bridge.getSession(), bridge.state.generalLayerEditingId, spec
          );
      } else {
        const spec: ShapeRasterSpec = {
          shapeType: draft.shapeType,
          fillColor: draft.shapeFillColor.trim(),
          width: Math.round(draft.shapeWidth),
          height: Math.round(draft.shapeHeight),
          strokeColor: draft.shapeStrokeColor.trim(),
          strokeWidth: draft.shapeStrokeWidth
        };
        next = bridge.state.generalLayerEditingId === ''
          ? await GeneralLayerService.createShapeLayer(context, bridge.getSession(), spec)
          : await GeneralLayerService.updateShapeLayer(
            context, bridge.getSession(), bridge.state.generalLayerEditingId, spec
          );
      }
      const editing = bridge.state.generalLayerEditingId !== '';
      const kind = bridge.state.generalLayerDialogMode === 'text' ? '文字' : '形状';
      bridge.updateSession(next);
      bridge.syncDraft(next);
      bridge.state.generalLayerDialogMode = '';
      bridge.state.generalLayerEditingId = '';
      bridge.chrome.editorStatusMessage = editing ? `已更新${kind}图层` : `已添加${kind}图层`;
    } catch (error) {
      bridge.state.generalLayerMessage = (error as Error).message;
    } finally {
      bridge.state.generalLayerBusy = false;
    }
  }
}
