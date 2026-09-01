import type { FastifyReply, FastifyRequest } from "fastify";

export interface PublicRequestLimitRule {
  method: string;
  path: string;
  maximumRequests: number;
  windowMs: number;
}

export interface PublicRequestLimitDecision {
  allowed: boolean;
  remaining: number;
  retryAfterSeconds: number;
}

interface RequestCounter {
  count: number;
  windowStartedAtMs: number;
  lastSeenAtMs: number;
}

const MAXIMUM_COUNTERS = 100_000;
const SWEEP_INTERVAL = 512;

export const DEFAULT_PUBLIC_REQUEST_LIMITS: readonly PublicRequestLimitRule[] = [
  { method: "POST", path: "/feedback", maximumRequests: 10, windowMs: 15 * 60_000 },
  { method: "POST", path: "/events", maximumRequests: 240, windowMs: 60_000 },
  { method: "POST", path: "/auth/huawei/exchange", maximumRequests: 20, windowMs: 5 * 60_000 },
  { method: "POST", path: "/billing/harmony/verify", maximumRequests: 30, windowMs: 5 * 60_000 },
  { method: "POST", path: "/entitlements/refresh", maximumRequests: 60, windowMs: 5 * 60_000 },
  { method: "GET", path: "/entitlements/current", maximumRequests: 120, windowMs: 5 * 60_000 },
  { method: "GET", path: "/config", maximumRequests: 120, windowMs: 60_000 },
  { method: "GET", path: "/feedback", maximumRequests: 120, windowMs: 60_000 },
  { method: "GET", path: "/admin/feedback", maximumRequests: 120, windowMs: 60_000 },
  { method: "GET", path: "/admin/feedback/*", maximumRequests: 120, windowMs: 60_000 },
  { method: "PATCH", path: "/admin/feedback/*", maximumRequests: 60, windowMs: 60_000 },
  { method: "DELETE", path: "/admin/feedback/*", maximumRequests: 60, windowMs: 60_000 },
  { method: "GET", path: "/admin/dashboard", maximumRequests: 60, windowMs: 60_000 },
  { method: "GET", path: "/admin/events", maximumRequests: 120, windowMs: 60_000 },
  { method: "GET", path: "/admin/events/failures", maximumRequests: 120, windowMs: 60_000 },
  { method: "POST", path: "/admin/entitlements/inspect", maximumRequests: 60, windowMs: 60_000 },
  { method: "POST", path: "/admin/entitlements/grant", maximumRequests: 30, windowMs: 60_000 },
  { method: "POST", path: "/admin/config", maximumRequests: 30, windowMs: 60_000 },
  { method: "GET", path: "/admin/audit", maximumRequests: 120, windowMs: 60_000 },
  // 精确规则保持优先；兜底确保未来新增的管理接口不会因漏登记而静默不限流。
  { method: "GET", path: "/admin/*", maximumRequests: 120, windowMs: 60_000 },
  { method: "POST", path: "/admin/*", maximumRequests: 60, windowMs: 60_000 },
  { method: "PUT", path: "/admin/*", maximumRequests: 60, windowMs: 60_000 },
  { method: "PATCH", path: "/admin/*", maximumRequests: 60, windowMs: 60_000 },
  { method: "DELETE", path: "/admin/*", maximumRequests: 60, windowMs: 60_000 }
];

/**
 * MVP 后端的轻量滥用保护。计数只用于限制单个进程内的突发请求，不承担计费、权益或
 * 安全审计职责；扩容为多个实例时每个实例独立限流，入口网关仍应再设置全局速率限制。
 */
export class PublicRequestGuard {
  private readonly counters = new Map<string, RequestCounter>();
  private requestCount = 0;
  private readonly maximumWindowMs: number;

  constructor(
    private readonly rules: readonly PublicRequestLimitRule[] = DEFAULT_PUBLIC_REQUEST_LIMITS,
    private readonly clock: () => number = () => Date.now()
  ) {
    validateRules(rules);
    this.maximumWindowMs = rules.reduce((maximum, rule) => Math.max(maximum, rule.windowMs), 1);
  }

  consume(method: string, path: string, clientAddress: string): PublicRequestLimitDecision | undefined {
    // Fastify 自动为 GET 开放 HEAD，必须共享计数，避免省略响应体就绕过读接口保护。
    const limitedMethod = method === 'HEAD' ? 'GET' : method;
    const rule = this.rules.find((candidate) => candidate.method === limitedMethod && matchesPath(candidate.path, path));
    if (rule === undefined) return undefined;

    const now = this.clock();
    this.requestCount += 1;
    if (this.requestCount % SWEEP_INTERVAL === 0) this.sweepExpired(now);

    // 动态资源 ID 归一到同一规则，避免攻击者仅更换 ID 绕过计数。
    const key = `${limitedMethod}:${rule.path}:${clientAddress}`;
    const existing = this.counters.get(key);
    if (existing === undefined || now - existing.windowStartedAtMs >= rule.windowMs) {
      this.ensureCapacity();
      this.counters.set(key, { count: 1, windowStartedAtMs: now, lastSeenAtMs: now });
      return {
        allowed: true,
        remaining: Math.max(0, rule.maximumRequests - 1),
        retryAfterSeconds: 0
      };
    }

    existing.lastSeenAtMs = now;
    if (existing.count >= rule.maximumRequests) {
      return {
        allowed: false,
        remaining: 0,
        retryAfterSeconds: Math.max(1, Math.ceil(
          (rule.windowMs - (now - existing.windowStartedAtMs)) / 1000
        ))
      };
    }
    existing.count += 1;
    return {
      allowed: true,
      remaining: Math.max(0, rule.maximumRequests - existing.count),
      retryAfterSeconds: 0
    };
  }

  private sweepExpired(now: number): void {
    const cutoff = now - this.maximumWindowMs * 2;
    for (const [key, counter] of this.counters) {
      if (counter.lastSeenAtMs < cutoff) this.counters.delete(key);
    }
  }

  private ensureCapacity(): void {
    if (this.counters.size < MAXIMUM_COUNTERS) return;
    let oldestKey = "";
    let oldestAt = Number.POSITIVE_INFINITY;
    for (const [key, counter] of this.counters) {
      if (counter.lastSeenAtMs < oldestAt) {
        oldestAt = counter.lastSeenAtMs;
        oldestKey = key;
      }
    }
    if (oldestKey !== "") this.counters.delete(oldestKey);
  }
}

/** 在 Fastify 已完成路由解析后执行，因此 request.ip 会遵循显式 trustProxy 配置。 */
export async function enforcePublicRequestLimit(
  guard: PublicRequestGuard,
  request: FastifyRequest,
  reply: FastifyReply
): Promise<void> {
  const path = request.url.split("?", 1)[0] ?? request.url;
  const decision = guard.consume(request.method, path, request.ip);
  if (decision === undefined) return;
  reply.header("X-RateLimit-Remaining", String(decision.remaining));
  if (decision.allowed) return;
  reply.header("Retry-After", String(decision.retryAfterSeconds));
  await reply.code(429).send({ error: "请求过于频繁，请稍后重试" });
}

function validateRules(rules: readonly PublicRequestLimitRule[]): void {
  for (const rule of rules) {
    if (rule.method.trim() === ""
      || !rule.path.startsWith("/")
      || (rule.path.includes("*") && !rule.path.endsWith("/*"))
      || !Number.isSafeInteger(rule.maximumRequests)
      || rule.maximumRequests < 1
      || !Number.isSafeInteger(rule.windowMs)
      || rule.windowMs < 1_000) {
      throw new Error("公共接口限流规则无效");
    }
  }
}

function matchesPath(rulePath: string, requestPath: string): boolean {
  if (!rulePath.endsWith("/*")) return rulePath === requestPath;
  const prefix = rulePath.slice(0, -1);
  return requestPath.startsWith(prefix) && requestPath.length > prefix.length;
}
