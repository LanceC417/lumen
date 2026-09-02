# M2 RAW 与栅格 Rec.2020 输入边界

> 状态：自动化核心与设备像素自检已接入；目标设备运行证据、真实 RAW/ICC 样片与普通画布生产接线待验
> Owner：图像引擎 / Harmony 客户端 / QA
> 最后核验：2026-09-02
> 代码基线：本文与实现、测试位于同一提交

## 1. 结论与边界

M2 已把 RAW 生产显影入口从 LibRaw sRGB 输出迁移到 `output_color=8`，并建立普通栅格与 Native 基础 TIFF 共用的 `RGBA_F16 + LINEAR_BT2020` ImageKit 转换边界。转换后会同时复检像素格式和 profile；不能复检的缓冲不得声明为 `SCENE_LINEAR_REC2020`。Debug 设备自检还会把固定 Rec.2020/gamma1 TIFF 交给同一条生产 sRGB 解码边界，并直接核对返回像素，从而区分“真实转换”与“只换标签”。

这不代表全产品已经切换到宽色域。旧项目和普通画布仍按 `LEGACY_SRGB_UNORM8` 解释；普通栅格适配器在 M2 中作为可执行边界存在，但在 M3B 分块合成和 M3A 输出映射完成前不替换旧预览、合成或导出入口。RAW 若因设备能力降级到 `RGBA_8888`，证据会明确记录为 sRGB 编码缓冲，不把 Native 基础 TIFF 的线性事实冒充成当前工作缓冲事实。

实现与证据入口：

- [lumen_raw.cpp](../../apps/harmony/entry/src/main/cpp/lumen_raw.cpp)：固定 LibRaw `output_color=8` 与 Native 输出身份；
- [WorkingRasterColorContracts.ts](../../apps/harmony/entry/src/main/ets/services/render/WorkingRasterColorContracts.ts)：LibRaw、ImageKit 与缓存的稳定身份；
- [WorkingRasterImageService.ets](../../apps/harmony/entry/src/main/ets/services/render/WorkingRasterImageService.ets)：真实像素转换、profile 复检和取消清理；
- [RawDevelopmentService.ets](../../apps/harmony/entry/src/main/ets/services/raw/RawDevelopmentService.ets)：RAW 全尺寸/预览接线与显式降级；
- [WorkingRasterColorDeviceFixtureMath.ts](../../apps/harmony/entry/src/main/ets/services/dev/WorkingRasterColorDeviceFixtureMath.ts)：固定 TIFF/ICC、期望像素与失败模式判据；
- [WorkingRasterColorDeviceSmokeService.ets](../../apps/harmony/entry/src/main/ets/services/dev/WorkingRasterColorDeviceSmokeService.ets)：通过生产解码边界生成真机像素证据；
- [working-raster-color-m2.test.mjs](../../apps/harmony/tests/working-raster-color-m2.test.mjs)：矩阵、LibRaw、ImageKit、缓存和取消守卫。

## 2. 可审计数据流

```text
RAW 原片
  → 固定 LibRaw：output_color=8、gamma=1、16-bit TIFF + Rec.2020 ICC
  → Native 返回并校验：8 / REC2020_D65 / SCENE_LINEAR / profile ID
  → ImageKit desiredColorSpace=LINEAR_BT2020、desiredPixelFormat=RGBA_F16
  → 复检 PixelMap 格式与 LINEAR_BT2020 profile
  → RAW 调整、结果证据与图层元数据

普通带 profile 栅格
  → ImageKit 读取源 ICC/profile 并转换像素
  → 同一个 LINEAR_BT2020 + RGBA_F16 复检边界
  → 等待 M3B 生产图接线

Debug 设备自检
  → 运行时生成 4×1 RGB16 TIFF + 固定 LibRaw 风格 Rec.2020/gamma1 ICC
  → 调用生产 decodeSrgbRgba8888，而非测试专用转换器
  → 读取 RGBA8888 像素并与离线矩阵 + sRGB OETF 期望值比较
  → 同时要求结果远离“线性码值直接量化后只换 sRGB 标签”的失败样本
```

预览是明确的有限输出边界：Native Rec.2020/D65 线性半尺寸 TIFF 由 ImageKit 显式转换为 sRGB RGBA8888，再应用预览配方。预览缓存身份包含完整色彩管线版本，不能复用旧 sRGB 解码缓存。

## 3. 单一事实来源与容差

仓库的 [WorkingColorSpaceMath.ts](../../apps/harmony/entry/src/main/ets/services/render/WorkingColorSpaceMath.ts) 矩阵由标准原色与 D65 推导，是内部色彩数学的权威。LibRaw 自带 `rec2020_rgb` 只是固定第三方解码器的实现事实，不复制到业务代码，也不反向覆盖仓库矩阵。

自动门禁从固定 LibRaw 源码读取该矩阵，并要求逐元素最大绝对差不超过 `0.00006`。升级 LibRaw、修改权威矩阵或超过容差时测试必须失败并触发重新评审；不得通过扩大容差静默接受漂移。门禁同时核对 `out_rgb[]` 的 Rec.2020 项、ICC 分配以及 TIFF `34675` ICC tag 写入路径。

稳定身份如下；任何像素语义变化都必须升级版本：

| 边界 | 身份 |
| --- | --- |
| LibRaw 基础 TIFF | `LIBRAW_REC2020_D65_GAMMA1_V1` |
| ImageKit F16 工作图 | `IMAGEKIT_LINEAR_BT2020_V1` |
| ImageKit 兼容降级 | `IMAGEKIT_SRGB_V1` |
| RAW 预览缓存 | `LIBRAW8_REC2020_LINEAR_TO_IMAGEKIT_SRGB_V1` |

## 4. 转换、降级与证据规则

1. `desiredColorSpace` 请求 ImageKit 按源 profile 改写像素；禁止对未知像素调用 `setColorSpace` 后把换标签称为转换。
2. F16 路径只在返回 `RGBA_F16` 且 `getColorSpace()` 精确复检为 `LINEAR_BT2020` 后成立。
3. 设备不能提供该组合时，RAW 允许显式降级到经过 sRGB profile 复检的 `RGBA_8888`；结果的 primaries、transfer、profile ID、验证状态和有效位深都按实际缓冲记录。降级 warning 必须保留 `TARGET_PROFILE / DECODE / IMAGE_INFO / PIXEL_FORMAT / PROFILE_VERIFICATION` 阶段及平台错误，不再把 profile 复检失败与单纯 F16 不支持混为一类。
4. `sceneLinearVerified` 仅在 F16、scene-linear、Rec.2020/D65 和 profile 已验证四项同时成立时为真。
5. 显影结果的工作原色、transfer、profile ID 和验证状态随 RAW 图层保存并经过会话深复制，项目恢复后不靠位宽或文件扩展名重新猜测。
6. 16-bit TIFF 容器、F16 PixelMap 和 RAW 源位深是三类不同证据；其中任一项不能替代另外两项。

## 5. 取消、资源和缓存合同

- 普通栅格适配器在创建 PixelMap 前、异步返回后、读取信息及 profile 复检后检查取消。
- 异步转换完成后才发现取消或复检失败时，已创建的 PixelMap 必须在 `finally` 中释放；取消不得返回晚到的工作图。
- RAW F16 路径收到取消后不能进入 RGBA8888 第二次解码；Native 侧取消错误保持 `CANCELLED`，不能归一化成一般解码失败。
- RAW 预览基础缓存和配方缓存都包含色彩管线 ID。只改参数可以复用同版本基础缓存；修改矩阵、profile、transfer 或转换顺序必须使旧缓存失效。

## 6. 自动门禁

M2 自动证据至少覆盖：

1. 仓库权威矩阵与固定 LibRaw 近似矩阵的冻结容差；
2. Native `output_color=8`、Rec.2020 ICC 生成/写入以及 ArkTS 声明一致；
3. ImageKit `RGBA_F16 + LINEAR_BT2020` 转换、格式/profile 复检与禁止换标签；
4. 取消时的二次检查、晚到 PixelMap 释放和 RAW 禁止取消后降级；
5. RAW 管线证据只在完整身份成立时声明 scene-linear Rec.2020；
6. 预览缓存因色彩管线版本变化而失效；
7. RAW 图层保存并深复制工作 profile 身份和验证状态；
8. 设备默认 `adjustment-preview` 自检必须通过 4×1 Rec.2020/gamma1 TIFF 的真实像素转换：12 个 RGB 通道相对离线期望最大误差不超过 6 个 8-bit 码值，且每通道与只换标签失败样本至少相差 20 个码值；主机门禁同时冻结最小设计间距 `26 ≥ 6 + 20`，夹具源文件和 alpha 不得改变。临时 TIFF 由创建服务在 PixelMap、ImageSource 和 FD 释放后删除，清理失败不得覆盖原始转换错误。
9. ArkTS、Native 构建、HAP 打包、签名与既有告警基线不回归。

定向命令：

```bash
node --test \
  apps/harmony/tests/working-raster-color-m2.test.mjs \
  apps/harmony/tests/workflow-native-smoke.test.mjs \
  apps/harmony/tests/raw-pipeline-evidence.test.mjs \
  apps/harmony/tests/raw-preview-math.test.mjs \
  apps/harmony/tests/photographic-pipeline-runtime.test.mjs

pnpm harmony:device:smoke -- --case adjustment-preview --output /tmp/lumen-device.json
```

设备命令会安装当前签名 HAP、绑定唯一 HDC 目标并保存 HAP/hilog 哈希。`LumenAdjustmentSmoke COLOR_CONVERSION` 与最终 `DONE` 摘要同时携带期望/实际像素、最大误差、与只换标签样本的最小距离及源文件未改写证据；任一判据失败时整个默认设备门禁失败。

## 7. 尚未完成

- 设备像素自检实现及 CI 接线已经完成，但当前提交尚未取得目标 HarmonyOS 设备的实际运行日志；必须在设备 runner 上执行默认 `adjustment-preview` 并归档证据，不能以主机单元测试或 HAP 构建代替。
- 必须在目标 HarmonyOS 设备上继续使用多机型 RAW、带 sRGB/P3/自定义 ICC 的普通栅格和高饱和色卡，保存转换前后 profile、像素指标、耗时、峰值内存与截图；4×1 合成夹具只证明平台转换语义，不代替真实摄影样片验收。
- M3A 已冻结按 display/scene 来源分流的 Rec.2020 到 sRGB/Display P3 CPU 参考和自动证据，并仅接入 M3B-B6 单个普通图片图层能力切片；多层、组、几何裁切与 LUT 仍未进入生产输出，M2 也仍不允许用逐通道钳制或 M0 存储边界冒充最终输出算法。
- M3B-B6 已冻结分块、累计 halo、Float32 融合、动态几何源 rect、蒙版共坐标、八种显式域混合、自校验持久缓存与共享输出 tile 核心；单个普通图片图层已经通过本模块的真实 `RGBA_F16 + LINEAR_BT2020 + desiredRegion` 边界进入预览/导出 sink，并接通无裁切几何及区域蒙版。该入口只属于显式 v2 F16 项目，多层/组/几何裁切/LUT 仍失败关闭，普通栅格适配器不能成为旧项目的默认入口。
- M4 才能评审新项目默认工作域、旧项目显式迁移和外观变化披露。

完成这些项之前，对外只能表述为“RAW/栅格 Rec.2020 输入边界自动核心与设备自检已接入”，不能表述为“目标设备已验证”或“全链 F16 宽色域已完成”。
