// 运维后台 App 是第一版运维看板，只保留个人开发者快速定位上线问题需要的数据。
import type { DashboardSummary, FeedbackRecord } from "@lumen/shared";
import { useEffect, useState } from "react";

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

export function App() {
  const [summary, setSummary] = useState<DashboardSummary>(emptySummary);
  const [feedback, setFeedback] = useState<FeedbackRecord[]>([]);

  useEffect(() => {
    void loadDashboard();
    void loadFeedback();
  }, []);

  async function loadDashboard() {
    // 看板数据由后端聚合，浏览器不直接接触原始事件流或用户项目内容。
    const response = await fetch("/admin/dashboard");
    if (response.ok) setSummary(await response.json());
  }

  async function loadFeedback() {
    // V1 先按最新反馈展示；后续再补筛选、分派、状态流转和崩溃关联。
    const response = await fetch("/feedback");
    if (response.ok) {
      const payload = (await response.json()) as { items: FeedbackRecord[] };
      setFeedback(payload.items);
    }
  }

  return (
    <main className="app-shell">
      <header className="topbar">
        <div>
          <p className="eyebrow">Lumen Admin</p>
          <h1>运维后台</h1>
        </div>
        <button type="button" onClick={() => void Promise.all([loadDashboard(), loadFeedback()])}>
          刷新数据
        </button>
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

      <section className="panel">
        <div className="panel-header">
          <h2>反馈中心</h2>
          <span>{feedback.length} 条</span>
        </div>
        <div className="feedback-list">
          {feedback.length === 0 ? (
            <p className="empty">暂无反馈。客户端提交后会显示在这里。</p>
          ) : (
            feedback.map((item) => (
              <article className="feedback-item" key={item.id}>
                <div>
                  <strong>{item.title}</strong>
                  <p>{item.description}</p>
                </div>
                <span>{item.status}</span>
              </article>
            ))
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
