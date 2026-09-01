# Lumen Harmony App

> 当前应用版本：`0.2.0`（versionCode 6）
> 当前产品阶段：S1—S2 基础专业能力；六类风光工作流进行调试版集成验证
> 产品与质量入口：[`docs/README.md`](../../docs/README.md)

该目录是 Lumen 的 HarmonyOS 原生客户端。公共产品主路径聚焦单张照片的导入、四模式编辑、历史、项目保存和导出；六类多帧工作流已接入调试版验证工作台，但尚未通过公共发行验收。商业化和 AI 代码仍是保留资产，不代表当前公共发行范围。

## 平台边界

- `entry.deviceTypes` 仅声明 `tablet`，当前范围为 HarmonyOS Pad 横屏触控。
- PC/2in1、键盘、鼠标、触控板、手写笔压感/悬停及其他硬件/系统属于下版本；现有底层储备不在当前输入策略中启用，数值精确输入仍可触控完成。
- 兼容底线为 HarmonyOS `6.1.0` / API `23`；当前 target 为 HarmonyOS `6.1.1` / API `24`。
- `modelVersion: 6.1.0` 是 Hvigor 工程模型版本，不等于系统 API。
- API 23 兼容必须以 API 23 真机安装、启动和逐项回归为证据，不能只凭 API 24 编译成功。

## 打开与构建

用 DevEco Studio 打开 `apps/harmony`，不要打开仓库根目录。如果提示“无法打开项目”，依次检查：

1. 当前目录是否为 `apps/harmony`；
2. `hvigorfile.ts` 和 `hvigor/hvigor-config.json5` 是否存在；
3. `entry/hvigorfile.ts` 与 `entry/oh-package.json5` 是否存在；
4. 三处 `modelVersion` 是否一致。

不要把 `@ohos/hvigor-ohos-plugin` 写入普通 `dependencies` 或 `devDependencies`；当前 ohpm 仓库不会按普通包提供它。

仓库根目录自动验证：

```bash
pnpm check
pnpm release:check
```

本机 Harmony 构建：

```bash
cd apps/harmony
DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk \
  /Applications/DevEco-Studio.app/Contents/tools/node/bin/node \
  /Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/bin/hvigor.js \
  assembleHap --mode module -p module=entry@default -p product=default \
  -p buildMode=debug --no-daemon
```

构建与自动测试通过不等于目标设备上的触控、色彩、RAW、大图内存或视觉验收通过。

## 真机签名

真机安装 HAP 必须配置签名。仓库不得保存证书、Profile、密钥库、密码或本机绝对路径。

1. 在 DevEco `Project Structure → Signing Configs` 生成或选择调试签名。
2. 确认 `build-profile.json5` 既包含名为 `default` 的签名材料，也在 `app.products.default` 绑定 `signingConfig: "default"`。
3. 包名必须与 `AppScope/app.json5` 一致，当前为 `com.lumen.app`。
4. 构建日志应出现 `SignHap`，部署目标应为 `entry-default-signed.hap`。
5. 提交前移除 DevEco 写入的签名材料与产品绑定，并运行 `pnpm security:check`。

若秘密曾进入 Git 历史，仅删除当前文件不够；必须在平台侧吊销并轮换。

## 当前公共主路径

- 首页并列“从图库打开”“从文件打开”“新建画布”；剪贴板位于次级操作区。普通文件/图库导入接受 JPEG、PNG、TIFF、HEIF/HEIC、WebP、BMP、GIF 候选并继续做真实签名、权限、尺寸和设备解码校验；GIF 动画只取首帧。
- 项目库、自动保存、读回校验、恢复与原子保存。
- 触控画布和四个一级模式：调整、局部、图层、裁切。
- 曲线、HSL、色彩分级、LUT、细节、光学、蒙版、修复、文字、形状、组和常用合成。
- JPEG、PNG、16-bit 容器 TIFF、尺寸、元数据、锐化与系统保存选择器；普通画布当前有效工作精度仍为 8-bit，RAW Native 线性工作图是另一条专项路径。
- 反馈的本地待发送队列；服务未配置时不伪造服务端成功。
- 首页和编辑器设置入口：简体中文/English、跟随系统/深色/浅色、减少动态效果、使用指南、反馈与实际包版本。偏好成功写盘后生效，返回保留编辑项目；语言不改写用户名称和内部业务标识。
- 系统启动窗和首页复用矢量品牌资源；应用内约 520ms 冷启动过渡不阻挡操作，减少动态效果、读屏或非首页场景跳过，热恢复不重播。视觉与读屏体验仍需目标设备验收。

### 重要事实边界

- 历史在单次会话和项目落盘中均最多保留 50 步；从旧节点继续编辑前确认截断未来分支。
- 随包 LibRaw 0.22.2 已开放文件、图库、系统分享和工作流的 RAW 基础导入/显影链；剪贴板不保留传感器原片语义，因此 RAW 明确引导到文件入口。`RawCapabilityFactory` 描述引擎能力，相机发布证据表仍为空；设置页必须把“引擎可用”和“相机/色彩已验证”分开显示，不能用任一方替代另一方。
- HDR、景深、堆栈、全景、银河和延时通过 `WorkflowAvailabilityService` 判断入口；仅 `BuildProfile.DEBUG` 调试构建返回六类可执行卡片，界面按任务语义显示“可用”和素材要求，不再暴露“开发验证”标签。首页只展示可启动项，已移除筹备卡；正式构建无可用项时显示空态，不因文案调整放开发布门禁或服务端 Pro 权益策略。
- 后端配置、权益、华为账号/IAP 和 AI 适配器不是当前产品承诺；未配置提供方时不得显示无法执行的入口。

### 风光工作台开发验证

首页专项卡进入选材与自动检查，宽窗口三栏展示素材、预览和诊断/配方，窄窗口按区域切换；持久任务运行页展示真实阶段、暂停/取消/恢复、结果与已有诊断图。第五阶段复用编辑器的精调、来源修补和导出，不建立第二套编辑器。

数学夹具生成器、逐工作流选择范围和真实摄影样片后验见 [风光专项验收清单](../../docs/quality/风光专项验收清单.md)。当前多帧输入为 8 位 RGBA 解码；HDR 32F PFM 仅表示浮点计算输出。视频完成后可保存 MP4，工作台本身不提供视频播放。模拟器链路可用不代表目标设备画质、性能或发布验收通过。

## RAW 与图像质量

- Native 主链固定使用 LibRaw 0.22.2，完成 RAW 解包、黑白电平、相机白平衡/矩阵、AHD 去马赛克和高光重建，并生成线性 16-bit 工作图。
- 扩展名只表示候选 RAW，不表示相机受支持。公开 release 必须有数据驱动的 make/model 白名单、授权样片、ColorChecker、导出一致性和目标设备资源证据。
- F16 与 RGBA8888 已使用显式 transfer contract，共享 tone kernel；F16 保留大于 1.0 的线性余量，8 位只在编码边界钳制。ImageKit 的设备实际色彩语义仍须 ColorChecker 验证，不能把代码合同写成画质验收完成。
- 大图上限必须基于全管线并发缓冲和真机峰值，不得只依据单个 RGBA 缓冲估算。

详细契约见：

- [原生 RAW 引擎指南](../../docs/engineering/原生RAW引擎指南.md)
- [V1 基础专业能力 PRD](../../docs/product/V1基础专业能力PRD.md)
- [质量风险与处置路线](../../docs/quality/审核与质量改进路线.md)
- [运行时质量契约](../../docs/engineering/运行时质量契约.md)

## 服务配置

反馈、远程配置和权益服务地址来自资源 `backend_base_url`。仓库默认留空：应用使用本地反馈队列，商业能力不进入当前公共范围。联调时填写可访问的局域网或 HTTPS 地址；服务端密钥不得内置客户端。
