import { ImportedAsset } from '../../models/ImportedAsset';

export interface TouchImportCandidate {
  sourceDevice: string;
  asset: ImportedAsset;
  receivedAtText: string;
  recommendedAction: string;
}

export class TouchImportService {
  static createCandidateFromAuthorizedAsset(asset: ImportedAsset, hasOpenProject: boolean): TouchImportCandidate {
    return {
      sourceDevice: '鸿蒙手机相册',
      asset,
      receivedAtText: new Date().toLocaleString(),
      recommendedAction: hasOpenProject ? '追加为新图层' : '创建新项目'
    };
  }

  static describeCandidate(candidate: TouchImportCandidate | undefined): string {
    if (candidate === undefined || candidate.asset.uri === '') {
      return '尚未接收到碰一碰素材';
    }
    const rawText = candidate.asset.isRawCandidate ? 'RAW 候选' : '普通图片';
    return `${candidate.sourceDevice} · ${candidate.asset.fileName} · ${rawText}`;
  }

  static buildImportFailureFallback(error: Error): string {
    return `碰一碰导入失败：${error.message}。请改用文件 / RAW 导入或图库导入。`;
  }
}
