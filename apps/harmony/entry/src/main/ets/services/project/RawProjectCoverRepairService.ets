import { common } from '@kit.AbilityKit';
import { EditorLayer } from '../../models/EditorSession';
import { ProjectMetadata } from '../../models/ProjectStorage';
import { EditorSessionService } from '../editor/EditorSessionService';
import { ImportService } from '../import/ImportService';
import { RawPreviewService } from '../raw/RawPreviewService';
import { ProjectRepositoryService } from './ProjectRepositoryService';

/**
 * 旧版 RAW 项目封面迁移服务。
 *
 * 0.1.3 以前的项目只保存 RAW 原片引用，ArkUI 不能直接显示。此服务逐项目生成 2048px
 * 中性代理并写回 displayAssetUri；单个相机格式失败不会中断其他项目。服务只做幂等迁移，
 * 已有封面或已有显示代理的项目不会重复解码。
 */
export class RawProjectCoverRepairService {
  private static previewVersion: number = 0;

  static async repair(context: common.Context, summaries: ProjectMetadata[]): Promise<number> {
    const missingProjectIds: string[] = [];
    for (let index = 0; index < summaries.length; index += 1) {
      if (summaries[index].isRaw && summaries[index].coverAssetUri.trim() === '') {
        missingProjectIds.push(summaries[index].projectId);
      }
    }

    let repaired = 0;
    for (let index = 0; index < missingProjectIds.length; index += 1) {
      const session = ProjectRepositoryService.loadProjectSnapshot(context, missingProjectIds[index]);
      if (session === undefined) continue;
      const rawLayer = RawProjectCoverRepairService.findRawLayerWithoutDisplayProxy(session.document.layers);
      if (rawLayer === undefined) continue;
      try {
        RawProjectCoverRepairService.previewVersion += 1;
        const token = RawPreviewService.createToken(
          `raw-cover:${session.document.projectId}:${rawLayer.id}`,
          RawProjectCoverRepairService.previewVersion
        );
        const result = await RawPreviewService.render({
          context,
          uri: rawLayer.assetUri,
          fileName: rawLayer.rawSourceFileName === undefined ? rawLayer.name : rawLayer.rawSourceFileName,
          maximumLongEdge: 2048,
          adjustments: {
            exposureEv: 0,
            temperatureKelvin: 6500,
            tint: 0,
            highlightProtection: 0.4
          }
        }, token);
        const displayUri = await ImportService.persistDisplayPreview(context, result.neutralUri);
        const updated = EditorSessionService.setLayerDisplayAssetUri(session, rawLayer.id, displayUri);
        ProjectRepositoryService.saveProject(context, EditorSessionService.markSaved(updated));
        repaired += 1;
      } catch (_error) {
        // 迁移属于后台兼容动作；失败项目仍能从项目页打开，并沿用编辑器内的错误反馈链路。
      }
    }
    return repaired;
  }

  private static findRawLayerWithoutDisplayProxy(layers: EditorLayer[]): EditorLayer | undefined {
    for (let index = layers.length - 1; index >= 0; index -= 1) {
      const layer = layers[index];
      const displayUri = layer.displayAssetUri === undefined ? '' : layer.displayAssetUri.trim();
      if (layer.type === 'RAW' && layer.assetUri.trim() !== '' && displayUri === '') return layer;
    }
    return undefined;
  }
}
