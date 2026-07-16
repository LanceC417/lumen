import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// 运维后台与编辑器客户端分离，避免后台工具演进时增加 App 安装包体积。
export default defineConfig({
  plugins: [react()],
  server: {
    port: 5173,
    proxy: {
      "/admin": "http://localhost:8787",
      "/feedback": "http://localhost:8787",
      "/config": "http://localhost:8787"
    }
  }
});
