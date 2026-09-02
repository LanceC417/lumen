import { DocumentColorInputReference } from '../models/DocumentColorPipeline';
import { EditorSession } from '../models/EditorSession';
import { M4ColorMigrationAssessment } from '../models/DocumentColorMigrationMath';
import { F16ProjectMigrationService } from '../services/editor/F16ProjectMigrationService';
import { EditorChromePageState } from './IndexPageState';

export interface EditorColorMigrationPageBridge {
  chrome: EditorChromePageState;
  getSession: () => EditorSession;
  updateSession: (session: EditorSession, recordHistory?: boolean) => void;
  syncDraft: (session: EditorSession) => void;
  requestPreview: () => void;
  saveProject: () => Promise<void>;
}

/** M4B 页面编排：只读探测与正式提交共用迁移服务，失败前不发布任何会话。 */
export class EditorColorMigrationPageController {
  open(bridge: EditorColorMigrationPageBridge): void {
    bridge.chrome.colorMigrationReference = 'DISPLAY_REFERRED';
    bridge.chrome.colorMigrationMessage = '';
    bridge.chrome.showColorMigrationDialog = true;
  }

  close(bridge: EditorColorMigrationPageBridge): void {
    bridge.chrome.showColorMigrationDialog = false;
    bridge.chrome.colorMigrationMessage = '';
  }

  select(bridge: EditorColorMigrationPageBridge, reference: DocumentColorInputReference): void {
    if (!this.assess(bridge, reference).available) return;
    bridge.chrome.colorMigrationReference = reference;
    bridge.chrome.colorMigrationMessage = '';
  }

  assess(bridge: EditorColorMigrationPageBridge, reference: DocumentColorInputReference):
    M4ColorMigrationAssessment {
    return F16ProjectMigrationService.assess(bridge.getSession(), reference);
  }

  confirm(bridge: EditorColorMigrationPageBridge): void {
    const reference = bridge.chrome.colorMigrationReference === 'SCENE_REFERRED' ?
      'SCENE_REFERRED' : 'DISPLAY_REFERRED';
    try {
      const result = F16ProjectMigrationService.migrate(bridge.getSession(), reference, true);
      // updateSession(recordHistory=true) 是唯一历史写入口；迁移服务本身不触碰页面历史。
      bridge.updateSession(result.session, true);
      bridge.syncDraft(result.session);
      bridge.chrome.editorAdjustmentUiNonce += 1;
      bridge.chrome.editorStatusMessage = '项目已迁移到 Rec.2020 / F16；可撤销恢复迁移前外观';
      this.close(bridge);
      bridge.requestPreview();
      void bridge.saveProject();
    } catch (error) {
      bridge.chrome.colorMigrationMessage = (error as Error).message;
    }
  }
}
