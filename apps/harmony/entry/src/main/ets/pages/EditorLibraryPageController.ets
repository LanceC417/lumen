import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { CubeLutDescriptor, LayerLutSettings } from '../models/CubeLut';
import { EditorSession } from '../models/EditorSession';
import {
  LayerParameterSyncOptions,
  LayerParameterSyncSelection,
  LayerParameterSyncTarget
} from '../models/LayerParameterSyncContracts';
import { AdjustmentPresetRepositoryService } from '../services/editor/AdjustmentPresetRepositoryService';
import { CubeLutRepositoryService } from '../services/editor/CubeLutRepositoryService';
import { LayerParameterSyncService, LayerParameterSyncSkippedTarget } from '../services/editor/LayerParameterSyncService';
import { EditorSessionService } from '../services/editor/EditorSessionService';
import { GROUP_LAYER_TYPE } from '../services/editor/LayerStructureMath';
import { ImportService } from '../services/import/ImportService';
import { EditorChromePageState } from './IndexPageState';
import { EditorPageQuery } from './EditorPageQuery';

export interface EditorLibraryPageBridge {
  state: EditorChromePageState;
  getContext: () => common.Context | undefined;
  getSession: () => EditorSession;
  gateAdvancedAdjustment: () => boolean;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  requestPreview: (delay?: number) => void;
  removePreview: (layerId: string) => void;
}

/** 调整预设、3D LUT 与同组参数同步的页面级应用控制器。 */
export class EditorLibraryPageController {
  selectedLut(bridge: EditorLibraryPageBridge): LayerLutSettings | undefined {
    const session = bridge.getSession();
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    return layer === undefined || layer.lut === undefined ? undefined : layer.lut as LayerLutSettings;
  }

  openPresets(bridge: EditorLibraryPageBridge): void {
    if (!bridge.gateAdvancedAdjustment()) return;
    const context = bridge.getContext();
    if (context === undefined) {
      bridge.state.editorStatusMessage = '无法访问本地预设目录';
      return;
    }
    bridge.state.adjustmentPresets = AdjustmentPresetRepositoryService.list(context);
    bridge.state.adjustmentPresetName = '';
    bridge.state.adjustmentPresetMessage = '';
    bridge.state.showAdjustmentPresetDialog = true;
  }

  savePreset(bridge: EditorLibraryPageBridge): void {
    const context = bridge.getContext();
    const session = bridge.getSession();
    if (context === undefined || session.selectedLayerId === '') {
      bridge.state.adjustmentPresetMessage = '请先选择要保存参数的图层';
      return;
    }
    try {
      const saved = AdjustmentPresetRepositoryService.save(
        context,
        bridge.state.adjustmentPresetName,
        EditorSessionService.getLayerAdjustments(session, session.selectedLayerId)
      );
      bridge.state.adjustmentPresets = AdjustmentPresetRepositoryService.list(context);
      bridge.state.adjustmentPresetName = '';
      bridge.state.adjustmentPresetMessage = `已保存“${saved.name}”`;
    } catch (error) {
      bridge.state.adjustmentPresetMessage = (error as Error).message;
    }
  }

  applyPreset(bridge: EditorLibraryPageBridge, presetId: string): void {
    const context = bridge.getContext();
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (context === undefined || layerId === '' || EditorPageQuery.layerLocked(session, layerId)) {
      bridge.state.adjustmentPresetMessage = '当前图层不可应用预设';
      return;
    }
    const preset = AdjustmentPresetRepositoryService.find(context, presetId);
    if (preset === undefined) {
      bridge.state.adjustmentPresetMessage = '预设不存在或已经删除';
      return;
    }
    bridge.updateSession(EditorSessionService.setLayerAdjustments(session, layerId, preset.adjustments));
    bridge.state.editorAdjustmentUiNonce += 1;
    bridge.requestPreview(0);
    bridge.state.adjustmentPresetMessage = `已应用“${preset.name}”`;
    bridge.state.editorStatusMessage = bridge.state.adjustmentPresetMessage;
  }

  deletePreset(bridge: EditorLibraryPageBridge, presetId: string): void {
    const context = bridge.getContext();
    if (context === undefined) return;
    try {
      AdjustmentPresetRepositoryService.delete(context, presetId);
      bridge.state.adjustmentPresets = AdjustmentPresetRepositoryService.list(context);
      bridge.state.adjustmentPresetMessage = '预设已删除';
    } catch (error) {
      bridge.state.adjustmentPresetMessage = (error as Error).message;
    }
  }

  async importPreset(bridge: EditorLibraryPageBridge): Promise<void> {
    const context = bridge.getContext();
    if (context === undefined || bridge.state.adjustmentPresetBusy) return;
    bridge.state.adjustmentPresetBusy = true;
    try {
      const uri = await ImportService.pickAdjustmentPresetSource(context);
      if (uri === undefined) {
        bridge.state.adjustmentPresetMessage = '已取消导入';
        return;
      }
      const preset = AdjustmentPresetRepositoryService.importFromUri(context, uri);
      bridge.state.adjustmentPresets = AdjustmentPresetRepositoryService.list(context);
      bridge.state.adjustmentPresetMessage = `已导入“${preset.name}”`;
    } catch (error) {
      bridge.state.adjustmentPresetMessage = (error as Error).message;
    } finally {
      bridge.state.adjustmentPresetBusy = false;
    }
  }

  async exportPreset(bridge: EditorLibraryPageBridge, presetId: string): Promise<void> {
    const context = bridge.getContext();
    if (context === undefined || bridge.state.adjustmentPresetBusy) return;
    const preset = AdjustmentPresetRepositoryService.find(context, presetId);
    if (preset === undefined) {
      bridge.state.adjustmentPresetMessage = '预设不存在或已经删除';
      return;
    }
    bridge.state.adjustmentPresetBusy = true;
    try {
      const destination = await ImportService.pickAdjustmentPresetDestination(context, preset.name);
      if (destination === undefined) {
        bridge.state.adjustmentPresetMessage = '已取消导出';
        return;
      }
      AdjustmentPresetRepositoryService.exportToUri(context, presetId, destination);
      bridge.state.adjustmentPresetMessage = `已导出“${preset.name}”`;
    } catch (error) {
      bridge.state.adjustmentPresetMessage = (error as Error).message;
    } finally {
      bridge.state.adjustmentPresetBusy = false;
    }
  }

  openLutLibrary(bridge: EditorLibraryPageBridge): void {
    if (!bridge.gateAdvancedAdjustment()) return;
    const context = bridge.getContext();
    if (context === undefined || bridge.getSession().selectedLayerId === '') {
      bridge.state.editorStatusMessage = '请先选择要应用 LUT 的图层';
      return;
    }
    bridge.state.cubeLuts = CubeLutRepositoryService.list(context);
    bridge.state.lutMessage = '';
    bridge.state.showLutDialog = true;
  }

  private sourceFileName(uri: string): string {
    const normalized = uri.split('?')[0];
    const slash = Math.max(normalized.lastIndexOf('/'), normalized.lastIndexOf('\\'));
    const encoded = slash >= 0 ? normalized.substring(slash + 1) : normalized;
    try {
      return decodeURIComponent(encoded);
    } catch (_error) {
      return encoded;
    }
  }

  async importCubeLut(bridge: EditorLibraryPageBridge): Promise<void> {
    const context = bridge.getContext();
    if (context === undefined || bridge.state.lutBusy) return;
    bridge.state.lutBusy = true;
    bridge.state.lutMessage = '正在读取并校验 3D LUT';
    try {
      const options = new picker.DocumentSelectOptions();
      options.fileSuffixFilters = ['3D LUT|cube'];
      options.maxSelectNumber = 1;
      const result = await new picker.DocumentViewPicker(context).select(options);
      if (result.length === 0) {
        bridge.state.lutMessage = '已取消导入';
        return;
      }
      const imported = CubeLutRepositoryService.importFromUri(
        context,
        result[0],
        this.sourceFileName(result[0]),
        ''
      );
      bridge.state.cubeLuts = CubeLutRepositoryService.list(context);
      this.applyCubeLut(bridge, imported.descriptor);
      bridge.state.lutMessage = imported.reusedExisting
        ? `“${imported.descriptor.name}”已在本地，已直接应用`
        : `已导入并应用“${imported.descriptor.name}”`;
    } catch (error) {
      bridge.state.lutMessage = (error as Error).message;
    } finally {
      bridge.state.lutBusy = false;
    }
  }

  applyCubeLut(bridge: EditorLibraryPageBridge, descriptor: CubeLutDescriptor): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (layerId === '' || EditorPageQuery.layerLocked(session, layerId)) {
      bridge.state.lutMessage = '当前图层已锁定或不可应用 LUT';
      return;
    }
    try {
      const settings = CubeLutRepositoryService.toLayerSettings(descriptor, 1);
      const next = EditorSessionService.setLayerLut(session, layerId, settings);
      if (next !== session) {
        bridge.updateSession(next);
        bridge.requestPreview(0);
      }
      bridge.state.lutMessage = `已应用“${descriptor.name}”`;
      bridge.state.editorStatusMessage = bridge.state.lutMessage;
    } catch (error) {
      bridge.state.lutMessage = (error as Error).message;
    }
  }

  clearSelectedLut(bridge: EditorLibraryPageBridge): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (layerId === '' || EditorPageQuery.layerLocked(session, layerId)) return;
    const next = EditorSessionService.setLayerLut(session, layerId, undefined);
    if (next !== session) {
      bridge.updateSession(next);
      bridge.requestPreview(0);
      bridge.state.editorStatusMessage = '已移除图层 LUT';
    }
  }

  setLutStrength(bridge: EditorLibraryPageBridge, value: number): void {
    const session = bridge.getSession();
    const layerId = session.selectedLayerId;
    if (layerId === '' || EditorPageQuery.layerLocked(session, layerId)) return;
    bridge.updateSession(EditorSessionService.setLayerLutStrength(session, layerId, value / 100), false);
    bridge.state.editorStatusMessage = `LUT 强度：${Math.round(value)}%`;
  }

  /** 只有同组内确有另一张未锁定照片时才展示同步入口，单图项目不暴露无效功能。 */
  canSynchronizeParameters(bridge: EditorLibraryPageBridge): boolean {
    const session = bridge.getSession();
    const source = EditorPageQuery.layer(session, session.selectedLayerId);
    if (source === undefined || source.type === GROUP_LAYER_TYPE) return false;
    const ids = LayerParameterSyncService.siblingTargetIds(session, source.id);
    for (let index = 0; index < ids.length; index += 1) {
      const target = EditorPageQuery.layer(session, ids[index]);
      if (target !== undefined && !target.locked) return true;
    }
    return false;
  }

  openParameterSync(bridge: EditorLibraryPageBridge): void {
    if (!bridge.gateAdvancedAdjustment()) return;
    const session = bridge.getSession();
    const layer = EditorPageQuery.layer(session, session.selectedLayerId);
    if (layer === undefined || layer.type === GROUP_LAYER_TYPE) {
      bridge.state.editorStatusMessage = '请选择组内照片或调整图层作为同步源';
      return;
    }
    if (!this.canSynchronizeParameters(bridge)) {
      bridge.state.editorStatusMessage = '参数同步仅在同一图层组包含多张可编辑照片时提供';
      return;
    }
    bridge.state.parameterSyncSelection = LayerParameterSyncService.selectionForSession(session);
    bridge.state.parameterSyncTargetLayerIds = [];
    const targetIds = LayerParameterSyncService.siblingTargetIds(session, session.selectedLayerId);
    for (let index = 0; index < targetIds.length; index += 1) {
      const target = EditorPageQuery.layer(session, targetIds[index]);
      if (target !== undefined && !target.locked) bridge.state.parameterSyncTargetLayerIds.push(target.id);
    }
    bridge.state.parameterSyncMessage = '';
    bridge.state.showParameterSyncDialog = true;
  }

  parameterSyncTargets(bridge: EditorLibraryPageBridge): LayerParameterSyncTarget[] {
    const session = bridge.getSession();
    const ids = LayerParameterSyncService.siblingTargetIds(session, session.selectedLayerId);
    const selectedIds = bridge.state.parameterSyncTargetLayerIds === undefined
      ? ids : bridge.state.parameterSyncTargetLayerIds;
    const result: LayerParameterSyncTarget[] = [];
    for (let index = 0; index < ids.length; index += 1) {
      const layer = EditorPageQuery.layer(session, ids[index]);
      if (layer === undefined) continue;
      result.push({
        layerId: layer.id,
        name: layer.name,
        selected: selectedIds.indexOf(layer.id) >= 0,
        locked: layer.locked
      });
    }
    return result;
  }

  toggleParameterSyncTarget(bridge: EditorLibraryPageBridge, layerId: string): void {
    const target = EditorPageQuery.layer(bridge.getSession(), layerId);
    if (target === undefined || target.locked) return;
    const next = bridge.state.parameterSyncTargetLayerIds === undefined
      ? LayerParameterSyncService.siblingTargetIds(bridge.getSession(), bridge.getSession().selectedLayerId)
      : bridge.state.parameterSyncTargetLayerIds.slice();
    const index = next.indexOf(layerId);
    if (index >= 0) next.splice(index, 1);
    else next.push(layerId);
    bridge.state.parameterSyncTargetLayerIds = next;
    bridge.state.parameterSyncMessage = '';
  }

  toggleParameterSyncCategory(bridge: EditorLibraryPageBridge, name: string): void {
    const current = bridge.state.parameterSyncSelection;
    const next: LayerParameterSyncSelection = {
      exposure: current.exposure,
      whiteBalance: current.whiteBalance,
      tone: current.tone,
      color: current.color,
      toneCurve: current.toneCurve,
      hsl: current.hsl,
      landscapeDetail: current.landscapeDetail,
      lut: current.lut,
      lens: current.lens,
      perspective: current.perspective,
      crop: current.crop,
      localAdjustments: current.localAdjustments
    };
    if (name === 'exposure') next.exposure = !next.exposure;
    else if (name === 'whiteBalance') next.whiteBalance = !next.whiteBalance;
    else if (name === 'tone') next.tone = !next.tone;
    else if (name === 'color') next.color = !next.color;
    else if (name === 'toneCurve') next.toneCurve = !next.toneCurve;
    else if (name === 'hsl') next.hsl = !next.hsl;
    else if (name === 'landscapeDetail') next.landscapeDetail = !next.landscapeDetail;
    else if (name === 'lut') next.lut = !next.lut;
    else if (name === 'lens') next.lens = !next.lens;
    else if (name === 'perspective') next.perspective = !next.perspective;
    else if (name === 'crop') next.crop = !next.crop;
    else if (name === 'localAdjustments') next.localAdjustments = !next.localAdjustments;
    bridge.state.parameterSyncSelection = next;
  }

  applyParameterSync(bridge: EditorLibraryPageBridge): void {
    try {
      const selection = bridge.state.parameterSyncSelection;
      const options: LayerParameterSyncOptions = {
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
      const session = bridge.getSession();
      const targetLayerIds = bridge.state.parameterSyncTargetLayerIds === undefined
        ? LayerParameterSyncService.siblingTargetIds(session, session.selectedLayerId)
        : bridge.state.parameterSyncTargetLayerIds;
      if (targetLayerIds.length === 0) {
        bridge.state.parameterSyncMessage = '请至少选择一张目标照片';
        return;
      }
      const result = LayerParameterSyncService.synchronizeSameGroup(
        session,
        session.selectedLayerId,
        targetLayerIds,
        options
      );
      if (result.session !== session) {
        for (let index = 0; index < result.appliedLayerIds.length; index += 1) {
          bridge.removePreview(result.appliedLayerIds[index]);
        }
        bridge.updateSession(result.session);
        bridge.requestPreview(0);
      }
      bridge.state.parameterSyncMessage = result.appliedLayerIds.length === 0
        ? '所选照片没有需要更新的参数'
        : `已同步到 ${result.appliedLayerIds.length} 张照片`;
      if (result.skippedTargets.length > 0) {
        bridge.state.parameterSyncMessage += `，跳过 ${result.skippedTargets.length} 个`;
        const versionSkip = result.skippedTargets.find((item: LayerParameterSyncSkippedTarget): boolean =>
          item.reason.includes('引擎版本不同'));
        const reason = versionSkip === undefined ? result.skippedTargets[0].reason : versionSkip.reason;
        bridge.state.parameterSyncMessage += `：${reason}`;
      }
      bridge.state.editorStatusMessage = bridge.state.parameterSyncMessage;
    } catch (error) {
      bridge.state.parameterSyncMessage = (error as Error).message;
    }
  }
}
