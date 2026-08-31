# Lumen

Lumen 是面向 HarmonyOS 横屏平板场景的原生专业照片编辑器。当前产品工作的重点是把单张照片的“导入—调整—局部编辑—图层—历史—保存—导出”闭环做稳定，并逐步开放经过样片和真机验证的 RAW 能力。

HDR、景深合成、堆栈、全景、银河和延时已接入调试版“开发验证”工作台，可验证选材、检查、处理、诊断与精调交付；这些能力仍不属于公共发行入口，不能因为代码可达或测试通过就视为画质和真机验收完成。账号、会员、付费、云端 AI 和运营系统仍不在当前产品建设范围。

## 当前产品边界

- 发行验证以 HarmonyOS Pad 横屏为主；`entry` 同时声明 `tablet` 与 `2in1`，但 2in1 尚未形成发行级验收承诺。
- 公共主路径聚焦单图项目、四个编辑模式（调整、局部、图层、裁切）、历史、保存和导出。
- RAW 公开支持必须同时满足格式探测、相机机型白名单、真实样片、色彩契约和目标设备性能门禁。
- RAW 发布证据表当前为空，首页显示验证中；普通导入、剪贴板、系统分享和工作流导入均不能绕过该门禁。
- 六类风光工作流仅在 `BuildProfile.DEBUG` 调试构建显示可执行的“开发验证”入口；正式构建仍关闭，Pro 权益策略与发布证据不被调试入口更改。
- 后端、运维后台、商业化和 AI 适配器是维护中的代码资产，不代表当前客户端发行范围。

产品范围以 [文档入口](docs/README.md) 中标记的当前权威文档为准；实现能力以代码、自动化验证和真机证据共同为准。

## 仓库结构

```text
Lumen
├── apps
│   ├── harmony       # HarmonyOS 原生客户端
│   ├── backend       # 反馈、配置、权益等服务端代码资产
│   └── admin         # 运维后台代码资产
├── packages/shared   # 共享类型与接口契约
├── docs              # 当前文档入口与历史归档
├── third_party       # 第三方源码与随包许可
└── infra             # 暂缓启用的部署基线
```

## 本地开发

Node 侧使用 pnpm workspace：

```bash
pnpm install
pnpm check
pnpm release:check
pnpm --filter @lumen/backend dev
pnpm --filter @lumen/admin dev
```

HarmonyOS 客户端请使用 DevEco Studio 打开 `apps/harmony`，不要直接打开仓库根目录。详细构建、签名和真机说明见 [Harmony App README](apps/harmony/README.md)。

`pnpm check` 验证架构边界、类型和自动测试；`pnpm release:check` 还验证密钥、许可、Web 产物与 HAP 构建。两者都不能替代真实相机样片、目标 MatePad、色彩、内存和交互验收。

六类风光工作流可使用确定性数学 PNG 夹具做功能冒烟；生成命令、选材范围和待用户补测项目见 [风光专项验收清单](docs/quality/风光专项验收清单.md)。夹具与模拟器结果不得填写为真机画质证据。

## 维护原则

- 新功能不得绕过现有 Controller/Service 分层回流到 `Index.ets`。
- 图像预览、项目重开与导出必须共享明确的数据域和参数语义。
- 不改写源文件；临时文件、缓存和派生产物必须有所有者、容量和清理规则。
- 代码存在、按钮出现、构建成功和自动测试通过都不是发布完成的同义词。
- 文档新增或变更需在 [docs/README.md](docs/README.md) 登记状态、职责和核验基线；旧口径移入归档，不在活动目录继续并列。

## 文档

唯一入口：[Lumen 文档索引](docs/README.md)。
