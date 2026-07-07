import type { DashboardSummary, FeedbackRecord, FeedbackStatus } from "@lumen/shared";
import { type ChangeEvent, useEffect, useMemo, useState } from "react";

const emptySummary: DashboardSummary = {
  downloads: 0,
  dau: 0,
  wau: 0,
  feedbackCount: 0,
  openFeedbackCount: 0,
  crashCount: 0,
  rawImportFailures: 0,
  proTrials: 0,
  proConversions: 0
};

const statusOptions: Array<{ value: FeedbackStatus | "all"; label: string }> = [
  { value: "all", label: "全部" },
  { value: "new", label: "new（待处理）" },
  { value: "viewed", label: "viewed（已查看）" },
  { value: "needMoreInfo", label: "needMoreInfo（需补充）" },
  { value: "confirmed", label: "confirmed（已确认）" },
  { value: "fixing", label: "fixing（修复中）" },
  { value: "fixed", label: "fixed（已修复）" },
  { value: "closed", label: "closed（已关闭）" },
  { value: "deferred", label: "deferred（已延期）" }
];

function buildAdminHeaders(adminToken: string): HeadersInit {
  return adminToken === "" ? {} : { "x-admin-token": adminToken };
}

export function App() {
  const [adminToken, setAdminToken] = useState("");
  const [summary, setSummary] = useState<DashboardSummary>(emptySummary);
  const [summaryErrorText, setSummaryErrorText] = useState("");
  const [feedback, setFeedback] = useState<FeedbackRecord[]>([]);
  const [feedbackErrorText, setFeedbackErrorText] = useState("");
  const [feedbackQueryStatus, setFeedbackQueryStatus] = useState<"all" | FeedbackStatus>("all");
  const [feedbackStatusDraft, setFeedbackStatusDraft] = useState<Record<string, FeedbackStatus>>(Object.create(null));
  const [feedbackNoteDraft, setFeedbackNoteDraft] = useState<Record<string, string>>(Object.create(null));
  const [feedbackOwnerDraft, setFeedbackOwnerDraft] = useState<Record<string, string>>(Object.create(null));
  const [feedbackHintText, setFeedbackHintText] = useState("");

  useEffect(() => {
    void loadDashboard();
    void loadFeedback();
  }, []);

  useEffect(() => {
    void loadFeedback();
  }, [feedbackQueryStatus]);

  const headers = useMemo(() => buildAdminHeaders(adminToken), [adminToken]);

  async function loadDashboard() {
    try {
      const response = await fetch("/admin/dashboard", { headers });
      if (!response.ok) {
        const text = await response.text();
        setSummaryErrorText(`dashboard 拉取失败：${text || response.statusText}`);
        return;
      }
      const nextSummary = (await response.json()) as DashboardSummary;
      setSummary(nextSummary);
      setSummaryErrorText("");
    } catch {
      setSummaryErrorText("dashboard 请求异常，请确认后端服务在 8787 端口运行");
    }
  }

  async function loadFeedback() {
    const query = feedbackQueryStatus === "all" ? "" : `?status=${feedbackQueryStatus}`;
    try {
      const response = await fetch(`/admin/feedback${query}`, { headers });
      if (!response.ok) {
        const text = await response.text();
        setFeedbackErrorText(`反馈列表拉取失败：${text || response.statusText}`);
        return;
      }
      const payload = (await response.json()) as { items: FeedbackRecord[] };
      setFeedback(payload.items);
      setFeedbackErrorText(payload.items.length === 0 ? "暂无反馈。客户端提交后会显示在这里。" : "");
    } catch {
      setFeedbackErrorText("反馈列表请求异常，请确认后端服务与管理员口令");
    }
  }

  async function updateFeedback(item: FeedbackRecord) {
    const nextStatus: FeedbackStatus = feedbackStatusDraft[item.id] ?? item.status;
    const noteText = feedbackNoteDraft[item.id] ?? "";
    const ownerText = feedbackOwnerDraft[item.id] ?? "";

    const request: {
      status?: FeedbackStatus;
      note?: string;
      handledBy?: string;
    } = { status: nextStatus };
    if (noteText.trim() !== "") {
      request.note = noteText.trim();
    }
    if (ownerText.trim() !== "") {
      request.handledBy = ownerText.trim();
    }

    try {
      const response = await fetch(`/admin/feedback/${item.id}`, {
        method: "PATCH",
        headers: {
          ...headers,
          "content-type": "application/json"
        },
        body: JSON.stringify(request)
      });
      if (!response.ok) {
        const text = await response.text();
        setFeedbackHintText(`反馈 ${item.id} 更新失败：${text || response.statusText}`);
        return;
      }
      const result = (await response.json()) as { message: string };
      setFeedbackHintText(result.message);
      void loadFeedback();
    } catch {
      setFeedbackHintText(`反馈 ${item.id} 更新异常，请重试`);
    }
  }

  function onStatusInput(event: ChangeEvent<HTMLSelectElement>, id: string) {
    setFeedbackStatusDraft((prev: Record<string, FeedbackStatus>) => ({
      ...prev,
      [id]: event.target.value as FeedbackStatus
    }));
  }

  function onNoteInput(event: ChangeEvent<HTMLInputElement>, id: string) {
    setFeedbackNoteDraft((prev: Record<string, string>) => ({
      ...prev,
      [id]: event.target.value
    }));
  }

  function onOwnerInput(event: ChangeEvent<HTMLInputElement>, id: string) {
    setFeedbackOwnerDraft((prev: Record<string, string>) => ({
      ...prev,
      [id]: event.target.value
    }));
  }

  return (
    <main className="app-shell">
      <header className="topbar">
        <div>
          <p className="eyebrow">Lumen Admin</p>
          <h1>运维后台</h1>
        </div>

        <div className="toolbar">
          <label className="token-wrap" htmlFor="admin-token-input">
            管理员口令
            <input
              id="admin-token-input"
              autoComplete="off"
              onChange={(event: ChangeEvent<HTMLInputElement>) => {
                setAdminToken(event.target.value);
              }}
              placeholder="请输入管理端口令"
              type="text"
              value={adminToken}
            />
          </label>
          <button
            onClick={() => {
              void loadDashboard();
              void loadFeedback();
            }}
          >
            刷新数据
          </button>
        </div>
      </header>

      <section className="metric-grid" aria-label="核心数据">
        <Metric label="下载量" value={summary.downloads} />
        <Metric label="DAU" value={summary.dau} />
        <Metric label="WAU" value={summary.wau} />
        <Metric label="反馈数" value={summary.feedbackCount} />
        <Metric label="未处理反馈" value={summary.openFeedbackCount} />
        <Metric label="崩溃数" value={summary.crashCount} />
        <Metric label="RAW 失败" value={summary.rawImportFailures} />
        <Metric label="Pro 转化" value={summary.proConversions} />
      </section>

      {summaryErrorText !== "" ? <p className="error-text">{summaryErrorText}</p> : null}

      <section className="panel">
        <div className="panel-header">
          <h2>反馈中心</h2>
          <div className="feedback-head-tools">
            <span>{feedback.length} 条</span>
            <select
              onChange={(event: ChangeEvent<HTMLSelectElement>) => {
                setFeedbackQueryStatus(event.target.value as "all" | FeedbackStatus);
              }}
              value={feedbackQueryStatus}
            >
              {statusOptions.map((item) => (
                <option key={item.value} value={item.value}>
                  {item.label}
                </option>
              ))}
            </select>
          </div>
        </div>

        {feedbackHintText !== "" ? <p className="hint-text">{feedbackHintText}</p> : null}
        {feedbackErrorText !== "" ? <p className="error-text">{feedbackErrorText}</p> : null}

        <div className="feedback-list">
          {feedback.length === 0 ? (
            <p className="empty">暂无反馈。客户端提交后会显示在这里。</p>
          ) : (
            feedback.map((item: FeedbackRecord) => {
              const statusValue = feedbackStatusDraft[item.id] ?? item.status;
              const noteValue = feedbackNoteDraft[item.id] ?? item.note ?? "";
              const ownerValue = feedbackOwnerDraft[item.id] ?? item.handledBy ?? "";

              return (
                <article className="feedback-item" key={item.id}>
                  <div>
                    <strong>{item.title}</strong>
                    <p>{item.description}</p>
                    <p className="meta-line">{item.type} · {item.createdAt} · {item.contact ?? "无联系方式"}</p>
                    <p className="meta-line">状态：{item.status}</p>
                  </div>
                  <div className="feedback-action">
                    <select
                      onChange={(event: ChangeEvent<HTMLSelectElement>) => onStatusInput(event, item.id)}
                      value={statusValue}
                    >
                      {statusOptions
                        .filter((option) => option.value !== "all")
                        .map((option) => (
                          <option key={`${item.id}-${option.value}`} value={option.value}>
                            {option.value}
                          </option>
                        ))}
                    </select>
                    <input
                      onChange={(event: ChangeEvent<HTMLInputElement>) => onNoteInput(event, item.id)}
                      placeholder="处理备注"
                      type="text"
                      value={noteValue}
                    />
                    <input
                      onChange={(event: ChangeEvent<HTMLInputElement>) => onOwnerInput(event, item.id)}
                      placeholder="处理人"
                      type="text"
                      value={ownerValue}
                    />
                    <button
                      onClick={() => {
                        void updateFeedback(item);
                      }}
                    >
                      保存
                    </button>
                  </div>
                </article>
              );
            })
          )}
        </div>
      </section>
    </main>
  );
}

function Metric({ label, value }: { label: string; value: number }) {
  return (
    <article className="metric-card">
      <span>{label}</span>
      <strong>{value.toLocaleString("zh-CN")}</strong>
    </article>
  );
}
