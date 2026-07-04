import type { FastifyInstance } from "fastify";
import type { HealthResponse } from "@lumen/shared";

export async function registerHealthRoutes(server: FastifyInstance) {
  server.get("/health", async (): Promise<HealthResponse> => {
    // 健康检查只返回服务状态，不暴露数据库、密钥或内部依赖细节。
    return {
      status: "ok",
      service: "lumen-backend",
      timestamp: new Date().toISOString()
    };
  });
}
