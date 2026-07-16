import {
  CanvasExportProgress,
  CanvasExportResult,
  CanvasExportSettings
} from './CanvasExportContracts';
import { EditorSession } from './EditorSession';

export const LUMEN_BATCH_EXPORT_FILE_KIND: string = 'lumen.batch-export-queue';
export const LUMEN_BATCH_EXPORT_SCHEMA_VERSION: number = 1;
export const LUMEN_BATCH_EXPORT_MAX_ITEMS: number = 100;

export type BatchExportQueueStatus =
  'queued' |
  'running' |
  'pause-requested' |
  'paused' |
  'cancel-requested' |
  'cancelled' |
  'failed' |
  'succeeded';

export type BatchExportItemStatus = 'pending' | 'running' | 'succeeded' | 'failed' | 'cancelled';

export interface BatchExportFailure {
  code: string;
  message: string;
  recoverable: boolean;
  occurredAt: string;
}

/**
 * 批量队列保存创建时已经落盘的项目快照，而不是只保存一个随时可能被删除的项目 ID。
 * sourceProjectId 仍保留用于界面回链和诊断；真正执行时只读取 sessionSnapshot。
 */
export interface BatchExportItem {
  itemId: string;
  sourceProjectId: string;
  sourceProjectName: string;
  requestedName: string;
  destinationUri: string;
  settings: CanvasExportSettings;
  sessionSnapshot: EditorSession;
  status: BatchExportItemStatus;
  attemptCount: number;
  progress?: CanvasExportProgress;
  result?: CanvasExportResult;
  failure?: BatchExportFailure;
  createdAt: string;
  startedAt: string;
  finishedAt: string;
  updatedAt: string;
}

export interface BatchExportQueueProgress {
  totalItems: number;
  completedItems: number;
  succeededItems: number;
  failedItems: number;
  cancelledItems: number;
  currentItemIndex: number;
  currentItemId: string;
  fraction: number;
  message: string;
  updatedAt: string;
}

export interface BatchExportQueue {
  kind: string;
  schemaVersion: number;
  queueId: string;
  status: BatchExportQueueStatus;
  pauseRequested: boolean;
  cancelRequested: boolean;
  recoveredAfterRestart: boolean;
  items: BatchExportItem[];
  progress: BatchExportQueueProgress;
  createdAt: string;
  startedAt: string;
  finishedAt: string;
  updatedAt: string;
}

export interface BatchExportProgressUpdate {
  queueId: string;
  queueStatus: BatchExportQueueStatus;
  itemIndex: number;
  itemId: string;
  itemName: string;
  itemStatus: BatchExportItemStatus;
  totalItems: number;
  completedItems: number;
  succeededItems: number;
  failedItems: number;
  cancelledItems: number;
  fraction: number;
  message: string;
  renderProgress?: CanvasExportProgress;
}

export type BatchExportProgressHandler = (progress: BatchExportProgressUpdate) => void;

export type BatchExportErrorCode =
  'INVALID_INPUT' |
  'TOO_MANY_ITEMS' |
  'COUNT_MISMATCH' |
  'DUPLICATE_SOURCE' |
  'DUPLICATE_DESTINATION' |
  'DUPLICATE_NAME' |
  'INVALID_NAME' |
  'OUTPUT_EXTENSION_MISMATCH' |
  'UNSAVED_SESSION' |
  'PROJECT_NOT_FOUND' |
  'QUEUE_NOT_FOUND' |
  'QUEUE_BUSY' |
  'INVALID_STATE' |
  'PERSISTENCE_FAILED' |
  'OUTPUT_VALIDATION_FAILED';

export class BatchExportError extends Error {
  readonly code: BatchExportErrorCode;

  constructor(code: BatchExportErrorCode, message: string) {
    super(message);
    this.code = code;
    this.name = 'BatchExportError';
  }
}
