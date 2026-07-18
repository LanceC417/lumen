# Lumen Harmony App

该目录是 Lumen 鸿蒙原生客户端。默认入口只展示接入真实本地会话、像素处理或系统交付能力的功能，不加载演示项目、假任务、假进度或预置处理结果。当前可运行链路覆盖正式项目编辑器、六类风光多帧工作流、单张 RAW 路径、项目/任务恢复和真实文件交付。

## 目标

- 当前 `entry` 只声明 `tablet`，先收口 MatePad 横屏触控、性能和稳定性；PC / 2in1 后续使用独立入口复用同一领域模型和图像引擎，避免平板桌面被系统叠加 PC 角标。
- 一套核心原生代码，通过 ArkUI 断点、窗口尺寸、输入方式和面板密度做适配。
- 产品 V1 要求 PC / Pad 同期发布；后续应按商店交付、签名和设备能力决定继续共用入口还是拆分产品包，并复用领域状态和 Native 图像引擎。
- API 版本约束在 23 及以上。
- 优先使用 HarmonyOS 原生 ArkTS / ArkUI / Kit 能力。
- 默认中文界面。
- 自动跟随系统深色/浅色模式。
- 保留 RAW、图层、反馈、AI Agent / MCP 接口扩展点。

## 开发方式

使用 DevEco Studio 打开 `apps/harmony`，不要直接打开仓库根目录 `Lumen`。仓库根目录是 pnpm monorepo，DevEco 只会把 `apps/harmony` 识别为 HarmonyOS 工程。

产品兼容底线是 HarmonyOS `6.1.0` / API `23+`。当前 `build-profile.json5` 已声明 `compatibleSdkVersion: 6.1.0(23)`，并使用本机 `6.1.1(24)` 工具链作为 target SDK 构建。`oh-package.json5`、`hvigor/hvigor-config.json5` 和模块 `oh-package.json5` 中的 `modelVersion: 6.1.0` 是 Hvigor 工程模型版本，不等同于系统 API。API 23 兼容声明仍必须以 API 23 真机安装、启动和逐项操作回归为最终证据，不能只依据元数据或 API 24 编译结果。

注意：`@ohos/hvigor-ohos-plugin` 不要写入 `oh-package.json5` 的 `dependencies` 或 `devDependencies`。当前 ohpm 仓库不会把它作为普通 ohpm 包安装，写入后会导致 `ohpm install --all` 报 404。

如果导入时报“无法打开项目，选择一个 OpenHarmony 或 HarmonyOS 项目”，优先检查：

1. 选择路径是否为 `apps/harmony`。
2. 根目录是否存在 `hvigorfile.ts`。
3. 根目录是否存在 `hvigor/hvigor-config.json5`。
4. `entry` 模块是否存在 `entry/hvigorfile.ts` 和 `entry/oh-package.json5`。
5. 三处 `modelVersion` 是否统一为 `6.1.0`；不要用它判断应用兼容 API。

## 真机运行签名

真机安装 HAP 必须配置签名。可提交的仓库版本不得保存签名材料；开发者本机的 `build-profile.json5` 可以由 DevEco 临时写入调试签名，因此命令行究竟生成 signed 还是 unsigned HAP 取决于该本机配置。DevEco Studio 如果提示 `no signature file` 或 `failed to install bundle`，不是代码运行错误，而是当前构建产物没有被真机认可的签名文件。

签名配置要求：

1. 打开 `Project Structure` -> `Signing Configs`。
2. 勾选自动生成签名文件，或选择已有调试证书和 Provisioning Profile；`signing-config.example.json5` 只用于核对表单字段，不会被 Hvigor 读取。
3. 点击“应用”或“确定”后，检查 `build-profile.json5`：除了 `app.signingConfigs` 存在 `name: "default"`，`app.products` 中的 `default` 产品还必须包含 `"signingConfig": "default"`。只有材料没有产品绑定时，Hvigor 仍会生成并部署 `entry-default-unsigned.hap`，真机会报 `9568320 / no signature file`，而允许未签名调试包的模拟器可能正常运行。
4. 包名必须和 `AppScope/app.json5` 中的 `bundleName` 保持一致，当前为 `com.lumen.app`。
5. 如果运行配置或旧安装包仍引用旧包名，需要先卸载旧应用，再重新运行。
6. `local.properties`、证书、Profile、密钥库、本机绝对路径和密码都属于本机配置，不提交到仓库。提交前必须检查 `build-profile.json5`，移除 DevEco 写入的 `signingConfigs` 与产品 `signingConfig` 引用。
7. 如果签名材料或密码曾进入 Git 历史，仅从当前文件删除并不等于安全；应立即在开发者后台吊销并重新生成证书、Profile 和密钥库口令。

修复绑定后重新构建时，日志必须出现 `SignHap`，运行日志上传的路径应为 `entry-default-signed.hap`。若 DevEco 仍引用旧的 unsigned 产物，先执行 Clean Project / Rebuild Project，再重新运行。

当前 Pad 调试包版本为 `0.1.3 (4)`。该包继续保持 tablet-only 和 1024 × 1024 图标；调色/细节改为稳定底帧上的后台最新帧渲染，普通图片在进入画布前统一生成方向归一化 Pad 代理。覆盖安装后若桌面仍显示旧 PC 角标，应先卸载 `com.lumen.app` 再安装新 signed HAP，以清除旧清单和启动器图标缓存。

提交前可在仓库根目录运行 `pnpm security:check`；检查只报告可疑文件名，不回显凭据内容。

当前客户端已经接通以下可执行链路：

1. 系统文件、图库和剪贴板单图导入，空白画布，以及多帧素材集复制入沙箱与完整性校验。
2. ImageKit 图片信息、缩略分析、EXIF 读取、RAW 候选识别和可恢复 RAW 显影配方。
3. 项目库、自动保存、读回校验、24 步撤销/重做和工作流任务/checkpoint 恢复。
4. 触控优先画布：一指选择/移动、双指缩放、长按聚焦；图层行纵向拖动排序、右滑入组、组内左滑移出、顶层左滑删除。
5. 图片、透明像素、文字、形状、可导入 TTF/OTF 字体、嵌套图层组、剪贴到下方和非破坏调整图层；组/调整层/剪贴层使用与最终导出相同的完整合成预览。
6. 曝光、主/R/G/B 曲线、HSL、三向色彩分级、细节、Orton 柔光、高光扩散、天空/雾气渐变平滑、镜头畸变/色差/暗角/透视/地平线、画布取色、栅格蒙版和局部修复；蒙版服务可离线从真实本地图像生成顶部连通天空、天空互补地景和多通道局部峰值星点，并持久化为可替换/并集/交集/相减、反转、密度调整、复制粘贴和画笔修边的 `GRAY_ALPHA_8` PNG。
7. JPEG、透明 PNG、16-bit TIFF 与批量导出，系统选择保存位置，支持原尺寸/等比或指定尺寸、输出锐化和基础元数据保留/移除。JPEG/PNG 会把 sRGB、Display P3、Adobe RGB 选择映射为真实 ImageKit 像素转换并在落盘后复检；自研 TIFF 只允许 sRGB，并写入可识别的内嵌 ICC，不会用文案冒充宽色域。风光 PNG 同样执行 profile；条带大图选择宽色域时超过 1200 万像素会明确停止，避免整图转换耗尽 Pad 内存。工作流原尺寸 PNG 不经画布重编码：保存选择器将直接复制原产物，并复核字节数、PNG 签名、IHDR 和 IEND，因此条带写出的 100MP 以上成片可直接交付。
8. HDR、景深合成、平均/中值/最大/最小堆栈、特征匹配全景、银河堆栈与缩星、延时去闪/稳定 PNG 序列及 H.264/MP4 编码；成片回写原项目并保存可重跑配方。去人和银河轨迹候选来自真实时序检测，延时可读回产物中的逐帧曝光偏差、相对清晰度、对齐置信度、坏帧原因和真实亮度曲线。用户逐项保留或删除后会生成新任务重算，而不是修改旧结果标签。
9. 多帧复核会从真实 EXIF 拍摄时间、曝光、焦段、光圈和 ISO 中恢复拍摄顺序，结合 3×3 像素亮度结构、时间间隔、焦段和画面比例给出素材分组建议；建议不会静默排除文件，用户可直接拖动更正。然后执行缩略质量评分、噪声估计、参考帧建议/手动指定、多尺度亚像素二维平移配准、置信度与重叠率拒绝。全景另有网格特征、双向匹配、Lowe 筛选、RANSAC、全局位姿图、逆向相似变换、曝光/白平衡补偿、动态接缝、可在成对图像上直接点按的手工控制点和地平线校正，并使用条带写出避免按整张超大成片分配内存。
10. 产品反馈接口支持用户主动截取当前 Lumen 界面、选择 JPEG/PNG、附加最小诊断摘要和提交前逐项删除；服务不可达时正文与附件一起写入本地待发送队列，不显示伪造的服务端成功结果。服务端附件独立落盘，运维后台可鉴权下载和永久删除。
11. 远程配置与订阅权益：从真实 `/config`、`/entitlements/current` 拉取完整契约，持久化安装级设备身份和最近一次有效服务端结果；离线仅使用未过期的短期权益，功能入口与执行前检查统一经过 `FeatureGateService`，未收到任何服务端配置时不会凭本地假状态锁定或解锁功能。
12. AI Engine / Agent / 类 MCP 仅作为 V1 代码契约保留，默认没有注册提供方，因此不显示无法执行的产品入口。后续提供方必须声明本机/云端位置；云端素材传输要求用户明确确认，结果只能作为新图层、新蒙版或新调整交付，破坏性工具必须单独确认。

### Pad 性能与输入响应

- 冷启动只读取轻量项目索引，不自动恢复完整历史，也不在首帧发起像素预览；项目和编辑历史在用户明确打开项目时加载。
- 底图保持常驻，精确 PNG 作为独立覆盖层原子替换；代理加载或切换时不再清空唯一图像造成白屏。曝光、对比度、白平衡和饱和度由 ArkUI 直接预览，自然饱和度先给出即时近似、松手后由精确像素管线替换。
- HSL、曲线、清晰度、降噪、LUT 等复杂调整在 Pad 上使用最长边 540px 的交互代理，并经 420ms 防抖后进入可取消的 TaskPool 工作线程。几何校正在拖动时节流生成 320px 帧、松手后生成 540px 帧；几何重采样与此前累积调整都在同一工作线程执行，不占用 UI 主循环。
- 普通单图层在撤销、重做和项目恢复时不会生成无用的全画布合成；只有组、调整图层、剪贴与复杂风光光效需要完整合成。Pad 合成代理限制为 540px，并以 520ms 合并连续请求。
- 系统返回在编辑器内先返回项目首页；带 EXIF Orientation 的竖图会生成方向复位显示代理。RAW 导入直接进入编辑器并在后台准备 900px 中性 PNG 预览，不再自动弹出阻塞显影框；全分辨率显影仍由用户明确点击“RAW 显影”启动。
- 底部 Dock 的命中层明确高于全画布手势层。上述降级只影响交互代理，最终导出始终读取原始像素并按用户选择的完整尺寸运行。
- `APP_INPUT_BLOCK`、工具点击延迟或系统“应用无响应”都属于缺陷，不能解释成正常后台加载。真机回归必须覆盖冷启动立即点工具、连续拖动复杂滑块、撤销/重做和组图层合成。

### 发布安全与启动一致性

- 外部系统分享最多接收 500 张。复制前后都按真实文件大小校验，单文件上限为 4 GiB，所有尚未处理的分享收件箱合计上限为 8 GiB；连续多个 Want 共享同一预算，不能按批次绕过。每个文件复制前还会读取应用数据卷的实时总量和可用量，至少保留 1 GiB 且不少于卷总量 10% 的系统空间。受限文件不会写入，界面会提示清理空间、减少每批数量、转换文件或改用主动“文件 / RAW 导入”。
- 发布运行日志只记录固定失败分类，以及文件数量、布尔状态等无用户身份的安全值；不公开项目 ID、设备 ID、URI、沙箱路径、文件名、异常正文、服务端响应正文或用户反馈内容。需要排障时使用受控产品事件的白名单分类，不从设备日志回捞用户素材信息。
- 启动窗口浅色背景使用与应用根容器一致的 `#E9EDF2`，深色资源使用 `#0E1011`；主窗口创建和系统主题切换时再次同步窗口底色。启动图使用现有透明资源，避免启动图退出到 ArkUI 首帧之间露出系统默认白底。

### RAW 精度事实边界

当前单张 RAW 链路会验证全尺寸解码、真实输出文件头和 DNG 传感器标签，但解码后端仍是
ImageKit 返回的已处理 RGB `PixelMap`。HarmonyOS API 23/24 的公开 ImageKit/NDK 契约没有向
应用暴露未处理 Bayer/CFA 平面，因此当前版本没有可审计的 Lumen 黑白场、坏点修复、去马赛克、
相机矩阵或 scene-linear 管线。

- `RGBA_F16` 只表示工作缓冲使用半浮点存储，不等于来源保留了 16 位有效信号。
- 16-bit TIFF/PNG 文件头只证明输出容器位深；若来源有效精度不能证明，结果不会标记成有效高位深成片。
- DNG 前缀探测会独立验证 DNGVersion、CFA 尺寸/位深/排列、压缩、黑白场、ColorMatrix 和
  AsShotNeutral，但“标签存在”不等于当前解码器消费了传感器样本。
- 已用一张 Sony ZV-E1 DNG 做只读离线探测：主传感器目录为 `4262 × 2848`、16-bit、RGGB、
  JPEG Lossless tiled，关键显影标签完整；它仍需要 Native sensor decoder 才能进入真正 scene-linear 管线。

本机开发环境没有可链接到 OpenHarmony ABI 的 LibRaw/rawspeed/DNG SDK。系统 SDK 内的
`librawfile.z.so` 是应用资源文件访问 API，不是相机 RAW 解码器；Homebrew 的 libtiff/jpeg/lcms
是 macOS ABI，不能直接装入 HAP。完整 RAW MVP 的解除条件是：评审并引入可交叉编译的 RAW
引擎（例如按 LGPL/CDDL 合规使用 LibRaw），建立相机配置与标准样张库，再通过 ColorChecker、
高光、有效精度和预览/导出一致性门禁。在这些条件满足前，仓库只把当前能力称为
“ImageKit 全尺寸 RGB 显影”，不称为完整 sensor-linear RAW。

当前引擎边界：多帧解码仍为 ImageKit 8-bit RGBA；HDR、景深、通用堆栈、银河和延时的对齐已在 TaskPool 内估计平移、有界旋转与尺度，但不含光流或单应矩阵。全景已经实现 RANSAC、全局相似变换和手工控制点，但不是完整单应矩阵/束调整，多尺度融合目前是两尺度近似，严重视差仍可能需要手工控制点。语义蒙版是可解释的本地风光启发式而非神经网络模型，树枝、雾中山脊、倒影、飞机灯和远处灯光可能需要画笔修边；银河已分别建立星空/地景两套相似变换、独立堆栈、天空边界合成和时序轨迹逐项处理，但尚无独立单应、光流或稠密形变场。这些项目仍属于发布前质量门禁。

本地验证：

```bash
cd ../..
pnpm test:harmony

cd apps/harmony
DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk \
  /Applications/DevEco-Studio.app/Contents/tools/node/bin/node \
  /Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/bin/hvigor.js \
  assembleHap --mode module -p module=entry@default -p product=default -p buildMode=debug --no-daemon
```

反馈、远程配置和权益服务地址统一来自资源 `backend_base_url`。仓库默认留空，应用会使用本地反馈队列并把权益页标记为“本机模式”，不会把设备上的 `localhost` 误当作服务端；联调时填写本机局域网地址，发布时填写已部署的 HTTPS 地址。权益 HMAC 密钥只保留在服务端，客户端不内置密钥，也不会把本地字段伪装成已购买状态。

开发规范见：

- `../../docs/008-鸿蒙开发规范.md`
- `../../docs/004-V1-MVP开发计划.md`
