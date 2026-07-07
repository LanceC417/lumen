import Fastify from "fastify";
import { readEnv } from "./config/env";
import { registerEntitlementRoutes } from "./routes/entitlements";
import { registerFeedbackRoutes } from "./routes/feedback";
import { registerHealthRoutes } from "./routes/health";
import { registerMetricsRoutes } from "./routes/metrics";
import { registerConfigRoutes } from "./routes/config";

// 后端选择 Fastify 作为 V1 API 框架：它足够轻、性能好、类型友好，
// 对 10 万用户量级的单体服务足够，不需要一开始引入微服务复杂度。
export function createLumenServer() {
  const server = Fastify({
    logger: true
  });
  const env = readEnv();

  void registerHealthRoutes(server);
  void registerFeedbackRoutes(server, env.adminToken);
  void registerMetricsRoutes(server, env.adminToken);
  void registerEntitlementRoutes(server, env.adminToken);
  void registerConfigRoutes(server, env.adminToken);

  return server;
}

export async function startServer() {
  const env = readEnv();
  const server = createLumenServer();

  await server.listen({
    host: "0.0.0.0",
    port: env.port
  });
}
