import { EditorSession } from './EditorSession';

export const LUMEN_HISTORY_SCHEMA_VERSION: number = 1;
export const LUMEN_HISTORY_FILE_KIND: string = 'lumen-project-history';

export interface StoredProjectHistory {
  kind: string;
  schemaVersion: number;
  projectId: string;
  cursor: number;
  savedAt: string;
  snapshots: EditorSession[];
}

export interface ProjectHistoryState {
  cursor: number;
  snapshots: EditorSession[];
}
