# Lumen 基础设施

> 状态：暂缓启用的部署参考；不属于当前客户端发行范围，也未经当前生产环境验收。

本目录保留单节点部署参考，面向约 10 万注册用户的假设初期规模，不绑定具体云厂商：

- `compose.yaml`：PostgreSQL、Fastify 后端和运维后台。
- `nginx.conf`：同源静态站点与 API 反向代理。
- `deployment.env.example`：只包含变量名的部署环境模板。
- `scripts/backup-postgres.sh`：数据库和反馈附件的原子备份脚本。

后端启动时会自动执行幂等数据库迁移。生产环境未配置 `DATABASE_URL` 时会拒绝启动，开发环境才允许使用本地 JSON 仓库。

## 部署前置

部署人员需要在服务器私有目录准备环境变量，至少包含：

- PostgreSQL 数据库名、用户和高强度随机密码。
- 正确编码的 `DATABASE_URL`：Compose 中主机名为 `postgres`；用户名和密码中的保留字符必须按 URL 用户信息编码，且与数据库凭据一致。
- `ADMIN_TOKEN`、`ENTITLEMENT_SIGNING_SECRET`、`IDENTITY_SIGNING_SECRET` 三个相互独立的随机密钥。
- 华为账号、IAP 公钥等商业化参数；未开通时可以暂时留空，但相关生产流程不能验收。

环境变量文件不得提交到 Git。可通过以下命令校验编排文件，命令不会启动容器：

```bash
docker compose --env-file /安全路径/lumen.env -f infra/compose.yaml config --quiet
```

确认配置后启动：

```bash
docker compose --env-file /安全路径/lumen.env -f infra/compose.yaml up -d --build
```

容器只对外暴露运维后台的 `8080` 端口。生产环境必须在其前方配置 HTTPS 网关、正式域名、证书续期和访问日志脱敏；不要直接把 Compose HTTP 端口暴露到公网。

## 数据与扩容边界

- PostgreSQL 数据位于 `lumen_postgres_data` 持久卷。
- 反馈附件位于 `lumen_feedback_attachments` 持久卷。
- 当前单后端实例可使用本地附件卷；扩展到多实例前必须迁移到对象存储，并给上传下载链路增加恶意文件扫描和短期签名 URL。
- 数据库连接池由 `DATABASE_POOL_MAX` 控制，默认 20。扩容前应依据数据库连接上限和压测结果调整，而不是直接增加实例数。

## 备份与恢复

备份脚本要求运行环境具有 `pg_dump`、`tar` 和数据库网络权限：

```bash
DATABASE_URL='postgresql://...' \
BACKUP_DIR='/安全路径/lumen-backups' \
LUMEN_FEEDBACK_ATTACHMENT_DIR='/var/lib/lumen/feedback-attachments' \
RETENTION_DAYS=14 \
infra/scripts/backup-postgres.sh
```

生产环境应把备份加密后复制到独立存储，并配置定时任务、失败告警和最少每季度一次的恢复演练。仅看到备份文件不代表可恢复，正式上线前必须在隔离数据库执行 `pg_restore` 并核对用户、订阅、反馈和审计数据。

脚本拒绝覆盖同名备份；已配置但缺失的附件目录会使任务失败，不会伪报完整成功。数据库和附件分别原子发布，并非跨数据库/文件系统的一致性快照；需要暂停附件写入或使用协调快照后才能保证整套恢复一致。未配置附件目录时只备份数据库，并明确提示该边界。

## 仍需外部接入

仓库无法代替以下部署工作：购买或创建服务器与数据库、配置正式域名和 HTTPS、录入 AGC/IAP 凭据、配置备份存储与告警、执行真实恢复演练。这些项目需要部署账号或生产环境后才能验收。
