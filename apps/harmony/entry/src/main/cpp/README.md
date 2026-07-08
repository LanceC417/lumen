# Raw Native 开发骨架

说明：当前为第一版 MVP 的原生接入准备目录，暂不进入主构建流水线，主要用于：

- 固定 RAW 元数据提取接口签名。
- 形成 C++ 层与 ArkTS 层的对接契约。
- 降低后续接入原生补丁时的集成成本。

## 目录

- `raw_native/`：C++ Native 引擎骨架。
- `raw_native/native_raw_engine.h`：对外接口声明。
- `raw_native/native_raw_engine.cpp`：接口桩实现（当前返回占位 JSON）。
- `raw_native/CMakeLists.txt`：独立静态库构建脚本（当前不接入主工程）。

## 接入目标

1. ArkTS 侧通过 `NativeRawBootstrap` 注入 `queryRawMetadata(uri: string) -> any`。
2. `NativeRawEngineService` 调用该能力，优先返回原生元数据。
3. 原生不可用或抛错时，自动回退 ArkTS ImageKit 方案。

## 备注

- 原生能力未接入前请不要删掉本目录。
- 接入后只需更新 `NativeRawBootstrap` 的桥接逻辑与构建配置。
