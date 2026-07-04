# Lumen 运维后台

运维后台采用 React + Vite + TypeScript，用于个人开发者快速处理问题和查看产品状态。

V1 重点：

- 下载量、DAU、WAU。
- 反馈中心。
- 崩溃数。
- RAW 导入失败。
- Pro 试用和订阅转化。

## 开发

```bash
pnpm --filter @lumen/admin dev
```

默认端口：`5173`。

开发服务会把 `/admin` 和 `/feedback` 代理到 `http://localhost:8787`。
