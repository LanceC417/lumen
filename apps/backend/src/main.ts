import { startServer } from "./server";

// 主入口刻意保持很薄。启动副作用放在这里，路由和业务逻辑留在独立模块中测试。
startServer();
