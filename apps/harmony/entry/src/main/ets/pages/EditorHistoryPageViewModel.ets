import { EditorLayer, EditorSession } from '../models/EditorSession';
import { EditorHistoryPresentationItem } from '../models/EditorHistoryPresentation';

interface HistoryNamedValue {
  label: string;
  value: number;
}

/** 把不可变会话快照投影为可读历史节点；历史恢复仍由 EditorHistoryController 负责。 */
export class EditorHistoryPageViewModel {
  static items(snapshots: EditorSession[], cursor: number): EditorHistoryPresentationItem[] {
    const result: EditorHistoryPresentationItem[] = [];
    for (let index = 0; index < snapshots.length; index += 1) {
      const description = EditorHistoryPageViewModel.describe(
        index > 0 ? snapshots[index - 1] : undefined, snapshots[index], index
      );
      result.push({
        index,
        title: description.title,
        detail: description.detail,
        selected: index === cursor,
        future: index > cursor
      });
    }
    return result;
  }

  private static describe(previous: EditorSession | undefined, current: EditorSession,
    index: number): EditorHistoryPresentationItem {
    if (previous === undefined) {
      return EditorHistoryPageViewModel.item(index, '初始状态',
        `${current.document.width} × ${current.document.height}`);
    }
    const before = EditorHistoryPageViewModel.selectedLayer(previous);
    const after = EditorHistoryPageViewModel.selectedLayer(current);
    if (previous.document.width !== current.document.width ||
      previous.document.height !== current.document.height ||
      EditorHistoryPageViewModel.geometrySignature(before) !==
        EditorHistoryPageViewModel.geometrySignature(after)) {
      return EditorHistoryPageViewModel.item(index, '裁切与旋转',
        `${current.document.width} × ${current.document.height}`);
    }
    if (previous.document.layers.length !== current.document.layers.length) {
      return EditorHistoryPageViewModel.item(index, '图层变更', `${current.document.layers.length} 个图层`);
    }
    const beforeValues = EditorHistoryPageViewModel.adjustmentValues(before);
    const afterValues = EditorHistoryPageViewModel.adjustmentValues(after);
    const changed: string[] = [];
    let valueDetail = '';
    for (let valueIndex = 0; valueIndex < afterValues.length; valueIndex += 1) {
      if (beforeValues[valueIndex].value !== afterValues[valueIndex].value) {
        changed.push(afterValues[valueIndex].label);
        valueDetail = `${EditorHistoryPageViewModel.format(beforeValues[valueIndex].value)} → ` +
          `${EditorHistoryPageViewModel.format(afterValues[valueIndex].value)}`;
      }
    }
    if (changed.length === 1) {
      return EditorHistoryPageViewModel.item(index, `调整：${changed[0]}`, valueDetail);
    }
    if (changed.length > 1) {
      return EditorHistoryPageViewModel.item(index, '调整多个参数', changed.slice(0, 3).join('、'));
    }
    return EditorHistoryPageViewModel.item(index, `编辑步骤 ${index + 1}`, after?.name ?? '文档状态');
  }

  private static item(index: number, title: string, detail: string): EditorHistoryPresentationItem {
    return { index, title, detail, selected: false, future: false };
  }

  private static selectedLayer(session: EditorSession): EditorLayer | undefined {
    for (let index = 0; index < session.document.layers.length; index += 1) {
      if (session.document.layers[index].id === session.selectedLayerId) return session.document.layers[index];
    }
    return session.document.layers.length === 0 ? undefined : session.document.layers[0];
  }

  private static geometrySignature(layer: EditorLayer | undefined): string {
    if (layer === undefined || layer.geometry === undefined) return '';
    return JSON.stringify(layer.geometry);
  }

  private static adjustmentValues(layer: EditorLayer | undefined): HistoryNamedValue[] {
    const adjustments = layer?.adjustments;
    return [
      { label: '曝光', value: adjustments?.exposure ?? layer?.exposure ?? 0 },
      { label: '亮度', value: layer?.brightness ?? 0 },
      { label: '对比度', value: adjustments?.contrast ?? layer?.contrast ?? 0 },
      { label: '高光', value: adjustments?.highlights ?? 0 },
      { label: '阴影', value: adjustments?.shadows ?? 0 },
      { label: '白色色阶', value: adjustments?.whites ?? 0 },
      { label: '黑色色阶', value: adjustments?.blacks ?? 0 },
      { label: '色温', value: adjustments?.temperature ?? layer?.temperature ?? 0 },
      { label: '色调', value: adjustments?.tint ?? layer?.tint ?? 0 },
      { label: '自然饱和度', value: adjustments?.vibrance ?? 0 },
      { label: '饱和度', value: adjustments?.saturation ?? layer?.saturation ?? 0 },
      { label: '纹理', value: adjustments?.texture ?? 0 },
      { label: '清晰度', value: adjustments?.clarity ?? 0 },
      { label: '去雾', value: adjustments?.dehaze ?? 0 },
      { label: '锐化', value: adjustments?.sharpening ?? 0 },
      { label: '降噪', value: adjustments?.noiseReduction ?? 0 }
    ];
  }

  private static format(value: number): string {
    if (Math.abs(value) < 0.0001) return '0';
    return value > 0 ? `+${value.toFixed(1)}` : value.toFixed(1);
  }
}
