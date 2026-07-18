import { EditorLayer, EditorSession } from '../models/EditorSession';
import { editorBlendModeLabel } from '../services/editor/EditorCanvasPresentationMath';
import {
  ADJUSTMENT_LAYER_TYPE,
  buildLayerDisplayEntries,
  countDirectLayerChildren,
  GROUP_LAYER_TYPE,
  layerDisplayDepth
} from '../services/editor/LayerStructureMath';
import { LayerDisplayItem } from './IndexPageContracts';

/** 图层树的只读展示投影，禁止在此执行会话写入。 */
export class EditorLayerPageViewModel {
  static displayItems(session: EditorSession): LayerDisplayItem[] {
    const entries = buildLayerDisplayEntries(session.document.layers);
    const result: LayerDisplayItem[] = [];
    for (let index = 0; index < entries.length; index += 1) {
      result.push({
        layer: session.document.layers[entries[index].layerIndex],
        depth: entries[index].depth
      });
    }
    return result;
  }

  static displayLayers(session: EditorSession): EditorLayer[] {
    const items = EditorLayerPageViewModel.displayItems(session);
    const layers: EditorLayer[] = [];
    for (let index = 0; index < items.length; index += 1) layers.push(items[index].layer);
    return layers;
  }

  static depth(session: EditorSession, layerId: string): number {
    return layerDisplayDepth(session.document.layers, layerId);
  }

  static childCount(session: EditorSession, layerId: string): number {
    return countDirectLayerChildren(session.document.layers, layerId);
  }

  static summary(session: EditorSession, layer: EditorLayer): string {
    if (layer.type === GROUP_LAYER_TYPE) {
      return `${EditorLayerPageViewModel.childCount(session, layer.id)} 项 · ${Math.round(layer.opacity * 100)}%`;
    }
    if (layer.type === ADJUSTMENT_LAYER_TYPE) {
      return `作用于下方 · ${Math.round(layer.opacity * 100)}%`;
    }
    return `${layer.clipToBelow === true ? '剪贴 · ' : ''}${Math.round(layer.opacity * 100)}% · ${
      editorBlendModeLabel(layer.blendMode)}`;
  }
}
