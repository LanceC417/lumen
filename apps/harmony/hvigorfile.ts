import { appTasks } from '@ohos/hvigor-ohos-plugin';

// DevEco Studio 通过 Hvigor 入口识别 HarmonyOS 工程。
// 根工程只负责聚合应用任务，具体 entry 模块任务在 entry/hvigorfile.ts 中定义。
export default {
  system: appTasks,
  plugins: []
};

