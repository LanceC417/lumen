import Fastify from "fastify";
import proxyAddr from "@fastify/proxy-addr";
import type { Writable } from 'node:stream';
import { errorLogSummary, requestLogSummary } from './security/logPrivacy';
import { readEnv, type BackendEnv } from "./config/env";
import { registerEntitlementRoutes } from "./routes/entitlements";
import { registerFeedbackRoutes } from "./routes/feedback";
import { registerHealthRoutes } from "./routes/health";
import { registerMetricsRoutes } from "./routes/metrics";
import { registerConfigRoutes } from "./routes/config";
import {
  BackendStateRepository,
  type BackendRepository
} from "./storage/backendStateRepository";
import { PostgresBackendRepository } from "./storage/postgresBackendRepository";
import { FeedbackAttachmentStore } from "./storage/feedbackAttachmentStore";
import { registerCommerceRoutes } from "./routes/commerce";
import {
  type CommerceVerificationProvider,
  UnconfiguredCommerceVerificationProvider
} from "./security/commerceVerification";
import { HuaweiCommerceVerificationProvider } from "./security/huaweiCommerceVerificationProvider";
import {
  DEFAULT_PUBLIC_REQUEST_LIMITS,
  enforcePublicRequestLimit,
  PublicRequestGuard,
  type PublicRequestLimitRule
} from "./security/publicRequestGuard";

export interface LumenServerOptions {
  env?: BackendEnv;
  clock?: () => Date;
  logger?: boolean;
  logStream?: Writable;
  commerceProvider?: CommerceVerificationProvider;
  publicRequestLimits?: readonly PublicRequestLimitRule[];
  repository?: BackendRepository;
}

export function createLumenServer(options: LumenServerOptions = {}) {
  const env = options.env ?? readEnv();
  const clock = options.clock ?? (() => new Date());
  const maxHops = env.trustedProxyHops ?? 0;
  const trusted = proxyAddr.compile(env.trustedProxyAddresses ?? ["loopback"]);
  const server = Fastify({
    logger: (options.logger ?? true) ? {
      ...(options.logStream === undefined ? {} : { stream: options.logStream }),
      serializers: { req: requestLogSummary, err: errorLogSummary }
    } : false,
    bodyLimit: 256 * 1024,
    requestTimeout: 120_000,
    connectionTimeout: 60_000,
    requestIdHeader: false,
    trustProxy: maxHops > 0
      ? (address, hop) => hop < maxHops && trusted(address, hop)
      : false
  });
  const repository = resolveRepository(options.repository, env, clock);
  const feedbackAttachmentStore = new FeedbackAttachmentStore(env.feedbackAttachmentDir);
  const publicRequestGuard = new PublicRequestGuard(
    options.publicRequestLimits ?? DEFAULT_PUBLIC_REQUEST_LIMITS,
    () => clock().getTime()
  );

  server.setNotFoundHandler((_request, reply) => reply.code(404).send({ error: '接口不存在' }));
  server.setErrorHandler((error, request, reply) => {
    const candidate = (error as { statusCode?: number }).statusCode;
    const statusCode = typeof candidate === 'number' && Number.isInteger(candidate) &&
      candidate >= 400 && candidate <= 599 ? candidate : 500;
    if (statusCode >= 500) request.log.error({ err: error }, 'API request failed');
    // 框架解析异常可能包含请求正文片段，数据库异常可能包含 SQL/路径，均不回传原文。
    return reply.code(statusCode).send({
      error: statusCode >= 500 ? '服务暂时不可用，请稍后重试' : '请求格式无效或超过限制',
      requestId: request.id
    });
  });

  server.addHook("onRequest", async (request, reply) => {
    await enforcePublicRequestLimit(publicRequestGuard, request, reply);
  });

  server.addHook("onSend", async (_request, reply, payload) => {
    // API 响应默认不可嵌入、不可嗅探、不可缓存；附件路由可继续覆盖 Content-Type。
    reply.header("Cache-Control", "no-store");
    reply.header("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'");
    reply.header("Referrer-Policy", "no-referrer");
    reply.header("X-Content-Type-Options", "nosniff");
    reply.header("X-Frame-Options", "DENY");
    return payload;
  });

  server.addHook("onReady", async () => {
    // 密钥配置在建服时校验，状态文件在监听端口前校验并执行备份恢复。
    await Promise.all([
      repository.initialize(),
      feedbackAttachmentStore.initialize()
    ]);
  });

  server.addHook("onClose", async () => {
    await repository.close();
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
  void registerCommerceRoutes(
    server,
    repository,
    resolveCommerceProvider(options.commerceProvider, env),
    {
      entitlementSigningSecret: env.entitlementSigningSecret,
      identitySigningSecret: env.identitySigningSecret
    },
    clock
  );

  return server;
}

function resolveRepository(
  override: BackendRepository | undefined,
  env: BackendEnv,
  clock: () => Date
): BackendRepository {
  if (override !== undefined) return override;
  if (env.databaseUrl !== undefined) {
    return PostgresBackendRepository.connect({
      connectionString: env.databaseUrl,
      max: env.databasePoolMax ?? 20,
      connectionTimeoutMillis: 5_000,
      idleTimeoutMillis: 30_000,
      statement_timeout: 15_000,
      idle_in_transaction_session_timeout: 15_000,
      ssl: env.databaseSsl === true ? { rejectUnauthorized: true } : false
    }, clock);
  }
  return new BackendStateRepository(env.dataFile, clock);
}

/** 测试可注入受控 Provider；生产环境则只在四项华为商业配置完整时启用正式验签。 */
function resolveCommerceProvider(override: CommerceVerificationProvider | undefined,
  env: BackendEnv): CommerceVerificationProvider {
  if (override !== undefined) return override;
  if (env.huaweiCommerce !== undefined) {
    return new HuaweiCommerceVerificationProvider(env.huaweiCommerce);
  }
  return new UnconfiguredCommerceVerificationProvider();
}

export async function startServer() {
  const env = readEnv();
  const server = createLumenServer({ env });

  try {
    await server.listen({
      host: "0.0.0.0",
      port: env.port
    });
  } catch (error) {
    // 数据库迁移、附件目录或端口初始化失败时释放连接池，避免进程拒绝启动却残留句柄。
    await server.close();
    throw error;
  }
}
