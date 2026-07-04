# Lumen

Lumen 是一款面向鸿蒙 PC / Pad 的轻专业图像编辑产品，目标是在鸿蒙端打造可对标 Pixelmator Pro 的原生图像编辑工具。

当前仓库是项目初始化骨架，包含：

- `apps/harmony`：鸿蒙 PC / Pad 客户端工程骨架。
- `apps/backend`：Fastify 后端接口服务，负责反馈、数据、订阅排查、远程配置等能力。
- `apps/admin`：React + Vite 运维后台，用于查看下载量、DAU/WAU、反馈、崩溃、RAW 兼容问题和订阅状态。
- `packages/shared`：前后端共享类型、接口契约和事件定义。
- `docs`：产品、技术、开发计划和运维后台设计文档。

## 目标边界

V1 MVP 必须包含：

- 鸿蒙 PC / Pad 双端首发。
- 完整 RAW 工作流。
- 完整图层系统。
- 非破坏性编辑。
- 全中文界面。
- 自动深色/浅色模式。
- 帮助菜单产品反馈入口。
- 最小运维后台。
- AI Engine / AI Agent / MCP 接口预留，但不交付用户可见 AI 修图能力。

## 本地开发

本仓库使用 pnpm workspace 管理 Node 侧工程。

```bash
pnpm install
pnpm -r typecheck
pnpm --filter @lumen/backend dev
pnpm --filter @lumen/admin dev
```

鸿蒙客户端请使用 DevEco Studio 打开 `apps/harmony`。

## 目录结构

```text
Lumen
├── apps
│   ├── harmony
│   ├── backend
│   └── admin
├── packages
│   └── shared
├── docs
├── infra
├── package.json
├── pnpm-workspace.yaml
└── tsconfig.base.json
```

## 注释规则

本项目要求代码必须有基础注释。后续写代码时遵守：

- 文件级入口需要说明模块职责。
- 业务函数需要说明为什么存在，而不是重复描述语法。
- 涉及 RAW、图层、渲染、订阅、AI Agent、隐私和运维后台的核心逻辑必须写详细注释。
- 临时方案必须标记 `TODO` 并说明替换条件。
- 不允许提交完全无注释的核心代码。

详细规则见 [代码注释规范](docs/代码注释规范.md)。

## 文档入口

- [产品 PRD](docs/产品PRD.md)
- [V1 MVP 开发计划](docs/V1_MVP开发计划.md)
- [V2 完整版开发计划](docs/V2完整版开发计划.md)
- [技术架构文档](docs/技术架构文档.md)
- [后端与运维后台技术选型](docs/后端与运维后台技术选型.md)
- [运维后台设计](docs/运维后台设计.md)
- [Pro 权益防破解设计](docs/Pro权益防破解设计.md)
