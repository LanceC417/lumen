// 健康检查契约刻意保持很小，避免监控系统依赖经常变化的业务类型。
export interface HealthResponse {
  status: "ok";
  service: "lumen-backend";
  timestamp: string;
}
