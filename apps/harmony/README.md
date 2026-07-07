# Lumen Harmony App

该目录是 Lumen 鸿蒙平板客户端工程骨架。M2 阶段默认进入正式编辑器空壳首页，M0/M1 技术门禁入口仍可从页面右上“技术门禁”进入。当前先验收 MatePad Pro 12.2、MatePad Pro 13.2；PC 后续通过 `entry2in1` 或独立产品包复用核心代码。

## 目标

- 当前入口只声明 `tablet`，避免平板桌面图标出现 PC 角标。
- 一套核心原生代码，通过 ArkUI 断点、窗口尺寸、输入方式和面板密度做适配。
- PC 不放弃，但后续用 `entry2in1` 或独立产品包承载，不能和 tablet 混在当前 entry。
- API 版本约束在 23 及以上。
- 优先使用 HarmonyOS 原生 ArkTS / ArkUI / Kit 能力。
- 默认中文界面。
- 自动跟随系统深色/浅色模式。
- 保留 RAW、图层、反馈、AI Agent / MCP 接口扩展点。

## 开发方式

使用 DevEco Studio 打开 `apps/harmony`，不要直接打开仓库根目录 `Lumen`。仓库根目录是 pnpm monorepo，DevEco 只会把 `apps/harmony` 识别为 HarmonyOS 工程。

当前工程统一约束为 HarmonyOS `6.1.0` / API `23+`。`oh-package.json5`、`hvigor/hvigor-config.json5`、模块 `oh-package.json5` 和 `build-profile.json5` 的版本必须保持一致，不允许出现 5.0.0 与 6.1.0 混用。

注意：`@ohos/hvigor-ohos-plugin` 不要写入 `oh-package.json5` 的 `dependencies` 或 `devDependencies`。当前 ohpm 仓库不会把它作为普通 ohpm 包安装，写入后会导致 `ohpm install --all` 报 404。

如果导入时报“无法打开项目，选择一个 OpenHarmony 或 HarmonyOS 项目”，优先检查：

1. 选择路径是否为 `apps/harmony`。
2. 根目录是否存在 `hvigorfile.ts`。
3. 根目录是否存在 `hvigor/hvigor-config.json5`。
4. `entry` 模块是否存在 `entry/hvigorfile.ts` 和 `entry/oh-package.json5`。
5. 所有 `modelVersion` 是否统一为 `6.1.0`。

## 真机运行签名

真机安装 HAP 必须配置签名。DevEco Studio 如果提示 `no signature file` 或 `failed to install bundle`，不是代码运行错误，而是当前构建产物没有被真机认可的签名文件。

签名配置要求：

1. 打开 `Project Structure` -> `Signing Configs`。
2. 勾选自动生成签名文件，或选择已有调试证书和 Provisioning Profile。
3. 包名必须和 `AppScope/app.json5` 中的 `bundleName` 保持一致，当前为 `com.lumen.app`。
4. 如果运行配置或旧安装包仍引用旧包名，需要先卸载旧应用，再重新运行。
5. `local.properties`、本机证书路径和密钥库密码都属于本机配置，不提交到仓库。

当前代码只提供入口页面和工程配置骨架，后续应优先补：

1. 编辑器正式壳层。
2. 项目管理。
3. RAW 导入和 RAW 引擎评审。
4. 图层数据模型和渲染管线。
5. 自由流转现场接续。
6. 碰一碰 / 近场导入入口。
7. 帮助菜单产品反馈入口。

开发规范见：

- `../../docs/005-鸿蒙开发规范.md`
- `../../docs/004-V1-MVP开发计划.md`
