# Lumen 后端服务

后端采用 Fastify + TypeScript。当前 V1 是可真实运行的单进程服务：反馈、埋点、远程配置和权益发放统一写入经过结构校验的 JSON 状态库，不再依赖进程内存或开发占位结果。

## 启动配置

复制 `.env.example` 的字段到部署环境。服务不会自动读取 `.env` 文件，应由进程管理器、容器或系统服务注入环境变量：

```bash
export ADMIN_TOKEN="$(openssl rand -base64 32)"
export ENTITLEMENT_SIGNING_SECRET="$(openssl rand -base64 48)"
export IDENTITY_SIGNING_SECRET="$(openssl rand -base64 48)"
export LUMEN_DATA_FILE="$(pwd)/apps/backend/data/lumen-state.json"
pnpm --filter @lumen/backend dev
```

三项密钥都没有默认值。`ADMIN_TOKEN` 至少 24 个字符，两个 HMAC 密钥至少 32 个字符；缺失或过短时服务会在监听端口前明确失败。生产环境必须分别生成不同值，并放入密钥管理服务，不得提交到仓库。

`LUMEN_DATA_FILE` 未配置时使用 `apps/backend/data/lumen-state.json`。状态更新采用同目录临时文件、`fsync` 和原子重命名，上一份合法状态保存在 `.bak`。启动时主文件损坏会从备份恢复；主文件和备份都不合法时拒绝启动，不会静默清空业务数据。该实现适合单进程 MVP；多实例部署前应迁移到事务数据库。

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

测试覆盖密钥缺失失败、原子写入与备份恢复、反馈和事件跨重启持久化、管理接口鉴权、事件筛选与隐私拒绝、用户身份边界，以及权益 HMAC 签名校验。
