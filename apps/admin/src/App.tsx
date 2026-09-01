import type {
  AdminAnalyticsEventItem,
  AdminAnalyticsEventsResponse,
  DashboardSummary,
  AnalyticsEventName,
  AnalyticsEventStage,
  AnalyticsWorkflowKind,
  CommerceConfig,
  FeatureFlags,
  FeedbackRecord,
  FeedbackAttachmentRef,
  FeedbackStatus,
  FeedbackType,
  PlanLimits,
  RemoteConfig,
  RemoteConfigResponse,
  RemoteConfigUpdateRequest,
  SignedEntitlementToken,
  SubscriptionPlan
} from "@lumen/shared";
import { type ChangeEvent, type FormEvent, useEffect, useMemo, useRef, useState } from "react";
import { ApiError, requestBlob, requestJson } from "./api";
import { AdminRequestScope } from './adminRequestScope';
import { CommerceConfigFields } from "./components/CommerceConfigFields";
import type {
  AdminAuditAction,
  AdminAuditRecord,
  AdminEntitlementQueryRequest,
  AdminGrantPlanRequest,
  EntitlementInspectResponse,
  EntitlementInspection
} from "./types";

type SectionId = "dashboard" | "events" | "feedback" | "entitlements" | "config" | "audit";
type SessionState = "idle" | "checking" | "ready" | "invalid";
type EventScope = "all" | "failures";

interface ConfigDraft {
  featureFlags: FeatureFlags;
  planLimits: Record<keyof PlanLimits, string>;
  watermarkText: string;
  commerce: CommerceConfig;
}

interface PendingConfigPublish {
  update: RemoteConfigUpdateRequest;
  changes: string[];
}

interface EntitlementQueryDraft {
  deviceId: string;
  userId: string;
  anonymousDeviceId: string;
}

interface EntitlementGrantDraft extends EntitlementQueryDraft {
  plan: SubscriptionPlan;
  reason: string;
  expiresAtLocal: string;
}

interface PendingGrant {
  request: AdminGrantPlanRequest;
  summary: string[];
}

import { sections, analyticsEventLabels, failureEventNames, analyticsStageLabels, workflowKindLabels, failureCategoryLabels, feedbackStatusOptions, feedbackTypeOptions, planOptions, featureFlagLabels, planLimitLabels, auditActionLabels, auditDetailLabels } from './adminLabels';

export function App() {
  const requestScope = useRef(new AdminRequestScope()).current;
  const publicRequestScope = useRef(new AdminRequestScope()).current;
  const [activeSection, setActiveSection] = useState<SectionId>("dashboard");
  const [adminToken, setAdminToken] = useState("");
  const [sessionState, setSessionState] = useState<SessionState>("idle");
  const [connectionError, setConnectionError] = useState("");

  const [summary, setSummary] = useState<DashboardSummary | null>(null);
  const [summaryLoading, setSummaryLoading] = useState(false);
  const [summaryError, setSummaryError] = useState("");

  const [eventRecords, setEventRecords] = useState<AdminAnalyticsEventItem[] | null>(null);
  const [eventMatchedCount, setEventMatchedCount] = useState<number | null>(null);
  const [eventsLoading, setEventsLoading] = useState(false);
  const [eventsError, setEventsError] = useState("");
  const [eventScope, setEventScope] = useState<EventScope>("all");
  const [eventNameFilter, setEventNameFilter] = useState<AnalyticsEventName | "all">("all");
  const [eventStageFilter, setEventStageFilter] = useState<AnalyticsEventStage | "all">("all");
  const [eventWorkflowFilter, setEventWorkflowFilter] = useState<AnalyticsWorkflowKind | "all">("all");
  const [eventLimit, setEventLimit] = useState(100);

  const [feedback, setFeedback] = useState<FeedbackRecord[] | null>(null);
  const [feedbackLoading, setFeedbackLoading] = useState(false);
  const [feedbackError, setFeedbackError] = useState("");
  const [feedbackHint, setFeedbackHint] = useState("");
  const [feedbackStatusFilter, setFeedbackStatusFilter] = useState<FeedbackStatus | "all">("all");
  const [feedbackTypeFilter, setFeedbackTypeFilter] = useState<FeedbackType | "all">("all");
  const [feedbackKeyword, setFeedbackKeyword] = useState("");
  const [feedbackStatusDraft, setFeedbackStatusDraft] = useState<Record<string, FeedbackStatus>>(Object.create(null));
  const [feedbackNoteDraft, setFeedbackNoteDraft] = useState<Record<string, string>>(Object.create(null));
  const [feedbackOwnerDraft, setFeedbackOwnerDraft] = useState<Record<string, string>>(Object.create(null));
  const [feedbackSavingId, setFeedbackSavingId] = useState("");
  const [feedbackAttachmentBusyId, setFeedbackAttachmentBusyId] = useState("");
  const [revealedContactIds, setRevealedContactIds] = useState<Set<string>>(new Set());

  const [remoteConfig, setRemoteConfig] = useState<RemoteConfig | null>(null);
  const [configDraft, setConfigDraft] = useState<ConfigDraft | null>(null);
  const [configLoading, setConfigLoading] = useState(false);
  const [configSaving, setConfigSaving] = useState(false);
  const [configError, setConfigError] = useState("");
  const [configHint, setConfigHint] = useState("");
  const [pendingConfigPublish, setPendingConfigPublish] = useState<PendingConfigPublish | null>(null);

  const [entitlementQuery, setEntitlementQuery] = useState<EntitlementQueryDraft>(emptyEntitlementQuery());
  const [entitlementInspection, setEntitlementInspection] = useState<EntitlementInspection | null>(null);
  const [entitlementLoading, setEntitlementLoading] = useState(false);
  const [entitlementError, setEntitlementError] = useState("");
  const [entitlementHint, setEntitlementHint] = useState("");
  const [grantDraft, setGrantDraft] = useState<EntitlementGrantDraft>(emptyGrantDraft());
  const [grantSaving, setGrantSaving] = useState(false);
  const [pendingGrant, setPendingGrant] = useState<PendingGrant | null>(null);

  const [auditRecords, setAuditRecords] = useState<AdminAuditRecord[] | null>(null);
  const [auditLoading, setAuditLoading] = useState(false);
  const [auditError, setAuditError] = useState("");
  const [auditLimit, setAuditLimit] = useState(100);
  const [auditActionFilter, setAuditActionFilter] = useState<AdminAuditAction | "all">("all");

  const adminHeaders = useMemo<HeadersInit>(
    () => adminToken === "" ? {} : { "x-admin-token": adminToken },
    [adminToken]
  );

  const visibleAuditRecords = useMemo(() => {
    if (auditRecords === null || auditActionFilter === "all") {
      return auditRecords;
    }
    return auditRecords.filter((item) => item.action === auditActionFilter);
  }, [auditActionFilter, auditRecords]);

  useEffect(() => {
    void loadRemoteConfig();
    return () => { requestScope.invalidate(); publicRequestScope.invalidate(); };
  }, []);

  function handleAdminTokenChange(event: ChangeEvent<HTMLInputElement>) {
    setAdminToken(event.target.value);
    setSessionState("idle");
    setConnectionError("");
    clearProtectedData();
  }

  function clearProtectedData() {
    requestScope.invalidate();
    setSummary(null);
    setEventRecords(null);
    setEventMatchedCount(null);
    setFeedback(null);
    setAuditRecords(null);
    setEntitlementInspection(null);
    setRevealedContactIds(new Set());
    setFeedbackHint("");
    setFeedbackAttachmentBusyId("");
    setEntitlementHint("");
    setFeedbackStatusDraft(Object.create(null));
    setFeedbackNoteDraft(Object.create(null));
    setFeedbackOwnerDraft(Object.create(null));
    setFeedbackKeyword('');
    setEntitlementQuery(emptyEntitlementQuery());
    setGrantDraft(emptyGrantDraft());
    setPendingGrant(null);
    setPendingConfigPublish(null);
    setSummaryLoading(false);
    setEventsLoading(false);
    setFeedbackLoading(false);
    setAuditLoading(false);
    setEntitlementLoading(false);
    setConfigSaving(false);
    setGrantSaving(false);
    setFeedbackSavingId('');
  }

  function expireSession(message = "管理员口令无效或已变更，请重新连接。") {
    setSessionState("invalid");
    setConnectionError(message);
    clearProtectedData();
  }

  async function connectAdminSession() {
    if (adminToken === "") {
      setConnectionError("请输入管理员口令。口令只保存在当前页面内存中。");
      return;
    }
    clearProtectedData();
    setSessionState("checking");
    setConnectionError("");
    setSummaryLoading(true);
    const requestTicket = requestScope.begin('connectAdminSession');
    try {
      const nextSummary = await requestJson<DashboardSummary>("/admin/dashboard", {
        headers: adminHeaders, signal: requestTicket.controller.signal
      });
      if (!requestScope.isCurrent(requestTicket)) return;
      setSummary(nextSummary);
      setSummaryError("");
      setSessionState("ready");
      // React 状态更新要到下一次渲染才生效；首次校验成功后显式允许本轮请求继续，
      // 避免仍捕获旧 sessionState 的闭包跳过反馈和审计加载。
      await Promise.all([loadEvents(undefined, true), loadFeedback(undefined, true), loadAudit(undefined, true)]);
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      clearProtectedData();
      if (error instanceof ApiError && error.status === 401) {
        setSessionState("invalid");
        setConnectionError("管理员口令校验失败。请检查后重新连接。");
      } else {
        setSessionState("idle");
        setConnectionError(errorMessage(error, "无法连接运维服务，请确认后端已启动。"));
      }
    } finally {
      if (requestScope.isCurrent(requestTicket)) setSummaryLoading(false);
    }
  }

  async function loadDashboard() {
    if (sessionState !== "ready") {
      return;
    }
    setSummaryLoading(true);
    setSummaryError("");
    const requestTicket = requestScope.begin('loadDashboard');
    try {
      const nextSummary = await requestJson<DashboardSummary>("/admin/dashboard", {
        headers: adminHeaders, signal: requestTicket.controller.signal
      });
      if (!requestScope.isCurrent(requestTicket)) return;
      setSummary(nextSummary);
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      if (isUnauthorized(error)) {
        expireSession();
      } else {
        setSummaryError(errorMessage(error, "数据看板请求异常。"));
      }
    } finally {
      if (requestScope.isCurrent(requestTicket)) setSummaryLoading(false);
    }
  }

  async function loadEvents(filterOverride?: {
    scope?: EventScope;
    name?: AnalyticsEventName | "all";
    stage?: AnalyticsEventStage | "all";
    workflowKind?: AnalyticsWorkflowKind | "all";
    limit?: number;
  }, allowBeforeReady = false) {
    if (!allowBeforeReady && sessionState !== "ready") {
      return;
    }
    const scope = filterOverride?.scope ?? eventScope;
    const name = filterOverride?.name ?? eventNameFilter;
    const stage = filterOverride?.stage ?? eventStageFilter;
    const workflowKind = filterOverride?.workflowKind ?? eventWorkflowFilter;
    const limit = filterOverride?.limit ?? eventLimit;
    const query = new URLSearchParams({ limit: String(limit) });
    if (name !== "all") {
      query.set("name", name);
    }
    if (stage !== "all") {
      query.set("stage", stage);
    }
    if (workflowKind !== "all") {
      query.set("workflowKind", workflowKind);
    }

    setEventsLoading(true);
    setEventsError("");
    const requestTicket = requestScope.begin('loadEvents');
    try {
      const endpoint = scope === "failures" ? "/admin/events/failures" : "/admin/events";
      const payload = await requestJson<AdminAnalyticsEventsResponse>(`${endpoint}?${query.toString()}`, {
        headers: adminHeaders, signal: requestTicket.controller.signal
      });
      if (!requestScope.isCurrent(requestTicket)) return;
      setEventRecords(payload.items);
      setEventMatchedCount(payload.matchedCount);
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      if (isUnauthorized(error)) {
        expireSession();
      } else {
        setEventsError(errorMessage(error, "运行事件读取失败。"));
      }
    } finally {
      if (requestScope.isCurrent(requestTicket)) setEventsLoading(false);
    }
  }

  async function loadFeedback(filterOverride?: {
    status?: FeedbackStatus | "all";
    type?: FeedbackType | "all";
    keyword?: string;
  }, allowBeforeReady = false) {
    if (!allowBeforeReady && sessionState !== "ready") {
      return;
    }
    const status = filterOverride?.status ?? feedbackStatusFilter;
    const type = filterOverride?.type ?? feedbackTypeFilter;
    const keyword = filterOverride?.keyword ?? feedbackKeyword;
    const query = new URLSearchParams({ limit: "200" });
    if (status !== "all") {
      query.set("status", status);
    }
    if (type !== "all") {
      query.set("type", type);
    }
    if (keyword.trim() !== "") {
      query.set("keyword", keyword.trim());
    }

    setFeedbackLoading(true);
    setFeedbackError("");
    const requestTicket = requestScope.begin('loadFeedback');
    try {
      const payload = await requestJson<{ items: FeedbackRecord[] }>(`/admin/feedback?${query.toString()}`, {
        headers: adminHeaders, signal: requestTicket.controller.signal
      });
      if (!requestScope.isCurrent(requestTicket)) return;
      setFeedback(payload.items);
      setFeedbackStatusDraft(Object.create(null));
      setFeedbackNoteDraft(Object.create(null));
      setFeedbackOwnerDraft(Object.create(null));
      setRevealedContactIds(new Set());
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      if (isUnauthorized(error)) {
        expireSession();
      } else {
        setFeedbackError(errorMessage(error, "反馈列表请求异常。"));
      }
    } finally {
      if (requestScope.isCurrent(requestTicket)) setFeedbackLoading(false);
    }
  }

  async function updateFeedback(item: FeedbackRecord) {
    if (sessionState !== 'ready') return;
    const nextStatus = feedbackStatusDraft[item.id] ?? item.status;
    const note = (feedbackNoteDraft[item.id] ?? item.note ?? "").trim();
    const handledBy = (feedbackOwnerDraft[item.id] ?? item.handledBy ?? "").trim();
    setFeedbackSavingId(item.id);
    setFeedbackHint("");
    setFeedbackError("");
    const requestTicket = requestScope.begin('updateFeedback');
    try {
      const result = await requestJson<{ message: string }>(`/admin/feedback/${encodeURIComponent(item.id)}`, {
        method: "PATCH",
        headers: jsonHeaders(adminHeaders), signal: requestTicket.controller.signal,
        body: JSON.stringify({ status: nextStatus, note, handledBy })
      });
      if (!requestScope.isCurrent(requestTicket)) return;
      setFeedbackHint(`${item.id}：${result.message}`);
      await Promise.all([loadFeedback(), loadDashboard(), loadAudit()]);
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      if (isUnauthorized(error)) {
        expireSession();
      } else {
        setFeedbackError(errorMessage(error, `反馈 ${item.id} 更新失败。`));
      }
    } finally {
      if (requestScope.isCurrent(requestTicket)) setFeedbackSavingId("");
    }
  }

  async function downloadFeedbackAttachment(feedbackId: string, attachment: FeedbackAttachmentRef) {
    if (sessionState !== 'ready') return;
    setFeedbackAttachmentBusyId(attachment.id);
    setFeedbackError("");
    const requestTicket = requestScope.begin('downloadFeedbackAttachment');
    try {
      const blob = await requestBlob(
        `/admin/feedback/${encodeURIComponent(feedbackId)}/attachments/${encodeURIComponent(attachment.id)}`,
        { headers: adminHeaders, signal: requestTicket.controller.signal }
      );
      if (!requestScope.isCurrent(requestTicket)) return;
      const objectUrl = URL.createObjectURL(blob);
      const anchor = document.createElement("a");
      anchor.href = objectUrl;
      anchor.download = attachment.fileName;
      anchor.rel = "noopener";
      anchor.click();
      window.setTimeout(() => URL.revokeObjectURL(objectUrl), 30_000);
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      if (isUnauthorized(error)) {
        expireSession();
      } else {
        setFeedbackError(errorMessage(error, `附件 ${attachment.fileName} 下载失败。`));
      }
    } finally {
      if (requestScope.isCurrent(requestTicket)) setFeedbackAttachmentBusyId("");
    }
  }

  async function deleteFeedbackAttachment(feedbackId: string, attachment: FeedbackAttachmentRef) {
    if (sessionState !== 'ready') return;
    if (!window.confirm(`确认永久删除附件“${attachment.fileName}”？删除后无法恢复。`)) {
      return;
    }
    setFeedbackAttachmentBusyId(attachment.id);
    setFeedbackError("");
    setFeedbackHint("");
    const requestTicket = requestScope.begin('deleteFeedbackAttachment');
    try {
      await requestJson<{ deletedAt: string }>(
        `/admin/feedback/${encodeURIComponent(feedbackId)}/attachments/${encodeURIComponent(attachment.id)}`,
        { method: "DELETE", headers: adminHeaders, signal: requestTicket.controller.signal }
      );
      if (!requestScope.isCurrent(requestTicket)) return;
      setFeedbackHint(`${feedbackId}：附件 ${attachment.fileName} 已永久删除。`);
      await Promise.all([loadFeedback(), loadAudit()]);
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      if (isUnauthorized(error)) {
        expireSession();
      } else {
        setFeedbackError(errorMessage(error, `附件 ${attachment.fileName} 删除失败。`));
      }
    } finally {
      if (requestScope.isCurrent(requestTicket)) setFeedbackAttachmentBusyId("");
    }
  }

  async function loadRemoteConfig() {
    const requestScope = publicRequestScope;
    setConfigLoading(true);
    setConfigError("");
    const requestTicket = requestScope.begin('loadRemoteConfig');
    try {
      const config = await requestJson<RemoteConfig>("/config", { signal: requestTicket.controller.signal });
      if (!requestScope.isCurrent(requestTicket)) return;
      setRemoteConfig(config);
      setConfigDraft(createConfigDraft(config));
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      setConfigError(errorMessage(error, "远程配置读取失败，请确认后端服务已启动。"));
    } finally {
      if (requestScope.isCurrent(requestTicket)) setConfigLoading(false);
    }
  }

  function prepareConfigPublish() {
    if (sessionState !== "ready") {
      setConfigError("发布远程配置前，请先使用管理员口令连接。读取配置不需要口令。");
      return;
    }
    if (remoteConfig === null || configDraft === null) {
      setConfigError("尚未读取到可编辑的远程配置。");
      return;
    }

    const parsed = parseConfigDraft(configDraft);
    if (typeof parsed === "string") {
      setConfigError(parsed);
      return;
    }
    const pending = buildConfigUpdate(remoteConfig, parsed);
    if (pending === null) {
      setConfigError("");
      setConfigHint("当前配置没有变更，无需发布。");
      return;
    }
    setConfigError("");
    setConfigHint("");
    setPendingConfigPublish(pending);
  }

  async function confirmConfigPublish() {
    if (pendingConfigPublish === null || sessionState !== 'ready') {
      return;
    }
    setConfigSaving(true);
    setConfigError("");
    const requestTicket = requestScope.begin('confirmConfigPublish');
    try {
      const result = await requestJson<RemoteConfigResponse>("/admin/config", {
        method: "POST",
        headers: jsonHeaders(adminHeaders), signal: requestTicket.controller.signal,
        body: JSON.stringify(pendingConfigPublish.update)
      });
      if (!requestScope.isCurrent(requestTicket)) return;
      setPendingConfigPublish(null);
      setConfigHint(`配置 v${result.version} 已发布，生效时间 ${formatDateTime(result.updatedAt)}。`);
      await Promise.all([loadRemoteConfig(), loadAudit()]);
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      if (isUnauthorized(error)) {
        setPendingConfigPublish(null);
        expireSession();
      } else if (error instanceof ApiError && error.status === 409) {
        setPendingConfigPublish(null);
        await loadRemoteConfig();
        if (!requestScope.isCurrent(requestTicket)) return;
        setConfigError("线上配置版本已被其他管理员更新，页面已刷新。请重新核对差异后再发布。");
      } else {
        setConfigError(errorMessage(error, "远程配置发布失败。"));
      }
    } finally {
      if (requestScope.isCurrent(requestTicket)) setConfigSaving(false);
    }
  }

  async function inspectEntitlement(event?: FormEvent) {
    event?.preventDefault();
    const request = buildEntitlementQuery(entitlementQuery);
    if (request === null) {
      setEntitlementError("设备标识、用户标识或匿名设备标识至少填写一项，且长度不少于 3 个字符。");
      return;
    }
    await inspectEntitlementRequest(request);
  }

  async function inspectEntitlementRequest(request: AdminEntitlementQueryRequest, successHint?: string) {
    if (sessionState !== 'ready') return;
    setEntitlementLoading(true);
    setEntitlementError("");
    setEntitlementHint("");
    setEntitlementInspection(null);
    const requestTicket = requestScope.begin('inspectEntitlementRequest');
    try {
      const payload = await requestJson<EntitlementInspectResponse>("/admin/entitlements/inspect", {
        method: "POST",
        headers: jsonHeaders(adminHeaders), signal: requestTicket.controller.signal,
        body: JSON.stringify(request)
      });
      if (!requestScope.isCurrent(requestTicket)) return;
      const safeInspection = sanitizeEntitlementInspection(payload);
      setEntitlementInspection(safeInspection);
      setEntitlementHint(successHint ?? "已读取服务端权益记录。签名令牌不会在后台页面显示或留存。");
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      if (isUnauthorized(error)) {
        expireSession();
      } else if (error instanceof ApiError && error.status === 404) {
        setEntitlementError("未找到匹配的权益记录。请核对查询标识，或在下方发放短期权益。");
      } else {
        setEntitlementError(errorMessage(error, "权益查询失败。"));
      }
    } finally {
      if (requestScope.isCurrent(requestTicket)) setEntitlementLoading(false);
    }
  }

  function useInspectionForGrant() {
    const grant = entitlementInspection?.grantRecord;
    if (grant === undefined) {
      return;
    }
    setGrantDraft({
      deviceId: grant.deviceId,
      userId: grant.userId ?? "",
      anonymousDeviceId: grant.anonymousDeviceId ?? "",
      plan: grant.plan,
      reason: "",
      expiresAtLocal: grant.expiresAt === undefined ? "" : toDateTimeLocal(grant.expiresAt)
    });
  }

  function prepareGrant() {
    if (sessionState !== "ready") {
      setEntitlementError("发放权益前，请先使用管理员口令连接。 ");
      return;
    }
    const validation = validateGrantDraft(grantDraft);
    if (typeof validation === "string") {
      setEntitlementError(validation);
      return;
    }
    setEntitlementError("");
    setEntitlementHint("");
    setPendingGrant(validation);
  }

  async function confirmGrant() {
    if (pendingGrant === null || sessionState !== 'ready') {
      return;
    }
    const request = pendingGrant.request;
    setGrantSaving(true);
    setEntitlementError("");
    const requestTicket = requestScope.begin('confirmGrant');
    try {
      const payload = await requestJson<SignedEntitlementToken>("/admin/entitlements/grant", {
        method: "POST",
        headers: jsonHeaders(adminHeaders), signal: requestTicket.controller.signal,
        body: JSON.stringify(request)
      });
      if (!requestScope.isCurrent(requestTicket)) return;
      setPendingGrant(null);
      const successHint = `${planLabel(payload.plan)} 已写入服务端，权益版本 ${payload.entitlementVersion}。签名令牌未在页面显示。`;
      const query: AdminEntitlementQueryRequest = { deviceId: request.deviceId };
      if (request.userId !== undefined) {
        query.userId = request.userId;
      }
      if (request.anonymousDeviceId !== undefined) {
        query.anonymousDeviceId = request.anonymousDeviceId;
      }
      await Promise.all([inspectEntitlementRequest(query, successHint), loadAudit()]);
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      if (isUnauthorized(error)) {
        setPendingGrant(null);
        expireSession();
      } else {
        setEntitlementError(errorMessage(error, "权益操作失败。"));
      }
    } finally {
      if (requestScope.isCurrent(requestTicket)) setGrantSaving(false);
    }
  }

  async function loadAudit(limitOverride?: number, allowBeforeReady = false) {
    if (!allowBeforeReady && sessionState !== "ready") {
      return;
    }
    const limit = limitOverride ?? auditLimit;
    setAuditLoading(true);
    setAuditError("");
    const requestTicket = requestScope.begin('loadAudit');
    try {
      const payload = await requestJson<{ items: AdminAuditRecord[] }>(`/admin/audit?limit=${limit}`, {
        headers: adminHeaders, signal: requestTicket.controller.signal
      });
      if (!requestScope.isCurrent(requestTicket)) return;
      setAuditRecords(payload.items);
    } catch (error) {
      if (!requestScope.isCurrent(requestTicket)) return;
      if (isUnauthorized(error)) {
        expireSession();
      } else {
        setAuditError(errorMessage(error, "审计日志读取失败。"));
      }
    } finally {
      if (requestScope.isCurrent(requestTicket)) setAuditLoading(false);
    }
  }

  function refreshActiveSection() {
    if (activeSection === "dashboard") {
      void loadDashboard();
    } else if (activeSection === "events") {
      void loadEvents();
    } else if (activeSection === "feedback") {
      void loadFeedback();
    } else if (activeSection === "config") {
      void loadRemoteConfig();
    } else if (activeSection === "audit") {
      void loadAudit();
    }
  }

  const currentSection = sections.find((item) => item.id === activeSection) ?? sections[0]!;
  const sectionLocked = currentSection.protected && sessionState !== "ready";

  return (
    <main className="app-shell">
      <header className="topbar">
        <div className="brand-block">
          <span className="brand-mark" aria-hidden="true">L</span>
          <div>
            <p className="eyebrow">Lumen</p>
            <h1>运维后台</h1>
            <p className="brand-note">真实数据、权益支持与发布控制</p>
          </div>
        </div>

        <div className="session-panel">
          <label htmlFor="admin-token-input">
            管理员口令
            <span>仅保存在当前页面内存</span>
          </label>
          <div className="session-controls">
            <input
              id="admin-token-input"
              aria-label="管理员口令"
              autoComplete="off"
              onChange={handleAdminTokenChange}
              placeholder="输入服务端 ADMIN_TOKEN"
              spellCheck={false}
              type="password"
              value={adminToken}
            />
            <button
              className="primary-button"
              disabled={sessionState === "checking"}
              onClick={() => { void connectAdminSession(); }}
              type="button"
            >
              {sessionState === "checking" ? "连接中…" : sessionState === "ready" ? "重新校验" : "连接后台"}
            </button>
          </div>
          <div className={`session-status ${sessionState}`} role="status">
            <span aria-hidden="true" />
            {sessionState === "ready"
              ? "管理员会话已连接"
              : sessionState === "checking"
                ? "正在校验口令"
                : sessionState === "invalid"
                  ? "口令校验失败"
                  : "尚未连接"}
          </div>
          {connectionError !== "" ? <p className="inline-error">{connectionError}</p> : null}
        </div>
      </header>

      <nav className="section-nav" aria-label="运维模块" role="tablist">
        {sections.map((item) => (
          <button
            aria-selected={activeSection === item.id}
            className={activeSection === item.id ? "active" : ""}
            key={item.id}
            onClick={() => setActiveSection(item.id)}
            role="tab"
            type="button"
          >
            {item.label}
            {item.protected && sessionState !== "ready" ? <span className="lock-dot" aria-label="需要管理员口令">锁</span> : null}
          </button>
        ))}
      </nav>

      <section className="workspace" role="tabpanel">
        <div className="workspace-heading">
          <div>
            <p className="eyebrow">{currentSection.protected ? "管理权限" : "公开读取 · 管理权限发布"}</p>
            <h2>{currentSection.label}</h2>
          </div>
          {activeSection !== "entitlements" ? (
            <button
              className="quiet-button"
              disabled={(currentSection.protected && sessionState !== "ready") || summaryLoading || eventsLoading || feedbackLoading || configLoading || auditLoading}
              onClick={refreshActiveSection}
              type="button"
            >
              刷新当前页
            </button>
          ) : null}
        </div>

        {sectionLocked ? (
          <LockedPanel />
        ) : activeSection === "dashboard" ? (
          <DashboardPanel summary={summary} loading={summaryLoading} error={summaryError} />
        ) : activeSection === "events" ? (
          <EventsPanel
            records={eventRecords}
            matchedCount={eventMatchedCount}
            loading={eventsLoading}
            error={eventsError}
            scope={eventScope}
            nameFilter={eventNameFilter}
            stageFilter={eventStageFilter}
            workflowFilter={eventWorkflowFilter}
            limit={eventLimit}
            onScopeChange={(scope) => {
              setEventScope(scope);
              setEventNameFilter("all");
            }}
            onNameFilterChange={setEventNameFilter}
            onStageFilterChange={setEventStageFilter}
            onWorkflowFilterChange={setEventWorkflowFilter}
            onLimitChange={setEventLimit}
            onFilterSubmit={(event) => { event.preventDefault(); void loadEvents(); }}
          />
        ) : activeSection === "feedback" ? (
          <FeedbackPanel
            feedback={feedback}
            loading={feedbackLoading}
            error={feedbackError}
            hint={feedbackHint}
            statusFilter={feedbackStatusFilter}
            typeFilter={feedbackTypeFilter}
            keyword={feedbackKeyword}
            statusDraft={feedbackStatusDraft}
            noteDraft={feedbackNoteDraft}
            ownerDraft={feedbackOwnerDraft}
            savingId={feedbackSavingId}
            attachmentBusyId={feedbackAttachmentBusyId}
            revealedContactIds={revealedContactIds}
            onStatusFilterChange={setFeedbackStatusFilter}
            onTypeFilterChange={setFeedbackTypeFilter}
            onKeywordChange={setFeedbackKeyword}
            onFilterSubmit={(event) => { event.preventDefault(); void loadFeedback(); }}
            onStatusDraftChange={(id, status) => setFeedbackStatusDraft((current) => ({ ...current, [id]: status }))}
            onNoteDraftChange={(id, note) => setFeedbackNoteDraft((current) => ({ ...current, [id]: note }))}
            onOwnerDraftChange={(id, owner) => setFeedbackOwnerDraft((current) => ({ ...current, [id]: owner }))}
            onToggleContact={(id) => setRevealedContactIds((current) => toggleSetValue(current, id))}
            onSave={(item) => { void updateFeedback(item); }}
            onDownloadAttachment={(feedbackId, attachment) => { void downloadFeedbackAttachment(feedbackId, attachment); }}
            onDeleteAttachment={(feedbackId, attachment) => { void deleteFeedbackAttachment(feedbackId, attachment); }}
          />
        ) : activeSection === "entitlements" ? (
          <EntitlementsPanel
            query={entitlementQuery}
            inspection={entitlementInspection}
            loading={entitlementLoading}
            error={entitlementError}
            hint={entitlementHint}
            grantDraft={grantDraft}
            grantSaving={grantSaving}
            onQueryChange={setEntitlementQuery}
            onInspect={(event) => { void inspectEntitlement(event); }}
            onUseInspection={useInspectionForGrant}
            onGrantDraftChange={setGrantDraft}
            onPrepareGrant={prepareGrant}
          />
        ) : activeSection === "config" ? (
          <ConfigPanel
            remoteConfig={remoteConfig}
            draft={configDraft}
            loading={configLoading}
            saving={configSaving}
            error={configError}
            hint={configHint}
            canPublish={sessionState === "ready"}
            onDraftChange={setConfigDraft}
            onReset={() => {
              if (remoteConfig !== null) {
                setConfigDraft(createConfigDraft(remoteConfig));
                setConfigError("");
                setConfigHint("已恢复为当前线上配置，尚未发布任何变更。");
              }
            }}
            onPreparePublish={prepareConfigPublish}
          />
        ) : (
          <AuditPanel
            records={visibleAuditRecords}
            total={auditRecords?.length ?? null}
            loading={auditLoading}
            error={auditError}
            limit={auditLimit}
            actionFilter={auditActionFilter}
            onLimitChange={(nextLimit) => {
              setAuditLimit(nextLimit);
              void loadAudit(nextLimit);
            }}
            onActionFilterChange={setAuditActionFilter}
          />
        )}
      </section>

      {pendingConfigPublish !== null ? (
        <ConfirmationDialog
          title="确认发布远程配置"
          description="发布后客户端下次拉取配置时即可生效。该操作会写入审计日志。"
          lines={pendingConfigPublish.changes}
          confirmLabel={configSaving ? "发布中…" : "确认发布"}
          destructive={false}
          busy={configSaving}
          onCancel={() => setPendingConfigPublish(null)}
          onConfirm={() => { void confirmConfigPublish(); }}
        />
      ) : null}

      {pendingGrant !== null ? (
        <ConfirmationDialog
          title={pendingGrant.request.plan === "free" ? "确认重置设备权益" : "确认发放短期权益"}
          description={pendingGrant.request.plan === "free"
            ? "该设备现有绑定权益会被移除并重置为 Free。操作无法在当前接口中一键撤回。"
            : "权益会立即写入服务端，并产生新的短期签名权益版本。"}
          lines={pendingGrant.summary}
          confirmLabel={grantSaving ? "提交中…" : pendingGrant.request.plan === "free" ? "确认重置" : "确认发放"}
          destructive={pendingGrant.request.plan === "free"}
          busy={grantSaving}
          onCancel={() => setPendingGrant(null)}
          onConfirm={() => { void confirmGrant(); }}
        />
      ) : null}
    </main>
  );
}

function DashboardPanel({
  summary,
  loading,
  error
}: {
  summary: DashboardSummary | null;
  loading: boolean;
  error: string;
}) {
  const metrics: Array<{ label: string; value: number | null; note?: string; tone?: "warning" | "positive" }> = [
    { label: "渠道下载量", value: summary?.downloads ?? null, note: "未接入可信渠道数据源" },
    { label: "今日活跃设备", value: summary?.dau ?? null },
    { label: "近 7 日活跃设备", value: summary?.wau ?? null },
    { label: "反馈总数", value: summary?.feedbackCount ?? null },
    { label: "待处理反馈", value: summary?.openFeedbackCount ?? null, tone: "warning" },
    { label: "崩溃事件", value: summary?.crashCount ?? null, tone: "warning" },
    { label: "RAW 导入失败", value: summary?.rawImportFailures ?? null, tone: "warning" },
    { label: "风光任务失败", value: summary?.workflowFailures ?? null, tone: "warning" },
    { label: "保存交付失败", value: summary?.deliveryFailures ?? null, tone: "warning" },
    { label: "Pro 试用", value: summary?.proTrials ?? null },
    { label: "Pro 转化", value: summary?.proConversions ?? null, tone: "positive" }
  ];

  return (
    <div className="stack">
      {loading && summary === null ? <LoadingBlock label="正在读取真实运营指标…" /> : null}
      {error !== "" ? <Notice tone="error">{error}</Notice> : null}
      <div className="metric-grid" aria-label="核心数据">
        {metrics.map((metric) => (
          <article className={`metric-card ${metric.tone ?? ""}`} key={metric.label}>
            <span>{metric.label}</span>
            <strong>{metric.value === null ? "—" : metric.value.toLocaleString("zh-CN")}</strong>
            {metric.note !== undefined ? <small>{metric.note}</small> : null}
          </article>
        ))}
      </div>
      <Notice tone="info">
        看板只展示后端已落盘的统计事件；下载量在接入应用市场渠道数据前明确保持为 0，不使用启动次数代替。
      </Notice>
    </div>
  );
}

interface EventsPanelProps {
  records: AdminAnalyticsEventItem[] | null;
  matchedCount: number | null;
  loading: boolean;
  error: string;
  scope: EventScope;
  nameFilter: AnalyticsEventName | "all";
  stageFilter: AnalyticsEventStage | "all";
  workflowFilter: AnalyticsWorkflowKind | "all";
  limit: number;
  onScopeChange: (scope: EventScope) => void;
  onNameFilterChange: (name: AnalyticsEventName | "all") => void;
  onStageFilterChange: (stage: AnalyticsEventStage | "all") => void;
  onWorkflowFilterChange: (kind: AnalyticsWorkflowKind | "all") => void;
  onLimitChange: (limit: number) => void;
  onFilterSubmit: (event: FormEvent) => void;
}

function EventsPanel(props: EventsPanelProps) {
  const availableNames = props.scope === "failures"
    ? failureEventNames
    : Object.keys(analyticsEventLabels) as AnalyticsEventName[];
  return (
    <div className="stack">
      <form className="filter-bar event-filters" onSubmit={props.onFilterSubmit}>
        <label>
          范围
          <select value={props.scope} onChange={(event) => props.onScopeChange(event.target.value as EventScope)}>
            <option value="all">最近全部事件</option>
            <option value="failures">最近失败事件</option>
          </select>
        </label>
        <label>
          事件
          <select value={props.nameFilter} onChange={(event) => props.onNameFilterChange(event.target.value as AnalyticsEventName | "all")}>
            <option value="all">全部事件</option>
            {availableNames.map((name) => <option key={name} value={name}>{analyticsEventLabels[name]}</option>)}
          </select>
        </label>
        <label>
          阶段
          <select value={props.stageFilter} onChange={(event) => props.onStageFilterChange(event.target.value as AnalyticsEventStage | "all")}>
            <option value="all">全部阶段</option>
            {(Object.keys(analyticsStageLabels) as AnalyticsEventStage[]).map((stage) => (
              <option key={stage} value={stage}>{analyticsStageLabels[stage]}</option>
            ))}
          </select>
        </label>
        <label>
          风光流程
          <select value={props.workflowFilter} onChange={(event) => props.onWorkflowFilterChange(event.target.value as AnalyticsWorkflowKind | "all")}>
            <option value="all">全部流程</option>
            {(Object.keys(workflowKindLabels) as AnalyticsWorkflowKind[]).map((kind) => (
              <option key={kind} value={kind}>{workflowKindLabels[kind]}</option>
            ))}
          </select>
        </label>
        <label>
          最近记录数
          <select value={props.limit} onChange={(event) => props.onLimitChange(Number(event.target.value))}>
            {[50, 100, 200, 500].map((limit) => <option key={limit} value={limit}>{limit} 条</option>)}
          </select>
        </label>
        <button className="primary-button" disabled={props.loading} type="submit">
          {props.loading ? "查询中…" : "查询"}
        </button>
      </form>

      <Notice tone="info">
        事件接口只返回时间、设备类型、事件分类、阶段、风光流程与失败类别；匿名设备标识、文件路径、URI、原图和项目正文不会下发到后台页面。
      </Notice>
      {props.error !== "" ? <Notice tone="error">{props.error}</Notice> : null}
      {props.loading && props.records === null ? <LoadingBlock label="正在读取运行事件…" /> : null}
      {props.records !== null ? (
        props.records.length === 0 ? (
          <EmptyState title="没有匹配的运行事件" description="请调整时间范围或筛选条件后重试。" />
        ) : (
          <section className="panel-section">
            <div className="section-heading-row">
              <div>
                <h3>{props.scope === "failures" ? "失败事件" : "最近事件"}</h3>
                <p>匹配 {props.matchedCount ?? "—"} 条，本页按最新优先显示 {props.records.length} 条。</p>
              </div>
            </div>
            <div className="table-wrap">
              <table className="event-table">
                <thead>
                  <tr><th>时间</th><th>设备类型</th><th>事件</th><th>阶段</th><th>风光流程</th><th>失败类别</th></tr>
                </thead>
                <tbody>
                  {props.records.map((item, index) => (
                    <tr key={`${item.occurredAt}-${item.name}-${index}`}>
                      <td>{formatDateTime(item.occurredAt)}</td>
                      <td>{deviceTypeLabel(item.deviceType)}</td>
                      <td>
                        <span className={`event-name ${isFailureEvent(item.name) ? "failed" : ""}`}>{analyticsEventLabels[item.name]}</span>
                        <small className="event-version">v{item.appVersion}</small>
                      </td>
                      <td>{item.stage === undefined ? <span className="muted">—</span> : analyticsStageLabels[item.stage]}</td>
                      <td>{item.workflowKind === undefined ? <span className="muted">—</span> : workflowKindLabels[item.workflowKind]}</td>
                      <td>{item.failureCategory === undefined
                        ? <span className="muted">—</span>
                        : <span className="failure-category">{failureCategoryLabels[item.failureCategory] ?? "未分类"}</span>}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </section>
        )
      ) : null}
    </div>
  );
}

interface FeedbackPanelProps {
  feedback: FeedbackRecord[] | null;
  loading: boolean;
  error: string;
  hint: string;
  statusFilter: FeedbackStatus | "all";
  typeFilter: FeedbackType | "all";
  keyword: string;
  statusDraft: Record<string, FeedbackStatus>;
  noteDraft: Record<string, string>;
  ownerDraft: Record<string, string>;
  savingId: string;
  attachmentBusyId: string;
  revealedContactIds: Set<string>;
  onStatusFilterChange: (status: FeedbackStatus | "all") => void;
  onTypeFilterChange: (type: FeedbackType | "all") => void;
  onKeywordChange: (keyword: string) => void;
  onFilterSubmit: (event: FormEvent) => void;
  onStatusDraftChange: (id: string, status: FeedbackStatus) => void;
  onNoteDraftChange: (id: string, note: string) => void;
  onOwnerDraftChange: (id: string, owner: string) => void;
  onToggleContact: (id: string) => void;
  onSave: (item: FeedbackRecord) => void;
  onDownloadAttachment: (feedbackId: string, attachment: FeedbackAttachmentRef) => void;
  onDeleteAttachment: (feedbackId: string, attachment: FeedbackAttachmentRef) => void;
}

function FeedbackPanel(props: FeedbackPanelProps) {
  return (
    <div className="stack">
      <form className="filter-bar" onSubmit={props.onFilterSubmit}>
        <label>
          状态
          <select
            value={props.statusFilter}
            onChange={(event) => props.onStatusFilterChange(event.target.value as FeedbackStatus | "all")}
          >
            {feedbackStatusOptions.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}
          </select>
        </label>
        <label>
          类型
          <select
            value={props.typeFilter}
            onChange={(event) => props.onTypeFilterChange(event.target.value as FeedbackType | "all")}
          >
            {feedbackTypeOptions.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}
          </select>
        </label>
        <label className="grow-field">
          关键词
          <input
            maxLength={200}
            onChange={(event) => props.onKeywordChange(event.target.value)}
            placeholder="反馈编号、标题、描述、处理人"
            type="search"
            value={props.keyword}
          />
        </label>
        <button className="primary-button" disabled={props.loading} type="submit">
          {props.loading ? "查询中…" : "查询"}
        </button>
      </form>

      {props.hint !== "" ? <Notice tone="success">{props.hint}</Notice> : null}
      {props.error !== "" ? <Notice tone="error">{props.error}</Notice> : null}
      {props.loading && props.feedback === null ? <LoadingBlock label="正在读取反馈…" /> : null}

      {props.feedback !== null ? (
        <div className="panel-section">
          <div className="section-heading-row">
            <div>
              <h3>反馈记录</h3>
              <p>当前查询返回 {props.feedback.length} 条，联系方式默认脱敏。</p>
            </div>
          </div>
          {props.feedback.length === 0 ? (
            <EmptyState title="没有匹配的反馈" description="请调整状态、类型或关键词后重试。" />
          ) : (
            <div className="feedback-list">
              {props.feedback.map((item) => {
                const status = props.statusDraft[item.id] ?? item.status;
                const note = props.noteDraft[item.id] ?? item.note ?? "";
                const owner = props.ownerDraft[item.id] ?? item.handledBy ?? "";
                const contactVisible = props.revealedContactIds.has(item.id);
                const attachments = item.attachmentRefs ?? [];
                return (
                  <article className="feedback-card" key={item.id}>
                    <div className="feedback-content">
                      <div className="record-title-line">
                        <span className={`status-badge status-${item.status}`}>{feedbackStatusLabel(item.status)}</span>
                        <span className="type-badge">{feedbackTypeLabel(item.type)}</span>
                        <code>{item.id}</code>
                      </div>
                      <h4>{item.title}</h4>
                      <p className="description-text">{item.description}</p>
                      <dl className="record-meta">
                        <div><dt>提交时间</dt><dd>{formatDateTime(item.createdAt)}</dd></div>
                        <div><dt>客户端</dt><dd>{item.appVersion} · {deviceTypeLabel(item.deviceType)} · {item.systemVersion}</dd></div>
                        <div>
                          <dt>联系方式</dt>
                          <dd>
                            {item.contact === undefined
                              ? "未提供"
                              : contactVisible
                                ? item.contact
                                : maskContact(item.contact)}
                            {item.contact !== undefined ? (
                              <button className="text-button" onClick={() => props.onToggleContact(item.id)} type="button">
                                {contactVisible ? "隐藏" : "显示"}
                              </button>
                            ) : null}
                          </dd>
                        </div>
                        <div><dt>用户标识</dt><dd>{item.userId === undefined ? "未登录" : maskIdentifier(item.userId)}</dd></div>
                      </dl>
                      <section className="feedback-attachments" aria-label="反馈附件">
                        <div className="attachment-heading">
                          <h5>附件</h5>
                          <span>{attachments.length} 个</span>
                        </div>
                        {attachments.length === 0 ? (
                          <p>{item.includeDiagnosticLog || item.includeScreenshotHint
                            ? "旧版本只记录了授权意愿，服务端未收到附件。"
                            : "用户没有选择上传附件。"}</p>
                        ) : (
                          <ul>
                            {attachments.map((attachment) => {
                              const busy = props.attachmentBusyId === attachment.id;
                              return (
                                <li key={attachment.id}>
                                  <div>
                                    <strong>{feedbackAttachmentKindLabel(attachment.kind)}</strong>
                                    <span>{attachment.fileName}</span>
                                    <small>{attachment.mediaType} · {formatByteSize(attachment.byteLength)} · SHA-256 {attachment.sha256.substring(0, 12)}…</small>
                                  </div>
                                  <div className="attachment-actions">
                                    <button
                                      className="text-button"
                                      disabled={busy}
                                      onClick={() => props.onDownloadAttachment(item.id, attachment)}
                                      type="button"
                                    >
                                      {busy ? "处理中…" : "下载"}
                                    </button>
                                    <button
                                      className="text-button danger-text"
                                      disabled={busy}
                                      onClick={() => props.onDeleteAttachment(item.id, attachment)}
                                      type="button"
                                    >
                                      永久删除
                                    </button>
                                  </div>
                                </li>
                              );
                            })}
                          </ul>
                        )}
                      </section>
                    </div>
                    <div className="record-editor">
                      <label>
                        处理状态
                        <select
                          onChange={(event) => props.onStatusDraftChange(item.id, event.target.value as FeedbackStatus)}
                          value={status}
                        >
                          {feedbackStatusOptions.filter((option) => option.value !== "all").map((option) => (
                            <option key={option.value} value={option.value}>{option.label}</option>
                          ))}
                        </select>
                      </label>
                      <label>
                        处理人
                        <input
                          maxLength={160}
                          onChange={(event) => props.onOwnerDraftChange(item.id, event.target.value)}
                          placeholder="可清空"
                          value={owner}
                        />
                      </label>
                      <label className="full-field">
                        处理备注
                        <textarea
                          maxLength={4000}
                          onChange={(event) => props.onNoteDraftChange(item.id, event.target.value)}
                          placeholder="记录排查结论或需要用户补充的信息；可清空"
                          rows={3}
                          value={note}
                        />
                      </label>
                      <div className="editor-actions">
                        <span>最近更新：{formatDateTime(item.updatedAt)}</span>
                        <button
                          className="primary-button"
                          disabled={props.savingId === item.id}
                          onClick={() => props.onSave(item)}
                          type="button"
                        >
                          {props.savingId === item.id ? "保存中…" : "保存处理结果"}
                        </button>
                      </div>
                    </div>
                  </article>
                );
              })}
            </div>
          )}
        </div>
      ) : null}
    </div>
  );
}

interface EntitlementsPanelProps {
  query: EntitlementQueryDraft;
  inspection: EntitlementInspection | null;
  loading: boolean;
  error: string;
  hint: string;
  grantDraft: EntitlementGrantDraft;
  grantSaving: boolean;
  onQueryChange: (query: EntitlementQueryDraft) => void;
  onInspect: (event: FormEvent) => void;
  onUseInspection: () => void;
  onGrantDraftChange: (draft: EntitlementGrantDraft) => void;
  onPrepareGrant: () => void;
}

function EntitlementsPanel(props: EntitlementsPanelProps) {
  const isFreeReset = props.grantDraft.plan === "free";
  return (
    <div className="two-column-layout">
      <div className="stack">
        <section className="panel-section">
          <div className="section-heading-row">
            <div>
              <h3>查询权益</h3>
              <p>至少填写一个标识。结果只展示业务字段，不展示服务端签名。</p>
            </div>
          </div>
          <form className="form-grid" onSubmit={props.onInspect}>
            <IdentifierFields value={props.query} onChange={props.onQueryChange} />
            <div className="form-actions full-field">
              <button className="primary-button" disabled={props.loading} type="submit">
                {props.loading ? "查询中…" : "查询服务端权益"}
              </button>
            </div>
          </form>
          {props.error !== "" ? <Notice tone="error">{props.error}</Notice> : null}
          {props.hint !== "" ? <Notice tone="success">{props.hint}</Notice> : null}
        </section>

        {props.inspection !== null ? (
          <section className="panel-section entitlement-result">
            <div className="section-heading-row">
              <div>
                <p className="eyebrow">服务端记录</p>
                <h3>{planLabel(props.inspection.plan)}</h3>
              </div>
              <button className="quiet-button" onClick={props.onUseInspection} type="button">带入权益操作</button>
            </div>
            <dl className="summary-list">
              <div><dt>设备标识</dt><dd><code>{maskIdentifier(props.inspection.deviceId)}</code></dd></div>
              <div><dt>用户标识</dt><dd>{props.inspection.userId === undefined ? "未绑定" : <code>{maskIdentifier(props.inspection.userId)}</code>}</dd></div>
              <div><dt>匿名设备标识</dt><dd>{props.inspection.anonymousDeviceId === undefined ? "未绑定" : <code>{maskIdentifier(props.inspection.anonymousDeviceId)}</code>}</dd></div>
              <div><dt>权益版本</dt><dd>v{props.inspection.entitlementVersion}</dd></div>
              <div><dt>令牌有效期</dt><dd>{formatDateTime(props.inspection.expiresAt)}</dd></div>
              <div><dt>补偿记录到期</dt><dd>{props.inspection.grantRecord.expiresAt === undefined ? "长期 / 未设置" : formatDateTime(props.inspection.grantRecord.expiresAt)}</dd></div>
              <div><dt>风险状态</dt><dd>{riskStateLabel(props.inspection.riskState)}</dd></div>
              <div><dt>发放原因</dt><dd>{props.inspection.grantRecord.reason ?? "未记录"}</dd></div>
              <div><dt>功能项</dt><dd>{props.inspection.features.join("、")}</dd></div>
              <div><dt>资源限制</dt><dd>{formatLimits(props.inspection.limits)}</dd></div>
            </dl>
          </section>
        ) : null}
      </div>

      <section className="panel-section">
        <div className="section-heading-row">
          <div>
            <h3>短期权益支持</h3>
            <p>Pro / 教育权益必须绑定登录用户，且补偿期限最多 30 天。</p>
          </div>
        </div>
        <div className="form-grid">
          <label className="full-field">
            权益操作
            <select
              onChange={(event) => props.onGrantDraftChange({ ...props.grantDraft, plan: event.target.value as SubscriptionPlan })}
              value={props.grantDraft.plan}
            >
              {planOptions.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}
            </select>
          </label>
          <IdentifierFields value={props.grantDraft} onChange={(next) => props.onGrantDraftChange({ ...props.grantDraft, ...next })} />
          {!isFreeReset ? (
            <label className="full-field">
              补偿到期时间
              <input
                max={toDateTimeLocal(new Date(Date.now() + 30 * 24 * 60 * 60_000).toISOString())}
                min={toDateTimeLocal(new Date(Date.now() + 60_000).toISOString())}
                onChange={(event) => props.onGrantDraftChange({ ...props.grantDraft, expiresAtLocal: event.target.value })}
                type="datetime-local"
                value={props.grantDraft.expiresAtLocal}
              />
              <span className="field-help">按当前浏览器时区输入，提交时转换为 ISO 时间。</span>
            </label>
          ) : (
            <Notice tone="warning">
              Free 操作按设备重置：提交时不会携带上方用户或匿名标识，该设备现有绑定权益会被清除。
            </Notice>
          )}
          <label className="full-field">
            操作原因
            <textarea
              maxLength={500}
              minLength={3}
              onChange={(event) => props.onGrantDraftChange({ ...props.grantDraft, reason: event.target.value })}
              placeholder="至少 3 个字符；将写入审计日志"
              rows={4}
              value={props.grantDraft.reason}
            />
          </label>
          <div className="form-actions full-field">
            <button
              className={isFreeReset ? "danger-button" : "primary-button"}
              disabled={props.grantSaving}
              onClick={props.onPrepareGrant}
              type="button"
            >
              {isFreeReset ? "检查并准备重置" : "检查并准备发放"}
            </button>
          </div>
        </div>
      </section>
    </div>
  );
}

function IdentifierFields({
  value,
  onChange
}: {
  value: EntitlementQueryDraft;
  onChange: (value: EntitlementQueryDraft) => void;
}) {
  return (
    <>
      <label className="full-field">
        设备标识
        <input
          maxLength={160}
          onChange={(event) => onChange({ ...value, deviceId: event.target.value })}
          placeholder="deviceId"
          spellCheck={false}
          value={value.deviceId}
        />
      </label>
      <label>
        登录用户标识
        <input
          maxLength={160}
          onChange={(event) => onChange({ ...value, userId: event.target.value })}
          placeholder="userId（Pro 必填）"
          spellCheck={false}
          value={value.userId}
        />
      </label>
      <label>
        匿名设备标识
        <input
          maxLength={160}
          onChange={(event) => onChange({ ...value, anonymousDeviceId: event.target.value })}
          placeholder="anonymousDeviceId"
          spellCheck={false}
          value={value.anonymousDeviceId}
        />
      </label>
    </>
  );
}

interface ConfigPanelProps {
  remoteConfig: RemoteConfig | null;
  draft: ConfigDraft | null;
  loading: boolean;
  saving: boolean;
  error: string;
  hint: string;
  canPublish: boolean;
  onDraftChange: (draft: ConfigDraft) => void;
  onReset: () => void;
  onPreparePublish: () => void;
}

function ConfigPanel(props: ConfigPanelProps) {
  if (props.loading && props.remoteConfig === null) {
    return <LoadingBlock label="正在读取线上配置…" />;
  }
  if (props.remoteConfig === null || props.draft === null) {
    return <Notice tone="error">{props.error || "尚未读取到远程配置。"}</Notice>;
  }

  return (
    <div className="stack">
      <div className="config-version-bar">
        <div>
          <span>当前线上版本</span>
          <strong>v{props.remoteConfig.version}</strong>
        </div>
        <div>
          <span>最后更新</span>
          <strong>{formatDateTime(props.remoteConfig.updatedAt)}</strong>
        </div>
        <div>
          <span>发布权限</span>
          <strong>{props.canPublish ? "已连接管理员" : "仅可读取"}</strong>
        </div>
      </div>
      {props.error !== "" ? <Notice tone="error">{props.error}</Notice> : null}
      {props.hint !== "" ? <Notice tone="success">{props.hint}</Notice> : null}

      <div className="two-column-layout config-layout">
        <section className="panel-section">
          <div className="section-heading-row">
            <div>
              <h3>功能开关</h3>
              <p>开关影响客户端能力可用性；预留能力默认应保持关闭。</p>
            </div>
          </div>
          <div className="toggle-list">
            {(Object.keys(featureFlagLabels) as Array<keyof FeatureFlags>).map((key) => (
              <label className="toggle-row" key={key}>
                <span>
                  <strong>{featureFlagLabels[key].title}</strong>
                  <small>{featureFlagLabels[key].description}</small>
                </span>
                <input
                  checked={props.draft!.featureFlags[key]}
                  onChange={(event) => props.onDraftChange({
                    ...props.draft!,
                    featureFlags: { ...props.draft!.featureFlags, [key]: event.target.checked }
                  })}
                  role="switch"
                  type="checkbox"
                />
              </label>
            ))}
          </div>
        </section>

        <section className="panel-section">
          <div className="section-heading-row">
            <div>
              <h3>Free 计划限制</h3>
              <p>仅允许 0 到 100,000 之间的整数。</p>
            </div>
          </div>
          <div className="form-grid single-column">
            {(Object.keys(planLimitLabels) as Array<keyof PlanLimits>).map((key) => (
              <label key={key}>
                {planLimitLabels[key].title}
                <div className="suffix-input">
                  <input
                    inputMode="numeric"
                    max={100000}
                    min={0}
                    onChange={(event) => props.onDraftChange({
                      ...props.draft!,
                      planLimits: { ...props.draft!.planLimits, [key]: event.target.value }
                    })}
                    type="number"
                    value={props.draft!.planLimits[key]}
                  />
                  <span>{planLimitLabels[key].suffix}</span>
                </div>
              </label>
            ))}
            <label>
              水印文字
              <input
                maxLength={100}
                onChange={(event) => props.onDraftChange({ ...props.draft!, watermarkText: event.target.value })}
                value={props.draft.watermarkText}
              />
              <span className="field-help">最多 100 个字符，可为空。</span>
            </label>
          </div>
        </section>
      </div>

      <CommerceConfigFields
        onChange={(commerce) => props.onDraftChange({ ...props.draft!, commerce })}
        value={props.draft.commerce}
      />

      <div className="sticky-actions">
        <p>{props.canPublish ? "发布前会显示实际差异并要求二次确认。" : "连接管理员口令后才可发布。"}</p>
        <div>
          <button className="quiet-button" disabled={props.saving} onClick={props.onReset} type="button">放弃未发布修改</button>
          <button className="primary-button" disabled={props.saving || !props.canPublish} onClick={props.onPreparePublish} type="button">
            {props.saving ? "发布中…" : "检查并发布"}
          </button>
        </div>
      </div>
    </div>
  );
}

interface AuditPanelProps {
  records: AdminAuditRecord[] | null;
  total: number | null;
  loading: boolean;
  error: string;
  limit: number;
  actionFilter: AdminAuditAction | "all";
  onLimitChange: (limit: number) => void;
  onActionFilterChange: (action: AdminAuditAction | "all") => void;
}

function AuditPanel(props: AuditPanelProps) {
  return (
    <div className="stack">
      <div className="filter-bar audit-filters">
        <label>
          操作类型
          <select value={props.actionFilter} onChange={(event) => props.onActionFilterChange(event.target.value as AdminAuditAction | "all")}>
            <option value="all">全部操作</option>
            {(Object.keys(auditActionLabels) as AdminAuditAction[]).map((action) => (
              <option key={action} value={action}>{auditActionLabels[action]}</option>
            ))}
          </select>
        </label>
        <label>
          最近记录数
          <select value={props.limit} onChange={(event) => props.onLimitChange(Number(event.target.value))}>
            {[50, 100, 200, 500].map((limit) => <option key={limit} value={limit}>{limit} 条</option>)}
          </select>
        </label>
        <p>服务端返回 {props.total ?? "—"} 条，当前显示 {props.records?.length ?? "—"} 条。</p>
      </div>
      {props.error !== "" ? <Notice tone="error">{props.error}</Notice> : null}
      {props.loading && props.records === null ? <LoadingBlock label="正在读取审计日志…" /> : null}
      {props.records !== null ? (
        props.records.length === 0 ? (
          <EmptyState title="没有审计记录" description="请调整时间、操作类型或记录数后重试。" />
        ) : (
          <div className="table-wrap">
            <table>
              <thead>
                <tr><th>时间</th><th>操作</th><th>目标</th><th>操作者</th><th>变更摘要</th></tr>
              </thead>
              <tbody>
                {props.records.map((item) => (
                  <tr key={item.id}>
                    <td>{formatDateTime(item.occurredAt)}</td>
                    <td><span className={`audit-action ${item.action}`}>{auditActionLabels[item.action]}</span></td>
                    <td><code>{maskAuditTarget(item.targetId)}</code></td>
                    <td><code>{maskIdentifier(item.actorId)}</code></td>
                    <td><AuditDetail detail={item.detail} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )
      ) : null}
    </div>
  );
}

function AuditDetail({ detail }: { detail: Record<string, string | number | boolean> }) {
  const entries = Object.entries(detail);
  if (entries.length === 0) {
    return <span className="muted">无附加字段</span>;
  }
  return (
    <ul className="detail-list">
      {entries.map(([key, value]) => (
        <li key={key}>
          <span>{auditDetailLabels[key] ?? key}</span>
          <strong>{formatAuditValue(key, value)}</strong>
        </li>
      ))}
    </ul>
  );
}

function ConfirmationDialog({
  title,
  description,
  lines,
  confirmLabel,
  destructive,
  busy,
  onCancel,
  onConfirm
}: {
  title: string;
  description: string;
  lines: string[];
  confirmLabel: string;
  destructive: boolean;
  busy: boolean;
  onCancel: () => void;
  onConfirm: () => void;
}) {
  return (
    <div className="dialog-backdrop" role="presentation">
      <section aria-describedby="confirmation-description" aria-labelledby="confirmation-title" aria-modal="true" className="confirmation-dialog" role="dialog">
        <p className="eyebrow">二次确认</p>
        <h2 id="confirmation-title">{title}</h2>
        <p id="confirmation-description">{description}</p>
        <ul className="change-list">{lines.map((line) => <li key={line}>{line}</li>)}</ul>
        <div className="dialog-actions">
          <button className="quiet-button" disabled={busy} onClick={onCancel} type="button">返回检查</button>
          <button className={destructive ? "danger-button" : "primary-button"} disabled={busy} onClick={onConfirm} type="button">{confirmLabel}</button>
        </div>
      </section>
    </div>
  );
}

function LockedPanel() {
  return (
    <div className="locked-panel">
      <span aria-hidden="true">锁</span>
      <h3>需要管理员会话</h3>
      <p>在页面右上角输入服务端管理员口令并连接。页面不会把口令写入本地存储，也不会把它显示在日志中。</p>
    </div>
  );
}

function LoadingBlock({ label }: { label: string }) {
  return <div className="loading-block" role="status"><span aria-hidden="true" />{label}</div>;
}

function EmptyState({ title, description }: { title: string; description: string }) {
  return <div className="empty-state"><h3>{title}</h3><p>{description}</p></div>;
}

function Notice({ children, tone }: { children: React.ReactNode; tone: "info" | "success" | "warning" | "error" }) {
  return <div className={`notice ${tone}`} role={tone === "error" ? "alert" : "status"}>{children}</div>;
}

function createConfigDraft(config: RemoteConfig): ConfigDraft {
  return {
    featureFlags: { ...config.featureFlags },
    planLimits: {
      freeMaxProjects: String(config.planLimits.freeMaxProjects),
      freeMaxLayers: String(config.planLimits.freeMaxLayers),
      freeMaxExportLongEdge: String(config.planLimits.freeMaxExportLongEdge)
    },
    watermarkText: config.watermarkText,
    commerce: {
      monthlyProductId: config.commerce?.monthlyProductId ?? "",
      yearlyProductId: config.commerce?.yearlyProductId ?? ""
    }
  };
}

function parseConfigDraft(draft: ConfigDraft): {
  featureFlags: FeatureFlags;
  planLimits: PlanLimits;
  watermarkText: string;
  commerce: CommerceConfig;
} | string {
  const parsedLimits = {} as PlanLimits;
  for (const key of Object.keys(planLimitLabels) as Array<keyof PlanLimits>) {
    const raw = draft.planLimits[key].trim();
    if (!/^\d+$/.test(raw)) {
      return `${planLimitLabels[key].title}必须是 0 到 100,000 之间的整数。`;
    }
    const value = Number(raw);
    if (!Number.isSafeInteger(value) || value < 0 || value > 100_000) {
      return `${planLimitLabels[key].title}必须是 0 到 100,000 之间的整数。`;
    }
    parsedLimits[key] = value;
  }
  if (draft.watermarkText.length > 100) {
    return "水印文字不能超过 100 个字符。";
  }
  const productPattern = /^[A-Za-z0-9._-]{3,160}$/;
  const monthlyProductId = draft.commerce.monthlyProductId.trim();
  const yearlyProductId = draft.commerce.yearlyProductId.trim();
  if ((monthlyProductId !== "" && !productPattern.test(monthlyProductId)) ||
    (yearlyProductId !== "" && !productPattern.test(yearlyProductId))) {
    return "订阅商品 ID 只能包含字母、数字、点、下划线和连字符，长度为 3 到 160。";
  }
  if (monthlyProductId !== "" && monthlyProductId === yearlyProductId) {
    return "月度与年度订阅不能使用相同商品 ID。";
  }
  return {
    featureFlags: { ...draft.featureFlags },
    planLimits: parsedLimits,
    watermarkText: draft.watermarkText,
    commerce: { monthlyProductId, yearlyProductId }
  };
}

function buildConfigUpdate(
  current: RemoteConfig,
  next: { featureFlags: FeatureFlags; planLimits: PlanLimits; watermarkText: string; commerce: CommerceConfig }
): PendingConfigPublish | null {
  const update: RemoteConfigUpdateRequest = { version: current.version + 1 };
  const changes: string[] = [];
  const flagUpdate: Partial<FeatureFlags> = {};
  for (const key of Object.keys(featureFlagLabels) as Array<keyof FeatureFlags>) {
    if (current.featureFlags[key] !== next.featureFlags[key]) {
      flagUpdate[key] = next.featureFlags[key];
      changes.push(`${featureFlagLabels[key].title}：${next.featureFlags[key] ? "开启" : "关闭"}`);
    }
  }
  if (Object.keys(flagUpdate).length > 0) {
    update.featureFlags = flagUpdate;
  }

  const limitUpdate: Partial<PlanLimits> = {};
  for (const key of Object.keys(planLimitLabels) as Array<keyof PlanLimits>) {
    if (current.planLimits[key] !== next.planLimits[key]) {
      limitUpdate[key] = next.planLimits[key];
      changes.push(`${planLimitLabels[key].title}：${current.planLimits[key]} → ${next.planLimits[key]}`);
    }
  }
  if (Object.keys(limitUpdate).length > 0) {
    update.planLimits = limitUpdate;
  }
  if (current.watermarkText !== next.watermarkText) {
    update.watermarkText = next.watermarkText;
    changes.push(`水印文字：${current.watermarkText || "（空）"} → ${next.watermarkText || "（空）"}`);
  }
  const currentMonthly = current.commerce?.monthlyProductId ?? "";
  const currentYearly = current.commerce?.yearlyProductId ?? "";
  if (currentMonthly !== next.commerce.monthlyProductId || currentYearly !== next.commerce.yearlyProductId) {
    update.commerce = { ...next.commerce };
    if (currentMonthly !== next.commerce.monthlyProductId) {
      changes.push(`月度订阅商品：${currentMonthly || "（空）"} → ${next.commerce.monthlyProductId || "（空）"}`);
    }
    if (currentYearly !== next.commerce.yearlyProductId) {
      changes.push(`年度订阅商品：${currentYearly || "（空）"} → ${next.commerce.yearlyProductId || "（空）"}`);
    }
  }
  return changes.length === 0 ? null : { update, changes };
}

function emptyEntitlementQuery(): EntitlementQueryDraft {
  return { deviceId: "", userId: "", anonymousDeviceId: "" };
}

function emptyGrantDraft(): EntitlementGrantDraft {
  return {
    ...emptyEntitlementQuery(),
    plan: "pro_monthly",
    reason: "",
    expiresAtLocal: ""
  };
}

function buildEntitlementQuery(draft: EntitlementQueryDraft): AdminEntitlementQueryRequest | null {
  const request: AdminEntitlementQueryRequest = {};
  for (const key of ["deviceId", "userId", "anonymousDeviceId"] as const) {
    const value = draft[key].trim();
    if (value !== "") {
      if (value.length < 3 || value.length > 160) {
        return null;
      }
      request[key] = value;
    }
  }
  return Object.keys(request).length === 0 ? null : request;
}

function validateGrantDraft(draft: EntitlementGrantDraft): PendingGrant | string {
  const deviceId = draft.deviceId.trim();
  const userId = draft.userId.trim();
  const anonymousDeviceId = draft.anonymousDeviceId.trim();
  const reason = draft.reason.trim();
  if (deviceId.length < 3 || deviceId.length > 160) {
    return "设备标识必填，长度必须为 3 到 160 个字符。";
  }
  if (reason.length < 3 || reason.length > 500) {
    return "操作原因必填，长度必须为 3 到 500 个字符。";
  }
  if ((userId !== "" && (userId.length < 3 || userId.length > 160))
    || (anonymousDeviceId !== "" && (anonymousDeviceId.length < 3 || anonymousDeviceId.length > 160))) {
    return "用户标识与匿名设备标识填写后，长度必须为 3 到 160 个字符。";
  }

  const request: AdminGrantPlanRequest = {
    deviceId,
    plan: draft.plan,
    reason
  };
  const summary = [`设备：${maskIdentifier(deviceId)}`, `操作：${planLabel(draft.plan)}`, `原因：${reason}`];

  if (draft.plan === "free") {
    summary.push("范围：清除该设备现有绑定权益并重置为 Free");
    return { request, summary };
  }
  if (userId === "") {
    return "Pro 或教育权益必须填写登录用户标识。";
  }
  if (draft.expiresAtLocal === "") {
    return "Pro 或教育权益必须设置补偿到期时间。";
  }
  const expiry = new Date(draft.expiresAtLocal);
  const maximum = Date.now() + 30 * 24 * 60 * 60_000;
  if (!Number.isFinite(expiry.getTime()) || expiry.getTime() <= Date.now() || expiry.getTime() > maximum) {
    return "补偿到期时间必须在未来 30 天内。";
  }
  request.userId = userId;
  if (anonymousDeviceId !== "") {
    request.anonymousDeviceId = anonymousDeviceId;
  }
  request.expiresAt = expiry.toISOString();
  summary.push(`用户：${maskIdentifier(userId)}`, `到期：${formatDateTime(request.expiresAt)}`);
  return { request, summary };
}

function sanitizeEntitlementInspection(payload: EntitlementInspectResponse): EntitlementInspection {
  const inspection: EntitlementInspection = {
    deviceId: payload.deviceId,
    plan: payload.plan,
    features: [...payload.features],
    limits: { ...payload.limits },
    issuedAt: payload.issuedAt,
    expiresAt: payload.expiresAt,
    entitlementVersion: payload.entitlementVersion,
    riskState: payload.riskState,
    grantRecord: { ...payload.grantRecord }
  };
  if (payload.userId !== undefined) {
    inspection.userId = payload.userId;
  }
  if (payload.anonymousDeviceId !== undefined) {
    inspection.anonymousDeviceId = payload.anonymousDeviceId;
  }
  return inspection;
}

function jsonHeaders(headers: HeadersInit): HeadersInit {
  return { ...headers, "content-type": "application/json" };
}

function isUnauthorized(error: unknown): boolean {
  return error instanceof ApiError && error.status === 401;
}

function errorMessage(error: unknown, fallback: string): string {
  return error instanceof ApiError ? error.message : fallback;
}

function formatDateTime(value: string): string {
  const timestamp = Date.parse(value);
  if (!Number.isFinite(timestamp)) {
    return "时间无效";
  }
  return new Intl.DateTimeFormat("zh-CN", {
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hour12: false
  }).format(new Date(timestamp));
}

function toDateTimeLocal(value: string): string {
  const date = new Date(value);
  const pad = (part: number) => String(part).padStart(2, "0");
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

function feedbackStatusLabel(status: FeedbackStatus): string {
  return feedbackStatusOptions.find((item) => item.value === status)?.label ?? status;
}

function feedbackTypeLabel(type: FeedbackType): string {
  return feedbackTypeOptions.find((item) => item.value === type)?.label ?? type;
}

function feedbackAttachmentKindLabel(kind: FeedbackAttachmentRef["kind"]): string {
  return kind === "screenshot" ? "应用截图" : kind === "diagnostic" ? "诊断文本" : "补充图片";
}

function formatByteSize(byteLength: number): string {
  if (byteLength >= 1024 * 1024) {
    return `${(byteLength / (1024 * 1024)).toFixed(1)} MiB`;
  }
  if (byteLength >= 1024) {
    return `${(byteLength / 1024).toFixed(1)} KiB`;
  }
  return `${byteLength} B`;
}

function planLabel(plan: SubscriptionPlan): string {
  return planOptions.find((item) => item.value === plan)?.label.replace("（重置设备权益）", "") ?? plan;
}

function riskStateLabel(state: EntitlementInspection["riskState"]): string {
  return state === "normal" ? "正常" : state === "suspicious" ? "可疑" : "已阻止";
}

function deviceTypeLabel(type: FeedbackRecord["deviceType"]): string {
  return type === "pc" ? "PC" : type === "pad" ? "Pad" : "未知设备";
}

function isFailureEvent(name: AnalyticsEventName): boolean {
  return failureEventNames.includes(name);
}

function formatLimits(limits: Record<string, number>): string {
  const entries = Object.entries(limits);
  return entries.length === 0 ? "无" : entries.map(([key, value]) => `${key}=${value}`).join("；");
}

function maskContact(value: string): string {
  if (value.includes("@")) {
    const [local = "", domain = ""] = value.split("@", 2);
    return `${maskIdentifier(local)}@${domain}`;
  }
  return maskIdentifier(value);
}

function maskIdentifier(value: string): string {
  if (value.length <= 4) {
    return `${value.slice(0, 1)}•••`;
  }
  if (value.length <= 8) {
    return `${value.slice(0, 2)}••${value.slice(-1)}`;
  }
  return `${value.slice(0, 4)}••••${value.slice(-4)}`;
}

function maskAuditTarget(value: string): string {
  return value.startsWith("fb_") || value.startsWith("config-v") ? value : maskIdentifier(value);
}

function formatAuditValue(key: string, value: string | number | boolean): string {
  if (key === "deviceId") {
    return maskIdentifier(String(value));
  }
  if (key === "plan") {
    return planLabel(String(value) as SubscriptionPlan);
  }
  if (key === "status") {
    return feedbackStatusLabel(String(value) as FeedbackStatus);
  }
  if (key === "byteLength" && typeof value === "number") {
    return formatByteSize(value);
  }
  if (typeof value === "boolean") {
    return value ? "是" : "否";
  }
  return String(value);
}

function toggleSetValue(current: Set<string>, value: string): Set<string> {
  const next = new Set(current);
  if (next.has(value)) {
    next.delete(value);
  } else {
    next.add(value);
  }
  return next;
}
