# Lumen 后端服务

> 状态：维护中的代码资产；账号、权益、商业化与生产部署不属于当前客户端发行范围。重新启用前必须按 `docs/product/产品蓝图.md` 重新立项并完成安全、隐私和部署门禁。

后端采用 Fastify + TypeScript + PostgreSQL。反馈、埋点、远程配置、权益、购买订单和管理审计通过索引表与事务持久化，DAU/WAU 和失败统计在数据库内聚合，不把全量事件加载进 Node 内存。JSON 原子状态库只保留为本地开发和自动测试模式，不允许生产部署使用。

## 启动配置

复制 `.env.example` 的字段到部署环境。服务不会自动读取 `.env` 文件，应由进程管理器、容器或系统服务注入环境变量：

```bash
export ADMIN_TOKEN="$(openssl rand -base64 32)"
export ENTITLEMENT_SIGNING_SECRET="$(openssl rand -base64 48)"
export IDENTITY_SIGNING_SECRET="$(openssl rand -base64 48)"
export NODE_ENV="production"
export DATABASE_URL="<由密钥管理服务注入的 PostgreSQL 连接串>"
export DATABASE_POOL_MAX="20"
export DATABASE_SSL_MODE="verify-full"
# 本地开发未配置 DATABASE_URL 时才使用该文件。
export LUMEN_DATA_FILE="$(pwd)/apps/backend/data/lumen-state.json"
# 只有服务确实位于固定反向代理之后才设置；直连部署保持 0。
export TRUSTED_PROXY_HOPS="0"
# 正式启用 Pro 时再注入以下四项，不能提交真实值。
export HUAWEI_ACCOUNT_CLIENT_ID="<AGC App ID>"
export HUAWEI_ACCOUNT_CLIENT_SECRET="<AGC App Secret>"
export HUAWEI_ACCOUNT_REDIRECT_URI="<AGC 中配置的回调 URI>"
export HUAWEI_IAP_PUBLIC_KEY_PEM="<AGC IAP 公钥 PEM>"
pnpm --filter @lumen/backend dev
```

三项密钥都没有默认值。`ADMIN_TOKEN` 至少 24 个字符，两个 HMAC 密钥至少 32 个字符；缺失或过短时服务会在监听端口前明确失败。生产环境必须分别生成不同值，并放入密钥管理服务，不得提交到仓库。

四项华为商业配置必须同时存在。配置完整时，服务端使用 authorizationCode 调用华为官方 OAuth
令牌端点，校验返回 ID Token 的受众、到期时间、nonce 和用户标识；IAP `purchaseData` 使用
AGC 公钥验证 `PS256`/`RS256` compact JWS，并核对 `applicationUserName`、商品、订单和到期时间。
通过单行环境变量注入 PEM 时，可以使用字面量 `\n` 表示换行，服务启动时会还原。
缺少任意配置时商业接口返回 `503`，不会降级为信任客户端结果。正式发布前仍需用 AGC 沙箱账号、
实际商品和平台返回的 JWS 完成联调。

设置 `DATABASE_URL` 后，服务启动时会在事务中执行幂等 schema v1 迁移并初始化唯一远程配置。购买订单占用、设备权益和管理审计在同一数据库事务内提交，订单行与权益行使用 `FOR UPDATE` 防止并发重放；同账号设备数由数据库查询约束。生产环境缺少 `DATABASE_URL` 会在监听端口前失败关闭。连接池默认 20、最大 50，生产默认 `verify-full` TLS；只有本地受控数据库可以明确设置 `DATABASE_SSL_MODE=disable`。

`LUMEN_DATA_FILE` 未配置时使用 `apps/backend/data/lumen-state.json`，但仅限 `development`/`test`。本地状态更新采用同目录临时文件、`fsync` 和原子重命名，上一份合法状态保存在 `.bak`；主文件和备份都损坏时拒绝启动。反馈附件当前写入 `LUMEN_FEEDBACK_ATTACHMENT_DIR`，生产单实例必须挂载持久卷并做备份；扩为多 API 实例前再切换对象存储，不需要提前拆微服务。

公共反馈、事件、账号交换、购买验签、权益和远程配置接口使用按路由与客户端地址隔离的进程级固定窗口限流，并返回 `429` 与 `Retry-After`。计数器有容量和过期清理上限，不持久化身份或业务数据。该保护只负责单实例突发流量；多实例部署时仍需在 HTTPS 网关配置全局限流。`TRUSTED_PROXY_HOPS` 默认 `0`，直连时忽略转发头。升级后，使用反向代理时必须同时核对最大跳数与 `TRUSTED_PROXY_ADDRESSES`（逗号分隔的代理 IP 或 CIDR，默认仅回环地址）。Compose 示例只向外发布 nginx 端口，由 nginx 覆盖转发头，后端仅信任一跳私网代理。共享网络部署应将地址范围收窄到实际网关并禁止直连后端。API 同时统一返回禁止缓存、禁止嵌入、禁止 MIME 嗅探和最小引用来源等安全响应头。

## 接口与鉴权

- `GET /health`：健康检查。
- `POST /feedback`：匿名提交反馈；字段校验并真实落盘后返回 `201`。若携带 `userId`，必须同时提供匹配的身份令牌。
- `GET /feedback`、`GET /admin/feedback`：反馈查询，均要求 `x-admin-token`。
- `PATCH /admin/feedback/:id`：反馈处理，要求 `x-admin-token`。
- `POST /events`：提交经过白名单与隐私字段校验的产品事件，落盘后返回 `202`。
- `GET /admin/dashboard`：真实持久化事件与反馈聚合，要求 `x-admin-token`。
- `GET /admin/events`：按 `name`、`stage`、`workflowKind` 和 `limit` 查询最近运行事件，要求 `x-admin-token`。
- `GET /admin/events/failures`：使用相同筛选字段查询最近失败事件，要求 `x-admin-token`。
- `GET /config`：读取持久化远程配置。
- `POST /admin/config`：更新并持久化配置，要求 `x-admin-token`。
- `GET /admin/audit`：查询持久化的管理员变更审计，要求 `x-admin-token`。
- `GET /entitlements/current`：读取当前设备权益，要求 `x-device-id`。
- `POST /entitlements/refresh`：刷新权益，要求 `x-device-id` 与请求体 `deviceId` 一致。
- `POST /auth/huawei/exchange`：服务端交换华为授权码并签发 24 小时设备绑定身份令牌。
- `POST /billing/harmony/verify`：验签 IAP 订阅并签发设备绑定 Pro 权益；同账号最多 3 台活跃设备。
- `POST /admin/entitlements/inspect`、`POST /admin/entitlements/grant`：查询或发放真实权益记录，要求 `x-admin-token`。

匿名设备可在权益请求中提供 `x-anonymous-device-id`；未提供时，服务端使用权益 HMAC 密钥派生不可逆匿名标识。免费版无需登录。任何带 `userId` 的请求必须携带 `Authorization: Bearer <identity-token>`，服务端只信任令牌中的用户与设备绑定，不信任客户端请求体直接上传的用户身份。

身份令牌由真实账号服务签发，格式是：

```text
base64url({ version: 1, userId, deviceId, issuedAt, expiresAt }).hmac_sha256
```

签名输入带 `lumen.identity.v1` 域分隔符，使用 `IDENTITY_SIGNING_SECRET`。权益令牌使用独立的 `ENTITLEMENT_SIGNING_SECRET` 对除 `signature` 外的规范化载荷做 HMAC-SHA256，并且最长 24 小时过期。Pro/教育权益必须绑定已认证用户，匿名身份只能获得免费权益；管理员手动补偿还必须填写原因并设置不超过 30 天的到期时间。

反馈处理、远程配置更新、权益发放与撤销会和业务变更在同一次原子提交中写入审计记录。审计里的管理员身份是当前管理凭据的 SHA-256 指纹，不保存管理口令本身。

产品事件按事件名分别限定可用属性键，并对每个字符串属性使用固定枚举；文件名、路径、URI、项目标识、错误正文和未知属性会被拒绝。管理查询返回隐私投影，不包含匿名设备标识和原始 `properties`。查询只接受上述四个参数，`limit` 必须是 1 到 500 的十进制整数，未知、重复或越界参数返回 `400`。

## 校验

```bash
pnpm --filter @lumen/shared typecheck
pnpm --filter @lumen/backend typecheck
pnpm --filter @lumen/backend test
pnpm security:check
```

测试覆盖密钥缺失失败、生产数据库失败关闭、JSON 原子写入与备份恢复、PostgreSQL 迁移/事务/聚合、反馈和事件持久化、管理接口鉴权、事件筛选与隐私拒绝、用户身份边界、华为 OAuth 交换边界、IAP JWS 验签、防篡改、账号绑定、三设备上限、跨账号订单重放拒绝、权益 HMAC 签名、公共接口限流与安全响应头。
