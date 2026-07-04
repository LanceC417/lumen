# Lumen 后端服务

后端接口服务采用 Fastify + TypeScript。V1 先保持单体架构，后续接 PostgreSQL 和 Drizzle ORM。

后端接口服务负责：

- 产品反馈提交。
- 运维后台数据看板。
- 订阅状态排查。
- 远程配置。
- 崩溃与诊断日志接入。
- AI / Agent 权益模型预留。

## 开发

```bash
pnpm --filter @lumen/backend dev
```

默认端口：`8787`。

## 当前接口

- `GET /health`
- `POST /feedback`
- `GET /feedback`
- `POST /events`
- `GET /admin/dashboard`
- `GET /entitlements/current`
- `POST /entitlements/refresh`

当前使用内存存储，方便初始化阶段验证流程。进入正式开发后，需要替换为数据库和对象存储，并为后台接口增加管理员鉴权。

权益接口当前只返回开发占位令牌。正式版本必须接订阅表、服务端签名、设备绑定、风控状态和审计日志，不能把 Pro 判断只放在客户端本地。
