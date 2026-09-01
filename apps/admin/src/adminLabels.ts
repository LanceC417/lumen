import type { AnalyticsEventName, AnalyticsEventStage, AnalyticsWorkflowKind, FeatureFlags, FeedbackStatus, FeedbackType, PlanLimits, SubscriptionPlan } from '@lumen/shared';
import type { AdminAuditAction } from './types';

type SectionId = 'dashboard' | 'events' | 'feedback' | 'entitlements' | 'config' | 'audit';

export const sections: Array<{ id: SectionId; label: string; protected: boolean }> = [
  { id: "dashboard", label: "数据看板", protected: true },
  { id: "events", label: "运行事件", protected: true },
  { id: "feedback", label: "反馈中心", protected: true },
  { id: "entitlements", label: "权益支持", protected: true },
  { id: "config", label: "远程配置", protected: false },
  { id: "audit", label: "操作审计", protected: true }
];

export const analyticsEventLabels: Record<AnalyticsEventName, string> = {
  app_open: "应用启动",
  project_create: "创建项目",
  image_import: "导入图片",
  raw_import: "导入 RAW",
  raw_import_failed: "RAW 导入失败",
  workflow_start: "风光任务开始",
  workflow_success: "风光任务完成",
  workflow_failed: "风光任务失败",
  export_success: "导出完成",
  export_failed: "导出失败",
  delivery_failed: "结果交付失败",
  subscription_trial_start: "开始 Pro 试用",
  subscription_purchase_success: "Pro 购买完成",
  feedback_submit: "提交反馈",
  crash_report: "崩溃事件"
};

export const failureEventNames: AnalyticsEventName[] = [
  "raw_import_failed", "workflow_failed", "export_failed", "delivery_failed", "crash_report"
];

export const analyticsStageLabels: Record<AnalyticsEventStage, string> = {
  import: "导入",
  probe: "探测",
  develop: "RAW 显影",
  preflight: "执行前检查",
  align: "对齐",
  merge: "合成",
  render: "渲染",
  encode: "编码",
  deliver: "保存交付",
  feedback: "反馈",
  runtime: "运行时"
};

export const workflowKindLabels: Record<AnalyticsWorkflowKind, string> = {
  hdr: "HDR",
  "focus-stack": "景深合成",
  stack: "堆栈",
  panorama: "全景拼接",
  "milky-way-star-reduction": "银河缩星",
  timelapse: "延时"
};

export const failureCategoryLabels: Record<string, string> = {
  unsupported_format: "格式不支持",
  invalid_input: "输入无效",
  permission_denied: "权限不足",
  insufficient_storage: "存储空间不足",
  memory_limit: "内存不足",
  cancelled: "用户取消",
  network_unavailable: "网络不可用",
  decode_failed: "解码失败",
  encode_failed: "编码失败",
  alignment_failed: "对齐失败",
  backend_rejected: "服务端拒绝",
  corrupted_file: "文件损坏",
  unknown: "未分类"
};

export const feedbackStatusOptions: Array<{ value: FeedbackStatus | "all"; label: string }> = [
  { value: "all", label: "全部状态" },
  { value: "new", label: "待处理" },
  { value: "viewed", label: "已查看" },
  { value: "needMoreInfo", label: "需补充" },
  { value: "confirmed", label: "已确认" },
  { value: "fixing", label: "修复中" },
  { value: "fixed", label: "已修复" },
  { value: "closed", label: "已关闭" },
  { value: "deferred", label: "已延期" }
];

export const feedbackTypeOptions: Array<{ value: FeedbackType | "all"; label: string }> = [
  { value: "all", label: "全部类型" },
  { value: "suggestion", label: "产品建议" },
  { value: "bug", label: "问题反馈" },
  { value: "crash", label: "崩溃" },
  { value: "rawCompatibility", label: "RAW 兼容" },
  { value: "importExport", label: "导入导出" },
  { value: "subscription", label: "订阅权益" },
  { value: "other", label: "其他" }
];

export const planOptions: Array<{ value: SubscriptionPlan; label: string }> = [
  { value: "free", label: "Free（重置设备权益）" },
  { value: "pro_monthly", label: "Pro 月度补偿" },
  { value: "pro_yearly", label: "Pro 年度补偿" },
  { value: "education", label: "教育权益" }
];

export const featureFlagLabels: Record<keyof FeatureFlags, { title: string; description: string }> = {
  enableAdvancedAdjustments: { title: "高级调整", description: "控制高级调色与局部调整能力。" },
  enableMaskTools: { title: "蒙版工具", description: "控制蒙版与局部编辑入口。" },
  enableLocalExport: { title: "本地导出", description: "控制设备本地静态图与序列导出。" },
  enableCloudSync: { title: "云同步预留", description: "当前产品未交付云同步，默认应保持关闭。" },
  enableAiEngine: { title: "AI 引擎预留", description: "仅用于接口预留，V1 不展示用户可见 AI 修图。" },
  enableAiAgent: { title: "AI Agent 预留", description: "仅用于接口预留，V1 不允许自动执行工作流。" }
};

export const planLimitLabels: Record<keyof PlanLimits, { title: string; suffix: string }> = {
  freeMaxProjects: { title: "Free 最大项目数", suffix: "个" },
  freeMaxLayers: { title: "Free 单项目最大图层", suffix: "层" },
  freeMaxExportLongEdge: { title: "Free 导出最长边", suffix: "px" }
};

export const auditActionLabels: Record<AdminAuditAction, string> = {
  "feedback.update": "更新反馈",
  "feedback.attachment.delete": "删除反馈附件",
  "config.update": "发布配置",
  "entitlement.grant": "发放权益",
  "entitlement.reset": "重置权益",
  "purchase.verify": "验证购买"
};

export const auditDetailLabels: Record<string, string> = {
  status: "反馈状态",
  handledBy: "处理人",
  noteChanged: "处理备注变更",
  attachmentId: "附件编号",
  kind: "附件类型",
  byteLength: "附件大小",
  previousVersion: "原配置版本",
  nextVersion: "新配置版本",
  deviceId: "设备标识",
  plan: "权益计划",
  reason: "操作原因",
  productId: "商品编号",
  orderId: "订单编号",
  source: "操作来源"
};
