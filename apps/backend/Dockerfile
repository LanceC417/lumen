# syntax=docker/dockerfile:1.7
FROM node:22-alpine AS builder

ENV PNPM_HOME=/pnpm
ENV PATH=${PNPM_HOME}:${PATH}
RUN corepack enable && corepack prepare pnpm@11.2.2 --activate
WORKDIR /workspace

COPY package.json pnpm-lock.yaml pnpm-workspace.yaml tsconfig.base.json ./
COPY apps/backend/package.json apps/backend/package.json
COPY packages/shared/package.json packages/shared/package.json
RUN pnpm install --frozen-lockfile

COPY apps/backend apps/backend
COPY packages/shared packages/shared
RUN pnpm --filter @lumen/backend build
# pnpm 10+ 默认只允许注入式工作区执行 deploy。本仓库保持普通 workspace
# 链接，由 tsup 负责打包共享源码，因此这里显式使用兼容部署模式收集生产依赖。
RUN pnpm --filter @lumen/backend deploy --legacy --prod --offline /opt/lumen-backend

FROM node:22-alpine AS runtime
ENV NODE_ENV=production
WORKDIR /app
COPY --from=builder --chown=node:node /opt/lumen-backend/ ./
# 空持久卷首次挂载会继承镜像目录权限，提前交给非 root 服务用户，避免启动写入失败。
RUN mkdir -p /var/lib/lumen/feedback-attachments \
    && chown node:node /var/lib/lumen /var/lib/lumen/feedback-attachments
USER node
EXPOSE 8787
CMD ["node", "dist/main.js"]
