import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { App } from "./App";
import "./styles.css";

// 运维后台是独立 React 界面，用于查看数据、反馈、崩溃、RAW 兼容和订阅排查。
createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>
);
