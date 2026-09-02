import { lumenText } from '../constants/LumenI18n';
/** 全局弹层使用互斥路由，避免多个 show 布尔值同时渲染并争夺触控焦点。 */
export type LumenGlobalDialogId =
  'none' | 'new-canvas' | 'raw-development' | 'leave-project' |
  'workflow-start' | 'workflow-run' | 'deep-space-info' | 'temporal-candidate' | 'timelapse-review' |
  'general-layer' | 'adjustment-preset' | 'lut-library' |
  'color-migration' |
  'parameter-sync' | 'selection-brush' | 'layer-mask' | 'local-repair' |
  'source-frame-brush' | 'batch-export' | 'service-status' | 'onboarding' |
  'contextual-failure' | 'feedback';

/** 项目创建、导入与离开确认弹层。 */
@Component
export struct LumenProjectDialogHost {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop activeDialog: LumenGlobalDialogId = 'none';
  @BuilderParam newCanvasContent: () => void;
  @BuilderParam rawDevelopmentContent: () => void;
  @BuilderParam leaveProjectContent: () => void;
  @BuilderParam generalLayerContent: () => void;

  build() {
    Stack() {
      if (this.activeDialog === 'new-canvas') this.newCanvasContent()
      else if (this.activeDialog === 'raw-development') this.rawDevelopmentContent()
      else if (this.activeDialog === 'leave-project') this.leaveProjectContent()
      else if (this.activeDialog === 'general-layer') this.generalLayerContent()
    }
    .width('100%').height('100%').hitTestBehavior(HitTestMode.Transparent)
  }
}

/** 风光工作流、候选审阅与批量导出弹层。 */
@Component
export struct LumenWorkflowDialogHost {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop activeDialog: LumenGlobalDialogId = 'none';
  @BuilderParam workflowStartContent: () => void;
  @BuilderParam deepSpaceInfoContent: () => void;
  @BuilderParam temporalCandidateContent: () => void;
  @BuilderParam timelapseReviewContent: () => void;
  @BuilderParam batchExportContent: () => void;

  build() {
    Stack() {
      if (this.activeDialog === 'workflow-start') this.workflowStartContent()
      else if (this.activeDialog === 'deep-space-info') this.deepSpaceInfoContent()
      else if (this.activeDialog === 'temporal-candidate') this.temporalCandidateContent()
      else if (this.activeDialog === 'timelapse-review') this.timelapseReviewContent()
      else if (this.activeDialog === 'batch-export') this.batchExportContent()
    }
    .width('100%').height('100%').hitTestBehavior(HitTestMode.Transparent)
  }
}

/** 调整库、选区、蒙版和像素修复工具弹层。 */
@Component
export struct LumenEditorToolDialogHost {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop activeDialog: LumenGlobalDialogId = 'none';
  @BuilderParam adjustmentPresetContent: () => void;
  @BuilderParam lutLibraryContent: () => void;
  @BuilderParam parameterSyncContent: () => void;
  @BuilderParam selectionBrushContent: () => void;
  @BuilderParam layerMaskContent: () => void;
  @BuilderParam localRepairContent: () => void;
  @BuilderParam sourceFrameBrushContent: () => void;

  build() {
    Stack() {
      if (this.activeDialog === 'adjustment-preset') this.adjustmentPresetContent()
      else if (this.activeDialog === 'lut-library') this.lutLibraryContent()
      else if (this.activeDialog === 'parameter-sync') this.parameterSyncContent()
      else if (this.activeDialog === 'selection-brush') this.selectionBrushContent()
      else if (this.activeDialog === 'layer-mask') this.layerMaskContent()
      else if (this.activeDialog === 'local-repair') this.localRepairContent()
      else if (this.activeDialog === 'source-frame-brush') this.sourceFrameBrushContent()
    }
    .width('100%').height('100%').hitTestBehavior(HitTestMode.Transparent)
  }
}

/** 系统状态、新手引导、错误说明和反馈弹层始终拥有最高显示优先级。 */
@Component
export struct LumenSystemDialogHost {
  @StorageLink('lumenLanguage') private language: string = 'zh-Hans';
  @Prop activeDialog: LumenGlobalDialogId = 'none';
  @BuilderParam serviceStatusContent: () => void;
  @BuilderParam onboardingContent: () => void;
  @BuilderParam contextualFailureContent: () => void;
  @BuilderParam feedbackContent: () => void;

  build() {
    Stack() {
      if (this.activeDialog === 'service-status') this.serviceStatusContent()
      else if (this.activeDialog === 'onboarding') this.onboardingContent()
      else if (this.activeDialog === 'contextual-failure') this.contextualFailureContent()
      else if (this.activeDialog === 'feedback') this.feedbackContent()
    }
    .width('100%').height('100%').hitTestBehavior(HitTestMode.Transparent)
  }
}
