import { common } from '@kit.AbilityKit';
import {
  EditorLayer,
  EditorSession,
  ShapeLayerSource,
  TextLayerSource
} from '../../models/EditorSession';
import {
  RasterAssetResult,
  RasterLayerService,
  ShapeRasterSpec,
  TextRasterSpec
} from '../render/RasterLayerService';
import { EditorSessionService } from './EditorSessionService';

/**
 * 通用编辑图层入口。
 *
 * Promise 只有在透明 PNG 已经成功写入本地素材库后才返回新会话；栅格化失败时不会
 * 添加“看起来成功”的空壳图层。更新会创建新文件而不覆盖旧 URI，以保护复制图层。
 */
export class GeneralLayerService {
  static async createTextLayer(context: common.Context, session: EditorSession,
    spec: TextRasterSpec): Promise<EditorSession> {
    const asset = await RasterLayerService.rasterizeText(context, spec);
    return EditorSessionService.addTextLayer(session, GeneralLayerService.toTextSource(asset, spec));
  }

  static async updateTextLayer(context: common.Context, session: EditorSession, layerId: string,
    spec: TextRasterSpec): Promise<EditorSession> {
    GeneralLayerService.assertEditableLayer(session, layerId, '文字');
    const asset = await RasterLayerService.rasterizeText(context, spec);
    return EditorSessionService.updateTextLayer(session, layerId, GeneralLayerService.toTextSource(asset, spec));
  }

  static async createShapeLayer(context: common.Context, session: EditorSession,
    spec: ShapeRasterSpec): Promise<EditorSession> {
    const asset = await RasterLayerService.rasterizeShape(context, spec);
    return EditorSessionService.addShapeLayer(session, GeneralLayerService.toShapeSource(asset, spec));
  }

  static async updateShapeLayer(context: common.Context, session: EditorSession, layerId: string,
    spec: ShapeRasterSpec): Promise<EditorSession> {
    GeneralLayerService.assertEditableLayer(session, layerId, '形状');
    const asset = await RasterLayerService.rasterizeShape(context, spec);
    return EditorSessionService.updateShapeLayer(session, layerId, GeneralLayerService.toShapeSource(asset, spec));
  }

  private static toTextSource(asset: RasterAssetResult, spec: TextRasterSpec): TextLayerSource {
    return {
      assetUri: asset.assetUri,
      width: asset.width,
      height: asset.height,
      content: spec.content,
      fontSize: spec.fontSize,
      color: spec.color,
      fontFamily: spec.fontFamily,
      fontUri: spec.fontUri,
      fontSource: spec.fontSource,
      fontWeight: spec.fontWeight,
      alignment: spec.alignment,
      letterSpacing: spec.letterSpacing,
      lineHeight: spec.lineHeight,
      shadowEnabled: spec.shadowEnabled,
      shadowColor: spec.shadowColor,
      shadowBlur: spec.shadowBlur,
      shadowOffsetX: spec.shadowOffsetX,
      shadowOffsetY: spec.shadowOffsetY
    };
  }

  private static toShapeSource(asset: RasterAssetResult, spec: ShapeRasterSpec): ShapeLayerSource {
    return {
      assetUri: asset.assetUri,
      width: asset.width,
      height: asset.height,
      shapeType: spec.shapeType,
      fillColor: spec.fillColor,
      strokeColor: spec.strokeColor,
      strokeWidth: spec.strokeWidth
    };
  }

  private static assertEditableLayer(session: EditorSession, layerId: string, expectedType: string): void {
    let matched: EditorLayer | undefined = undefined;
    for (let index = 0; index < session.document.layers.length; index += 1) {
      if (session.document.layers[index].id === layerId) {
        matched = session.document.layers[index];
        break;
      }
    }
    if (matched === undefined) {
      throw new Error('找不到要更新的图层');
    }
    if (matched.locked) {
      throw new Error('图层已锁定，无法更新内容');
    }
    if (matched.type !== expectedType) {
      throw new Error(`当前图层不是${expectedType}图层`);
    }
  }
}
