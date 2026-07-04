import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { ImportedAsset } from '../../models/ImportedAsset';
import { LayerPreviewItem, ProjectRoundTripResult } from '../../models/M1SpikeResult';

interface LumenM1ProjectFile {
  lumenVersion: number;
  savedAt: string;
  importedUri: string;
  layers: LayerPreviewItem[];
}

export class ProjectFileService {
  static runRoundTrip(context: common.Context, importedAsset: ImportedAsset, layers: LayerPreviewItem[]): ProjectRoundTripResult {
    const path = `${context.filesDir}/lumen-m1-project.json`;
    const projectFile: LumenM1ProjectFile = {
      lumenVersion: 1,
      savedAt: new Date().toISOString(),
      importedUri: importedAsset.uri,
      layers
    };

    ProjectFileService.writeText(path, JSON.stringify(projectFile, null, 2));
    const loadedProject = JSON.parse(fileIo.readTextSync(path)) as LumenM1ProjectFile;

    return {
      status: '项目 JSON 保存并读取成功',
      path,
      layerCount: loadedProject.layers.length,
      documentVersion: loadedProject.lumenVersion,
      importedUri: loadedProject.importedUri
    };
  }

  static formatError(error: BusinessError | Error): string {
    const businessError = error as BusinessError;
    if (businessError.code !== undefined) {
      return `项目文件验证失败：${businessError.code} ${businessError.message}`;
    }
    return `项目文件验证失败：${error.message}`;
  }

  private static writeText(path: string, content: string): void {
    const stream = fileIo.createStreamSync(path, 'w+');
    try {
      stream.writeSync(content);
      stream.flushSync();
    } finally {
      stream.closeSync();
    }
  }
}
