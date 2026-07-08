import { NativeRawEngineService } from './NativeRawEngineService';

// 启动时 Native 引擎的桥接点注入点。
// 正式交付后，桥接点由 NAPI 模块或内置系统库注入，不需要业务侧改调用。
export class NativeRawBootstrap {
  static init(): void {
    // 当前阶段不做运行时桥接注入，统一由 ArkTS fallback 接管。
    // 后续原生接入时，把实际桥接注册逻辑补回这里即可。
    NativeRawEngineService.registerBridge();
  }
}
