import { ContinuationPayload, EditorSession } from '../../models/EditorSession';

export class ContinuationService {
  static buildContinuationPayload(session: EditorSession): ContinuationPayload {
    const assetUri = session.document.hasImportedAsset ? session.document.importedAsset.uri : '';
    return {
      schemaVersion: 1,
      projectId: session.document.projectId,
      projectName: session.document.projectName,
      documentVersion: session.document.documentVersion,
      selectedLayerId: session.selectedLayerId,
      activeTool: session.activeTool,
      activePanel: session.activePanel,
      dirty: session.dirty,
      viewport: session.viewport,
      assetUri,
      assetDigestHint: ContinuationService.buildAssetDigestHint(assetUri),
      createdAtText: new Date().toLocaleString()
    };
  }

  static describePayload(payload: ContinuationPayload | undefined): string {
    if (payload === undefined || payload.projectId === '') {
      return '尚未生成自由流转现场';
    }
    const dirtyText = payload.dirty ? '有未保存修改' : '已保存';
    return `${payload.projectName} · v${payload.documentVersion} · ${payload.activeTool} · ${dirtyText}`;
  }

  static validateProjectSnapshot(payload: ContinuationPayload | undefined): string {
    if (payload === undefined || payload.projectId === '') {
      return '请先保存自由流转现场';
    }
    if (payload.schemaVersion !== 1) {
      return '现场版本不兼容，需要重新保存';
    }
    if (payload.assetUri === '') {
      return '可恢复 UI 状态；当前项目没有外部素材引用';
    }
    return '现场可恢复；目标设备仍需校验素材 URI 是否可访问';
  }

  private static buildAssetDigestHint(assetUri: string): string {
    if (assetUri === '') {
      return 'no-asset';
    }
    // M2 只生成轻量提示，不在流转载荷里塞入大文件哈希，避免后续跨设备传输过重。
    return `${assetUri.length}-${assetUri.substring(Math.max(0, assetUri.length - 12))}`;
  }
}
