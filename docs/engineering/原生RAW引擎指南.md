# 原生 RAW 引擎实施与发布指南

**状态**：现行专项参考；LibRaw 0.22.2 Native 基础链路已实现，真实相机白名单、transfer contract 与色彩验收未完成。
**更新**：2026-08-31
**跨层契约**：[运行时质量契约](./运行时质量契约.md)

> 本文记录代码事实和发布边界。Native 能构建、能输出 16-bit TIFF，只证明传感器基础链路已经进入工程；
> 未完成相机白名单、ColorChecker、高光/坏点/摩尔纹和目标设备性能回归前，不得写成 RAW 发布验收通过。

## 0. 给用户的准确解释与当前格式范围

RAW 是保存相机传感器样本与拍摄元数据的一类文件，不是某个必装软件。显影是把这些样本解释为可显示、可编辑的彩色图像，涉及黑电平、白平衡、去马赛克、相机颜色转换和显示映射。DNG 是一种用于 RAW 数据的公开格式，不等于已经显影的 JPEG/TIFF；把原片转为 DNG 并不会让 Lumen 当前关闭的 RAW 入口变成可用。[Adobe 对 RAW、显影和 DNG 的说明](https://helpx.adobe.com/camera-raw/desktop/get-started/overview-and-setup/introduction-camera-raw.html)、[Adobe DNG Converter 说明](https://helpx.adobe.com/camera-raw/desktop/dng-and-file-formats/adobe-dng-converter.html)支持这些职责划分；不能把其中的 Adobe 相机支持名单复制为本产品支持名单。

**Lumen 不需要安装 Adobe Camera Raw。** Camera Raw 是 Adobe 应用中的显影插件，不是所有 RAW 软件共同依赖的系统组件。本项目 `CMakeLists.txt → liblumen_raw.so → LibRaw` 已直接接入仓库内的 LibRaw 源码；本构建没有启用 Adobe DNG SDK，也不调用 Camera Raw 插件。LibRaw 的官方定位是可嵌入其他 RAW 转换器的解码库，而非完整摄影产品质量认证。[LibRaw 官方说明](https://www.libraw.org/docs)

对用户统一说：**“此版本不支持 RAW 原片，请先显影为 JPEG 或 PNG 后打开。”** 当前缺的是本产品的相机、颜色与设备验证，不是用户没有安装 Adobe 软件。可以使用用户已有的相机厂商工具、Camera Raw 或其他能够可靠显影原片的工具输出照片，但不要求用户购买或安装其中某一款。

### 0.1 入口必须分开描述

| 场景 | 当前实际格式与处理 | 不可扩大为的承诺 |
| --- | --- | --- |
| 普通图库、文件、单张系统分享 | `PhotoImportPolicy` 仅 JPEG/JPG、PNG，仍需签名、权限、尺寸与 ImageKit 解码通过 | 不能因为系统可解码 TIFF/WebP，就宣传普通入口已经开放它们 |
| 剪贴板系统像素图 | 用户授权后将系统提供的 PixelMap 编码为 PNG；可能是其他应用已经处理过的图像 | 不是原格式无损复制，也不是本产品完成 RAW 传感器显影的证据 |
| 剪贴板本地图片 URI | 既有候选 JPEG/PNG、TIFF、HEIF/HEIC、WebP/GIF/BMP 仍须实际系统解码；`ClipboardImageFormatPolicy` 与兼容页共用列表 | 尚未完成逐格式、动画、多页或全部编码变体验收；不能据此说 WebP 文件普通导入已开放 |
| 风光工作流文件输入、多张分享 | `WorkflowAssetPreflightMath` / `WorkflowCatalogService` 接受 JPEG/PNG、HEIF/HEIC、TIFF；发布可执行状态另由 `WorkflowAvailabilityService` 控制 | HEIF/TIFF 只是已有条件输入，不代表逐变体、高位深全链保真或正式工作流验收完成；不接受 WebP/GIF/BMP |
| 普通成片导出 | JPEG/PNG 为 8 位/通道；自研编码器可写 TIFF 16 位容器、sRGB ICC，但当前编辑画布有效精度仍为 8 位 | 不能把数值扩展为 16 位写入称为新增色阶；没有 DNG/WebP/HEIF 成片编码出口 |
| 系统图库、分享 | JPEG/PNG/TIFF 交付服务会请求系统接收，并以系统结果判断；TIFF 图库和外部应用兼容尚未完成验证，优先保存文件 | 不能照搬原型声称所有设备都禁止 TIFF 入库，也不能反向保证所有图库均支持 |
| 专项产物 | 工作流主要为 PNG；延时提供 PNG 序列或系统 H.264/MP4；HDR 辐照度分支另写 32F PFM | PFM 不是 RAW 原片；不能把内部/专项产物格式当作普通照片导出选项 |
| RAW（包含 DNG、RAW、CR2/CR3、NEF、ARW、RAF、ORF、RW2） | `RawFormatPolicy` 的相机发布证据当前为空，公开输入关闭 | 底层能识别后缀或 LibRaw 有相机解包代码不代表本产品已验证该型号 |

此表记录源码现状，不替代设备兼容测试。运行时设置页使用 `FormatCompatibilityService.snapshot()` 生成纯 `FormatCompatibilityModel`，区分可用、有条件、不可用和未验证；`verifiedCameras` 只来自 `rawReleaseCameraEvidence()` 的完整证据副本，当前为空。上游相机名单和开发用样本不进入该列表。组件只接收模型，不导入文件或解码服务；未完成能力仅保留本指南和产品规划，不新增“即将支持”按钮或虚假可操作入口。

### 0.2 本轮兼容性修复与剩余工作

- 已修复剪贴板仅按原后缀拦 RAW 的缺口：最终后缀与 MIME 共同判断，`image/dng`、`image/x-dng`、`image/x-adobe-dng` 即使来自无后缀、`.bin` 或误命名 `.jpg`，也在复制前拒绝；探测 ImageSource 和源句柄仍正确释放。运行测试入口是 `format-compatibility-runtime.test.mjs`，不使用真实用户照片做清理试验。
- **未完成、保持文档规划**：普通 TIFF/HEIF/WebP 导入及变体矩阵；动画/多页；全链有效高位深；真正逐机型发布列表；真实 RAW 色卡/高光/纹理/性能验证。当前 `isReleaseCamera` 仍未接入逐文件显影执行链；未来填充证据表前必须先补“实际解包 make/model → 逐机型允许/拒绝”检查与 DNG 类型/压缩/传递合同回归。不能只添加一条机型记录就把其他 RAW 一起开放。
- 源 RAW 永不改写；没有相机样片时仅完成代码与合成数据回归，仍保留“未验证”状态。当前缺口清单不是实施授权或本轮新增格式支持承诺。

## 1. 当前实现

- `third_party/libraw` 固定保存 LibRaw 0.22.2 官方源码、版权与双许可文件，构建阶段不联网下载。
- `apps/harmony/entry/src/main/cpp/lumen_raw.cpp` 提供异步 NAPI `decodeToLinearTiff`。
- `apps/harmony/entry/src/main/cpp/CMakeLists.txt` 把 RAW 引擎编译为独立 `liblumen_raw.so`；当前仅发行 Pad 触控清单，保留共享引擎不代表 PC/2in1 已受支持。
- ArkTS 通过 `NativeRawEngineService` 只传应用可访问的本地路径；系统 URI 必须先持久化到沙箱。
- 解码固定关闭自动提亮和显示 gamma，执行黑白电平、相机白平衡/矩阵、AHD 去马赛克和高光重建。
- 基础产物为 16-bit TIFF；交互预览使用同一 Native 解码器的 half-size 结果，全分辨率导出从同一基础像素派生。
- Native 返回源/RAW 尺寸、源/输出位深、颜色通道、方向、黑白电平、机型、白平衡和相机矩阵证据。
- 无法证明本地文件、位深或输出文件完整性时失败关闭，不回退并冒充 sensor-linear RAW。

候选扩展名、DNG MIME 和 release 证据集中在 `RawFormatPolicy`；首页、剪贴板与系统分享在证据表为空时均失败关闭。F16 与 RGBA8888 使用显式 transfer contract 和共享 tone kernel，F16 在线性工作阶段保留大于 1.0 的高光余量。剩余发布缺口是按 `make/normalizedModel` 登记真实样片、ColorChecker、目标设备资源与 ImageKit transfer 实测；这些证据完成前不能把 Native 基础链路写成公开相机支持。

## 2. 处理边界

当前 LibRaw 层承担：

1. 相机 RAW 格式解包和压缩数据读取。
2. CFA、黑白电平、坏值基础处理、相机白平衡与矩阵读取。
3. AHD 去马赛克、高光重建和线性 16-bit TIFF 基础输出。
4. 可审计的解码元数据与输出文件尺寸校验。

ArkTS 图像层继续承担：

1. 项目配方、非破坏参数、预览缓存和取消/进度。
2. 从基础 TIFF 派生预览、调整、合成和专业导出。
3. EXIF 展示与不影响像素正确性的兼容性探测。
4. 失败信息中文化、缓存清理和工程重开。

`dcraw_process()` 是 LibRaw 提供的 dcraw 风格后处理路径，上游将其定位为演示/测试及处理顺序参考；调用成功并不等于获得 Camera Raw、darktable 等产品的全部色彩、降噪或镜头能力。Lumen 当前选择该基础路径必须继续完成自己的画质验证与必要后处理建设，不以引擎名称替代验收。[LibRaw C++ 后处理 API](https://www.libraw.org/docs/API-CXX.html#dcraw_process)

## 3. 许可与供应链

LibRaw 以 LGPL-2.1 / CDDL-1.0 双许可发布。仓库当前按独立动态模块组织，并保留
`COPYRIGHT`、`LICENSE.LGPL`、`LICENSE.CDDL` 和固定上游版本说明。商业发布前必须完成
一次正式许可审查，确认商店包内 NOTICE、对应源码获取方式、修改补丁和动态模块分发方式满足
最终选择的许可；法律审查不能由构建成功替代。

工程侧已将 `COPYRIGHT`、`LICENSE.LGPL` 和源码获取说明原样放入 HarmonyOS
`resources/rawfile/third_party/libraw`，HAP 构建会随包携带；根目录
`THIRD_PARTY_NOTICES.md` 汇总当前使用版本、用途、修改状态与动态链接选择。
`pnpm licenses:check` 会逐字节核对随包副本，并阻止 `lumen_raw` 被静态链接或许可声明漂移。
这解决的是发布物缺文件和供应链事实不一致，不替代最终法律审查。

升级 LibRaw 时必须：

- 固定上游 tag 和源码摘要，不跟随浮动分支。
- 记录对上游文件的每一处补丁，不直接覆盖后失去来源。
- 重新执行畸形文件、相机白名单、内存峰值、耗时和像素基准。
- 同时构建全部目标 ABI，禁止只验证模拟器或单一架构。

## 4. 发布前 RAW 门禁

至少完成以下证据：

- 扩展名只用于候选识别；实际支持名单由唯一代码/数据源维护，不在本文复制机型数组。

- Sony ARW、Canon CR3/CR2、Nikon NEF、Fujifilm RAF、Panasonic RW2、Olympus ORF 和 DNG 白名单。
- 低 ISO、高 ISO、欠曝拉回、高光剪切、强反差、细密纹理和长曝光热噪样片。
- 黑白电平、白平衡、相机矩阵、方向和输出位深与固定参考工具一致。
- ColorChecker 中位 `DeltaE2000 <= 2.5`、95 分位不高于 5。
- 2K 代理与全分辨率导出在公共色域中位 `DeltaE2000 <= 1`。
- 24MP RAW 导入、调整、重开、导出和取消/恢复在当前目标 MatePad 设备矩阵通过；PC/2in1 属于下版本，须重新立项设备与输入验收，不纳入当前已支持范围。
- 损坏、截断、超大和不支持 RAW 给出可恢复错误，不崩溃、不产生伪结果。

标准样片执行完后使用 `pnpm regression:validate <报告路径>` 验证产物摘要、位深、性能和恢复证据。
该命令不读取相机传感器，也不能替代人工色彩与伪影检查。

## 5. 已退出的历史方案

早期 `globalThis` 桥接、`NativeRawBootstrap` 注入和 ImageKit 静默 fallback 已退出主链路。
ImageKit 的 `RGBA_F16` 只表示输出缓冲格式，不能单独证明源 RAW 有效位深或场景线性；
`rawfile` API 读取的是应用资源包，也不是相机 RAW 解码器。
