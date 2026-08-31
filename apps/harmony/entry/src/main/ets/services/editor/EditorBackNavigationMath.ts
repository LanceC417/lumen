/** 系统返回键的语义动作，按弹层优先级从上到下解析。 */
export type EditorBackAction =
  'cancel-raw' | 'close-contextual-failure' | 'close-feedback' | 'close-service-status' |
  'close-leave-project' | 'close-export' | 'close-new-canvas' | 'close-business-dialog' |
  'close-delete-project' | 'close-editor-tool' | 'close-history' | 'open-home' | 'system';

export interface EditorBackSnapshot {
  rawDevelopment: boolean;
  contextualFailure: boolean;
  feedback: boolean;
  serviceStatus: boolean;
  leaveProject: boolean;
  exportDialog: boolean;
  exportDelivery: boolean;
  newCanvas: boolean;
  deleteProject: boolean;
  editorToolDialog: boolean;
  businessDialog: boolean;
  historyPanel: boolean;
  editorView: boolean;
}

/**
 * 返回键只解析“最上层的一步”，不直接修改页面状态。
 * 这样新增弹层时可以在测试里明确验证优先级，避免一次返回同时关闭多个界面。
 */
export function resolveEditorBackAction(snapshot: EditorBackSnapshot): EditorBackAction {
  if (snapshot.rawDevelopment) return 'cancel-raw';
  if (snapshot.contextualFailure) return 'close-contextual-failure';
  if (snapshot.feedback) return 'close-feedback';
  if (snapshot.serviceStatus) return 'close-service-status';
  if (snapshot.leaveProject) return 'close-leave-project';
  if (snapshot.exportDialog || snapshot.exportDelivery) return 'close-export';
  if (snapshot.newCanvas) return 'close-new-canvas';
  if (snapshot.deleteProject) return 'close-delete-project';
  if (snapshot.editorToolDialog) return 'close-editor-tool';
  if (snapshot.businessDialog) return 'close-business-dialog';
  if (snapshot.historyPanel) return 'close-history';
  return snapshot.editorView ? 'open-home' : 'system';
}
