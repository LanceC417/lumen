import { common } from '@kit.AbilityKit';
import { ImportedAsset } from '../models/ImportedAsset';
import { ContinuationService } from '../services/continuation/ContinuationService';
import { LUMEN_CONTINUATION_EVENT } from '../services/continuation/ContinuationMath';
import {
  ExternalImportReceipt,
  ExternalImportService
} from '../services/import/ExternalImportService';
import { LUMEN_EXTERNAL_IMPORT_EVENT } from '../services/import/ExternalImportMath';
import {
  EditorChromePageState,
  ProjectPageState,
  WorkflowPageState
} from './IndexPageState';

export interface ExternalEntryPageBridge {
  project: ProjectPageState;
  workflow: WorkflowPageState;
  chrome: EditorChromePageState;
  getContext: () => common.Context | undefined;
  restoreProject: (projectId: string) => boolean;
  enterEditor: () => void;
  publishAsset: (asset: ImportedAsset, message: string) => Promise<void>;
}

/** 自由流转和系统分享入口控制器，负责订阅、消费与确认持久回执。 */
export class ExternalEntryPageController {
  private continuationSubscribed: boolean = false;
  private externalImportSubscribed: boolean = false;
  private workflowReceiptId: string = '';
  private workflowInboxUris: string[] = [];

  workflowReceipt(): string {
    return this.workflowReceiptId;
  }

  workflowUris(): string[] {
    return this.workflowInboxUris.slice();
  }

  clearWorkflowReceipt(): void {
    this.workflowReceiptId = '';
    this.workflowInboxUris = [];
  }

  subscribe(bridge: ExternalEntryPageBridge): void {
    this.subscribeContinuation(bridge);
    this.subscribeExternalImport(bridge);
  }

  private subscribeContinuation(bridge: ExternalEntryPageBridge): void {
    if (this.continuationSubscribed) return;
    const context = bridge.getContext();
    if (context === undefined) return;
    context.eventHub.on(LUMEN_CONTINUATION_EVENT, (_noticeJson: string) => {
      this.applyContinuation(bridge);
    });
    this.continuationSubscribed = true;
  }

  applyContinuation(bridge: ExternalEntryPageBridge): boolean {
    const notice = ContinuationService.consumePendingRestoreNotice();
    if (notice === undefined) return false;
    if (!bridge.restoreProject(notice.projectId)) {
      bridge.project.importMessage = '接续项目已到达，但本机项目快照无法打开';
      return true;
    }
    bridge.enterEditor();
    bridge.chrome.editorStatusMessage = notice.message;
    bridge.project.importMessage = notice.missingAssetLabels.length === 0
      ? `已从其他设备接续：${notice.projectName}`
      : `需要重新定位 ${notice.missingAssetLabels.length} 项原片/外部素材`;
    if (notice.workflowSummary !== '') bridge.workflow.workflowStatusMessage = notice.workflowSummary;
    return true;
  }

  private subscribeExternalImport(bridge: ExternalEntryPageBridge): void {
    if (this.externalImportSubscribed) return;
    const context = bridge.getContext();
    if (context === undefined) return;
    context.eventHub.on(LUMEN_EXTERNAL_IMPORT_EVENT, (_acceptedCount: number) => {
      this.applyExternalImport(bridge);
    });
    this.externalImportSubscribed = true;
  }

  applyExternalImport(bridge: ExternalEntryPageBridge): boolean {
    if (bridge.project.activeImportAction !== '' || bridge.workflow.workflowInFlight ||
      this.workflowReceiptId !== '') return false;
    const context = bridge.getContext();
    if (context === undefined) return false;
    const receipt: ExternalImportReceipt | undefined = ExternalImportService.consumePendingReceipt();
    if (receipt === undefined) return false;
    if (receipt.mode === 'single' && receipt.asset !== undefined) {
      void bridge.publishAsset(receipt.asset, receipt.message);
      bridge.project.importMessage = receipt.message;
      ExternalImportService.acknowledgeReceipt(context, receipt.receiptId);
      return true;
    }
    if (receipt.mode === 'multiple' && receipt.inboxUris.length > 1) {
      this.workflowReceiptId = receipt.receiptId;
      this.workflowInboxUris = receipt.inboxUris.slice();
      bridge.project.importMessage = receipt.message;
      bridge.workflow.workflowStatusMessage =
        '点击 HDR、景深、堆栈、全景、银河或延时，已接收照片会直接进入素材审阅';
      return true;
    }
    bridge.project.importMessage = receipt.message;
    bridge.chrome.editorStatusMessage = receipt.message;
    ExternalImportService.acknowledgeReceipt(context, receipt.receiptId);
    return true;
  }
}
