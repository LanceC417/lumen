# 原生 RAW 引擎实施与发布指南

**状态**：现行专项参考；LibRaw 0.22.2 Native 基础链路已实现，真实相机白名单、transfer contract 与色彩验收未完成。
**更新**：2026-08-30
**跨层契约**：[运行时质量契约](./运行时质量契约.md)

> 本文记录代码事实和发布边界。Native 能构建、能输出 16-bit TIFF，只证明传感器基础链路已经进入工程；
> 未完成相机白名单、ColorChecker、高光/坏点/摩尔纹和目标设备性能回归前，不得写成 RAW 发布验收通过。

## 1. 当前实现

- `third_party/libraw` 固定保存 LibRaw 0.22.2 官方源码、版权与双许可文件，构建阶段不联网下载。
- `apps/harmony/entry/src/main/cpp/lumen_raw.cpp` 提供异步 NAPI `decodeToLinearTiff`。
- `apps/harmony/entry/src/main/cpp/CMakeLists.txt` 把 RAW 引擎编译为独立 `liblumen_raw.so`，Pad 与 2in1 共用。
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
- 24MP RAW 导入、调整、重开、导出和取消/恢复在当前发行设备矩阵通过；当前先验收目标 MatePad，只有对外承诺 2in1 前才把真实 2in1 加入强制矩阵。
- 损坏、截断、超大和不支持 RAW 给出可恢复错误，不崩溃、不产生伪结果。

标准样片执行完后使用 `pnpm regression:validate <报告路径>` 验证产物摘要、位深、性能和恢复证据。
该命令不读取相机传感器，也不能替代人工色彩与伪影检查。

## 5. 已退出的历史方案

早期 `globalThis` 桥接、`NativeRawBootstrap` 注入和 ImageKit 静默 fallback 已退出主链路。
ImageKit 的 `RGBA_F16` 只表示输出缓冲格式，不能单独证明源 RAW 有效位深或场景线性；
`rawfile` API 读取的是应用资源包，也不是相机 RAW 解码器。
