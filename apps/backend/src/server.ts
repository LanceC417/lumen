import Fastify from "fastify";
import { readEnv, type BackendEnv } from "./config/env";
import { registerEntitlementRoutes } from "./routes/entitlements";
import { registerFeedbackRoutes } from "./routes/feedback";
import { registerHealthRoutes } from "./routes/health";
import { registerMetricsRoutes } from "./routes/metrics";
import { registerConfigRoutes } from "./routes/config";
import { BackendStateRepository } from "./storage/backendStateRepository";
import { FeedbackAttachmentStore } from "./storage/feedbackAttachmentStore";

export interface LumenServerOptions {
  env?: BackendEnv;
  clock?: () => Date;
  logger?: boolean;
}

export function createLumenServer(options: LumenServerOptions = {}) {
  const env = options.env ?? readEnv();
  const clock = options.clock ?? (() => new Date());
  const server = Fastify({
    logger: options.logger ?? true
  });
  const repository = new BackendStateRepository(env.dataFile, clock);
  const feedbackAttachmentStore = new FeedbackAttachmentStore(env.feedbackAttachmentDir);

  server.addHook("onReady", async () => {
    // 密钥配置在建服时校验，状态文件在监听端口前校验并执行备份恢复。
    await Promise.all([
      repository.initialize(),
      feedbackAttachmentStore.initialize()
    ]);
  });

  void registerHealthRoutes(server);
  void registerFeedbackRoutes(
    server,
    repository,
    feedbackAttachmentStore,
    env.adminToken,
    env.identitySigningSecret,
    clock
  );
  void registerMetricsRoutes(server, repository, env.adminToken, clock);
  void registerEntitlementRoutes(server, repository, env.adminToken, {
    entitlementSigningSecret: env.entitlementSigningSecret,
    identitySigningSecret: env.identitySigningSecret
  }, clock);
  void registerConfigRoutes(server, repository, env.adminToken, clock);

  return server;
}

export async function startServer() {
  const env = readEnv();
  const server = createLumenServer({ env });

  await server.listen({
    host: "0.0.0.0",
    port: env.port
  });
}
