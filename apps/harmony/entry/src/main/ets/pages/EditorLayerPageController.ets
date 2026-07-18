import { EditorLayer, EditorSession } from '../models/EditorSession';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import {
  LayerAlignment,
  LayerDistribution,
  LayerSelectionMode
} from '../services/editor/LayerLayoutMath';
import { GROUP_LAYER_TYPE } from '../services/editor/LayerStructureMath';
import { EditorPageQuery } from './EditorPageQuery';
import { LayerDisplayItem } from './IndexPageContracts';
import { EditorChromePageState, ProjectPageState } from './IndexPageState';

export interface EditorLayerPageBridge {
  state: ProjectPageState;
  chrome: EditorChromePageState;
  getSession: () => EditorSession;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  syncDraft: (session: EditorSession) => void;
  gateAddLayer: () => boolean;
  gateAdvancedAdjustment: () => boolean;
  selectPanel: (panel: string) => void;
  displayItems: () => LayerDisplayItem[];
  removePreview: (layerId: string) => void;
}

/**
 * 图层树与基础属性控制器。
 * 所有动作先执行继承锁定和权益检查，再通过同一个会话入口发布，保证滑动、按钮和键盘行为一致。
 */
export class EditorLayerPageController {
  select(bridge: EditorLayerPageBridge, layerId: string, mode: LayerSelectionMode): void {
    const orderedLayerIds = bridge.displayItems().map((item: LayerDisplayItem): string => item.layer.id);
    const nextSession = EditorSessionService.updateLayerSelection(
      bridge.getSession(), layerId, mode, orderedLayerIds
    );
    bridge.updateSession(nextSession, false);
    bridge.syncDraft(nextSession);
    const selected = EditorPageQuery.layer(nextSession, layerId);
    if (selected !== undefined && selected.type === '调整' && bridge.chrome.editorAdjustSection === 'geometry') {
      bridge.chrome.editorAdjustSection = 'tone';
    }
    const selectedCount = EditorSessionService.getSelectedLayerIds(nextSession).length;
    bridge.chrome.editorStatusMessage = selectedCount > 1
      ? `已选择 ${selectedCount} 个图层`
      : `当前图层：${EditorPageQuery.layerName(nextSession, layerId)}`;
  }

  isSelected(bridge: EditorLayerPageBridge, layerId: string): boolean {
    return EditorSessionService.getSelectedLayerIds(bridge.getSession()).indexOf(layerId) >= 0;
  }

  align(bridge: EditorLayerPageBridge, alignment: LayerAlignment, label: string): void {
    const session = bridge.getSession();
    if (EditorPageQuery.selectedCount(session) < 2) {
      bridge.chrome.editorStatusMessage = '请先按 Shift 或 Cmd/Ctrl 选择至少两个图层';
      return;
    }
    const nextSession = EditorSessionService.alignSelectedLayers(session, alignment);
    if (nextSession === session) {
      bridge.chrome.editorStatusMessage = '所选图层无法对齐，请检查是否被锁定';
      return;
    }
    bridge.updateSession(nextSession);
    bridge.chrome.editorStatusMessage = `已${label} ${EditorPageQuery.selectedCount(bridge.getSession())} 个图层`;
  }

  distribute(bridge: EditorLayerPageBridge, direction: LayerDistribution, label: string): void {
    const session = bridge.getSession();
    if (EditorPageQuery.selectedCount(session) < 3) {
      bridge.chrome.editorStatusMessage = '均匀分布需要至少三个未锁定图层';
      return;
    }
    const nextSession = EditorSessionService.distributeSelectedLayers(session, direction);
    if (nextSession === session) {
      bridge.chrome.editorStatusMessage = '所选图层无法分布，请检查是否被锁定';
      return;
    }
    bridge.updateSession(nextSession);
    bridge.chrome.editorStatusMessage = `已${label} ${EditorPageQuery.selectedCount(bridge.getSession())} 个图层`;
  }

  toggleVisibility(bridge: EditorLayerPageBridge, layerId: string): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) {
      bridge.chrome.editorStatusMessage = `图层已锁定，无法修改显隐：${EditorPageQuery.layerName(session, layerId)}`;
      return;
    }
    bridge.updateSession(EditorSessionService.updateLayerVisibility(session, layerId));
    bridge.chrome.editorStatusMessage = `图层显隐已更新：${EditorPageQuery.layerName(bridge.getSession(), layerId)}`;
  }

  setOpacity(bridge: EditorLayerPageBridge, layerId: string, value: number): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) {
      bridge.chrome.editorStatusMessage = `图层已锁定，无法修改透明度：${EditorPageQuery.layerName(session, layerId)}`;
      return;
    }
    bridge.updateSession(EditorSessionService.setLayerOpacity(session, layerId, value / 100), false);
    bridge.chrome.editorStatusMessage = `图层透明度：${Math.round(value)}%`;
  }

  toggleLock(bridge: EditorLayerPageBridge, layerId: string): void {
    bridge.updateSession(EditorSessionService.toggleLayerLock(bridge.getSession(), layerId));
    bridge.chrome.editorStatusMessage = `图层锁定状态已切换：${EditorPageQuery.layerName(bridge.getSession(), layerId)}`;
  }

  cycleBlendMode(bridge: EditorLayerPageBridge, layerId: string): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) {
      bridge.chrome.editorStatusMessage = `图层已锁定，无法切换混合模式：${EditorPageQuery.layerName(session, layerId)}`;
      return;
    }
    bridge.updateSession(EditorSessionService.cycleLayerBlendMode(session, layerId));
    const current = EditorPageQuery.layer(bridge.getSession(), layerId);
    bridge.chrome.editorStatusMessage = `图层混合模式已切换：${EditorPageQuery.layerName(bridge.getSession(), layerId)} -> ${
      current === undefined ? '--' : current.blendMode}`;
  }

  enterRename(bridge: EditorLayerPageBridge): void {
    const session = bridge.getSession();
    const layerName = EditorPageQuery.layerName(session, session.selectedLayerId);
    if (layerName === '未选中图层') {
      bridge.chrome.editorStatusMessage = '请先在图层列表选中一个图层';
      return;
    }
    bridge.state.layerNameDraft = layerName;
    bridge.state.isEditingLayerName = true;
  }

  applyRename(bridge: EditorLayerPageBridge): void {
    if (!bridge.state.isEditingLayerName) return;
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (layerId === '') {
      bridge.chrome.editorStatusMessage = '请先在图层列表选中一个图层';
      bridge.state.isEditingLayerName = false;
      bridge.state.layerNameDraft = '';
      return;
    }
    if (EditorPageQuery.layerLocked(session, layerId)) {
      bridge.chrome.editorStatusMessage = '图层或其父组已锁定，无法重命名';
      return;
    }
    const nextSession = EditorSessionService.renameLayer(session, layerId, bridge.state.layerNameDraft);
    if (nextSession === session) {
      bridge.chrome.editorStatusMessage = '图层名称未变化';
      bridge.state.isEditingLayerName = false;
      bridge.state.layerNameDraft = EditorPageQuery.layerName(session, layerId);
      return;
    }
    bridge.updateSession(nextSession);
    bridge.state.isEditingLayerName = false;
    bridge.chrome.editorStatusMessage = `图层名称已更新：${EditorPageQuery.layerName(bridge.getSession(), layerId)}`;
  }

  cancelRename(bridge: EditorLayerPageBridge): void {
    bridge.syncDraft(bridge.getSession());
  }

  duplicate(bridge: EditorLayerPageBridge, layerId: string): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) {
      bridge.chrome.editorStatusMessage = '图层或其父组已锁定，无法复制';
      return;
    }
    if (!bridge.gateAddLayer()) return;
    const nextSession = EditorSessionService.duplicateLayer(session, layerId);
    if (nextSession === session) {
      bridge.chrome.editorStatusMessage = '复制图层失败：当前图层不存在';
      return;
    }
    bridge.updateSession(nextSession);
    bridge.syncDraft(nextSession);
    bridge.chrome.editorStatusMessage = `已复制图层：${EditorPageQuery.layerName(bridge.getSession(), nextSession.selectedLayerId)}`;
  }

  private selectedParentContext(session: EditorSession): string | undefined {
    const selected = EditorPageQuery.layer(session, session.selectedLayerId);
    if (selected === undefined) return undefined;
    return selected.type === GROUP_LAYER_TYPE ? selected.id : selected.parentGroupId;
  }

  createGroup(bridge: EditorLayerPageBridge): void {
    if (!bridge.gateAddLayer()) return;
    try {
      const session = bridge.getSession();
      const nextSession = EditorSessionService.addLayerGroup(session, '图层组', this.selectedParentContext(session));
      bridge.updateSession(nextSession);
      bridge.syncDraft(nextSession);
      bridge.chrome.editorStatusMessage = '已创建图层组；将图层向右滑可移入上方组';
    } catch (error) {
      bridge.chrome.editorStatusMessage = (error as Error).message;
    }
  }

  createAdjustmentLayer(bridge: EditorLayerPageBridge): void {
    if (!bridge.gateAdvancedAdjustment() || !bridge.gateAddLayer()) return;
    try {
      const session = bridge.getSession();
      const nextSession = EditorSessionService.addAdjustmentLayer(
        session, undefined, '调整图层', this.selectedParentContext(session)
      );
      bridge.updateSession(nextSession);
      bridge.syncDraft(nextSession);
      bridge.chrome.editorAdjustSection = 'tone';
      bridge.selectPanel('检查器');
      bridge.chrome.editorStatusMessage = '已创建非破坏调整图层；参数会作用于同组下方内容';
    } catch (error) {
      bridge.chrome.editorStatusMessage = (error as Error).message;
    }
  }

  toggleGroupCollapsed(bridge: EditorLayerPageBridge, layerId: string): void {
    const session = bridge.getSession();
    const nextSession = EditorSessionService.toggleLayerGroupCollapsed(session, layerId);
    if (nextSession !== session) bridge.updateSession(nextSession, false);
  }

  private nearestGroupAbove(bridge: EditorLayerPageBridge, layerId: string): EditorLayer | undefined {
    const items = bridge.displayItems();
    let sourceIndex = -1;
    for (let index = 0; index < items.length; index += 1) {
      if (items[index].layer.id === layerId) {
        sourceIndex = index;
        break;
      }
    }
    for (let index = sourceIndex - 1; index >= 0; index -= 1) {
      const candidate = items[index].layer;
      if (candidate.type === GROUP_LAYER_TYPE && candidate.id !== layerId) return candidate;
    }
    return undefined;
  }

  private moveIntoNearestGroup(bridge: EditorLayerPageBridge, layer: EditorLayer): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layer.id)) {
      bridge.chrome.editorStatusMessage = '请先解锁图层及其父组再调整层级';
      return;
    }
    const target = this.nearestGroupAbove(bridge, layer.id);
    if (target === undefined) {
      bridge.chrome.editorStatusMessage = '上方没有可用图层组；请先新建或展开图层组';
      return;
    }
    try {
      const nextSession = EditorSessionService.setLayerParentGroup(session, layer.id, target.id);
      if (nextSession !== session) {
        bridge.updateSession(nextSession);
        bridge.chrome.editorStatusMessage = `已移入“${target.name}”`;
      }
    } catch (error) {
      bridge.chrome.editorStatusMessage = (error as Error).message;
    }
  }

  private removeFromGroup(bridge: EditorLayerPageBridge, layer: EditorLayer): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layer.id) || layer.parentGroupId === undefined) return;
    const nextSession = EditorSessionService.removeLayerFromGroup(session, layer.id);
    if (nextSession !== session) {
      bridge.updateSession(nextSession);
      bridge.chrome.editorStatusMessage = `已将“${layer.name}”移回顶层`;
    }
  }

  delete(bridge: EditorLayerPageBridge, layerId: string): void {
    const session = bridge.getSession();
    const layerName = EditorPageQuery.layerName(session, layerId);
    if (EditorPageQuery.layerLocked(session, layerId)) {
      bridge.chrome.editorStatusMessage = `删除失败：${layerName} 或其父组已锁定`;
      return;
    }
    const nextSession = EditorSessionService.deleteLayer(session, layerId);
    if (nextSession === session) {
      bridge.chrome.editorStatusMessage = `删除失败：${layerName} 被锁定或为唯一图层`;
      return;
    }
    bridge.removePreview(layerId);
    bridge.updateSession(nextSession);
    bridge.syncDraft(nextSession);
    bridge.chrome.editorStatusMessage = `已删除图层：${layerName}`;
  }

  /** 纵向拖动排序；右滑入组，组内左滑移出，顶层左滑露出删除动作。 */
  finishRowPan(bridge: EditorLayerPageBridge, layer: EditorLayer, offsetX: number, offsetY: number): boolean {
    const session = bridge.getSession();
    if (Math.abs(offsetY) > Math.abs(offsetX) && Math.abs(offsetY) > 30) {
      if (EditorPageQuery.layerLocked(session, layer.id)) {
        bridge.chrome.editorStatusMessage = '锁定图层或锁定组内图层不能调整顺序';
        return false;
      }
      const reordered = offsetY < 0
        ? EditorSessionService.moveLayerUp(session, layer.id)
        : EditorSessionService.moveLayerDown(session, layer.id);
      if (reordered !== session) {
        bridge.updateSession(reordered);
        bridge.chrome.editorStatusMessage = `已调整图层顺序：${layer.name}`;
      }
      return false;
    }
    if (offsetX > 42) {
      this.moveIntoNearestGroup(bridge, layer);
      return false;
    }
    if (offsetX < -42 && layer.parentGroupId !== undefined) {
      this.removeFromGroup(bridge, layer);
      return false;
    }
    const canDelete = !EditorPageQuery.layerLocked(session, layer.id) && session.document.layers.length > 1;
    if (offsetX < -36 && canDelete) return true;
    if (offsetX < -36) {
      bridge.chrome.editorStatusMessage = EditorPageQuery.layerLocked(session, layer.id)
        ? '锁定图层或锁定组内图层不能删除' : '项目至少需要保留一个图层';
    }
    return false;
  }

  setPosition(bridge: EditorLayerPageBridge, layerId: string, x: number, y: number): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) return;
    bridge.updateSession(EditorSessionService.setLayerPosition(session, layerId, x, y), false);
    bridge.chrome.editorStatusMessage = `位置：${Math.round(x)}, ${Math.round(y)}`;
  }

  setScale(bridge: EditorLayerPageBridge, layerId: string, percent: number): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) return;
    bridge.updateSession(EditorSessionService.setLayerScale(session, layerId, percent / 100), false);
    bridge.chrome.editorStatusMessage = `缩放：${Math.round(percent)}%`;
  }

  setRotation(bridge: EditorLayerPageBridge, layerId: string, rotation: number): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) return;
    bridge.updateSession(EditorSessionService.setLayerRotation(session, layerId, rotation), false);
    bridge.chrome.editorStatusMessage = `旋转：${Math.round(rotation)}°`;
  }

  setBrightness(bridge: EditorLayerPageBridge, layerId: string, brightness: number): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) return;
    bridge.updateSession(EditorSessionService.setLayerBrightness(session, layerId, brightness), false);
    bridge.chrome.editorStatusMessage = `亮度：${Math.round(brightness)}`;
  }

  setExposure(bridge: EditorLayerPageBridge, layerId: string, exposure: number): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) return;
    bridge.updateSession(EditorSessionService.setLayerExposure(session, layerId, exposure), false);
    bridge.chrome.editorStatusMessage = `曝光：${exposure.toFixed(1)} EV`;
  }

  setTemperature(bridge: EditorLayerPageBridge, layerId: string, temperature: number): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) return;
    bridge.updateSession(EditorSessionService.setLayerTemperature(session, layerId, temperature), false);
    bridge.chrome.editorStatusMessage = `色温：${Math.round(temperature)}`;
  }

  setTint(bridge: EditorLayerPageBridge, layerId: string, tint: number): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) return;
    bridge.updateSession(EditorSessionService.setLayerTint(session, layerId, tint), false);
    bridge.chrome.editorStatusMessage = `色调：${Math.round(tint)}`;
  }

  setContrast(bridge: EditorLayerPageBridge, layerId: string, contrast: number): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) return;
    bridge.updateSession(EditorSessionService.setLayerContrast(session, layerId, contrast), false);
    bridge.chrome.editorStatusMessage = `对比度：${Math.round(contrast)}`;
  }

  setSaturation(bridge: EditorLayerPageBridge, layerId: string, saturation: number): void {
    const session = bridge.getSession();
    if (EditorPageQuery.layerLocked(session, layerId)) return;
    bridge.updateSession(EditorSessionService.setLayerSaturation(session, layerId, saturation), false);
    bridge.chrome.editorStatusMessage = `饱和度：${Math.round(saturation)}`;
  }
}
