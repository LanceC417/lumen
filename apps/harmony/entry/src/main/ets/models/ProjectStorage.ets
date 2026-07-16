import { EditorSession } from './EditorSession';

// 每个项目独立保存为一个可校验的 JSON 文件。版本号只描述项目文件结构，
// 与 EditorDocument.documentVersion（用户编辑内容版本）是两个不同概念。
export const LUMEN_PROJECT_SCHEMA_VERSION: number = 1;
export const LUMEN_PROJECT_FILE_KIND: string = 'lumen-project';

export interface ProjectManifest {
  schemaVersion: number;
  projectId: string;
  name: string;
  createdAt: string;
  updatedAt: string;
  lastOpenedAt: string;
  layerCount: number;
  coverAssetUri: string;
  isRaw: boolean;
}

export interface StoredProject {
  kind: string;
  manifest: ProjectManifest;
  session: EditorSession;
}

// 首页只消费真实的用户项目元数据，不向 UI 暴露应用沙箱路径或内部诊断字段。
export interface ProjectMetadata {
  projectId: string;
  name: string;
  createdAt: string;
  updatedAt: string;
  lastOpenedAt: string;
  layerCount: number;
  coverAssetUri: string;
  isRaw: boolean;
}

