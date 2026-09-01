# 多帧、几何、RAW 与视频算法对照审计（2026-08-31）

> 状态：现行阶段性源码与数值审计；相机、样片与设备发布门禁仍待验收
> Owner：图像引擎 / 工作流 / QA
> 最后核验：2026-08-31
> 核验基线：`c957c8005c83` 加正文记录的当前工作树修复；各阶段测试不等同设备验收

这是源码与数值行为审计，不是画质排名或专业认证。审计基线为 `c957c8005c83`，下列“本轮修复”包含该基线之后的工作区改动。参考代码均为只读查阅，未复制 GPL/LGPL 实现、未引入新的第三方运行依赖或改变项目许可证；数学修复为独立实现。单图精调与空间滤镜另见[单图算法对照审计](单图算法对照审计.md)。

## 1. 固定参考与实际查阅范围

引用固定版本或提交，避免把滚动主分支当成可复核依据。Hugin、Enblend 使用 Debian 固定版本源代码镜像，保留原作者文件头；镜像站不是项目官网。只比较以下实际查阅内容，不以仓库星数、算法名称或产品定位证明速度和画质。

| 参考 | 固定版本 / 提交、实际源文件 | 许可与参考边界 |
| --- | --- | --- |
| OpenCV | `4.12.0`：[photo/merge.cpp](https://github.com/opencv/opencv/blob/4.12.0/modules/photo/src/merge.cpp)、[photo/align.cpp](https://github.com/opencv/opencv/blob/4.12.0/modules/photo/src/align.cpp)、[photo/denoising.cpp](https://github.com/opencv/opencv/blob/4.12.0/modules/photo/src/denoising.cpp)、[calib3d/undistort.dispatch.cpp](https://github.com/opencv/opencv/blob/4.12.0/modules/calib3d/src/undistort.dispatch.cpp)、[imgproc/imgwarp.cpp](https://github.com/opencv/opencv/blob/4.12.0/modules/imgproc/src/imgwarp.cpp) | 顶层 Apache-2.0；上述文件另带历史 BSD 风格版权头。对照曝光融合/辐照度、平移 MTB、NLM、镜头参数和插值核，不声称所有操作自动采用线性光或物理噪声模型。 |
| LibRaw | 项目内 `third_party/libraw`，`libraw/libraw_version.h` 为 **0.22.2**；实际读取 `src/preprocessing/raw2image.cpp`、`subtract_black.cpp`、`src/postprocessing/postprocessing_utils_dcrdefs.cpp` 的白平衡及缩放部分 | `COPYRIGHT` 为 LGPL-2.1 / CDDL-1.0 双许可。核实本项目已使用真实传感器解码、黑电平与相机白平衡；没有另造解码器或声称相机验证全部完成。 |
| Hugin | **2024.0.1+dfsg-1**：[PhotometricOptimizer.cpp](https://sources.debian.org/data/main/h/hugin/2024.0.1%2Bdfsg-1/src/hugin_base/algorithms/optimizer/PhotometricOptimizer.cpp)、[PTOptimizer.cpp](https://sources.debian.org/data/main/h/hugin/2024.0.1%2Bdfsg-1/src/hugin_base/algorithms/optimizer/PTOptimizer.cpp)；对应[官方 2024.0.1 发布](https://hugin.sourceforge.io/releases/2024.0.1/en.shtml) | 所读文件 GPL-2.0-or-later。实际包含相机姿态/视角/畸变参数优化，以及曝光、白平衡、响应曲线、渐晕联合优化；只借鉴职责，未移植代码。 |
| Enblend / Enfuse | **4.2-8**：[enfuse.h](https://sources.debian.org/data/main/e/enblend-enfuse/4.2-8/src/enfuse.h)、[enfuse.cc](https://sources.debian.org/data/main/e/enblend-enfuse/4.2-8/src/enfuse.cc) 的权重、对比度估计、金字塔合成与色彩配置部分 | GPL-2.0-or-later。对照多尺度对比度、曝光/饱和度/熵权重与金字塔边界；Enfuse 的权重组合不能直接等同于 OpenCV Mertens。 |
| Siril | **29a7684c4f4de5ae68a58788c3ae0c641d8d16ba**：[registration/global.c](https://gitlab.com/free-astro/siril/-/blob/29a7684c4f4de5ae68a58788c3ae0c641d8d16ba/src/registration/global.c)、`registration/registration.c`；实际读取作者维护的 [GitHub 镜像](https://github.com/lock042/siril/blob/29a7684c4f4de5ae68a58788c3ae0c641d8d16ba/src/registration/global.c) | GPL-3.0-or-later。对照 PSF 星点、FWHM、匹配内点与配准模型；本次没有查阅其缩星实现，不声称本项目缩星与 Siril 同算法。 |
| FFmpeg | **n7.1**：[libavfilter/vf_deflicker.c](https://github.com/FFmpeg/FFmpeg/blob/n7.1/libavfilter/vf_deflicker.c) | LGPL-2.1-or-later。对照有限时间窗口、不同均值与帧生命周期；其视频 Y 平面去闪烁不是 RAW 物理曝光恢复的质量基准。 |
| Imath | **v3.1.12**：[src/Imath/half.h](https://github.com/AcademySoftwareFoundation/Imath/blob/v3.1.12/src/Imath/half.h) | BSD-3-Clause。核实 binary16 位布局和 nearest-ties-to-even；本项目对非有限工作像素有单独兼容策略，不冒充通用 IEEE 转换库。 |
| 视频色彩规范 | [ITU-R BT.709-6（06/2015）](https://www.itu.int/rec/R-REC-BT.709/en)、[ICC BT.709 注册信息](https://registry.color.org/rgb-registry/bt709) | 数学与信号约定参考，不是开源代码许可。必须区分原色、传递函数、矩阵和范围四个概念，写对标签不能替代实际像素转换。 |

## 2. 完整调用链与保留 / 升级矩阵

“算法较简单”本身不是错误；以下将已证实错误、能力边界和待样片验证分开。带“保留”的组件也不等于达到参考产品的全部能力。

| 类别 | 参考职责 | Lumen 实际调用链与能力 | 决策、剩余风险 |
| --- | --- | --- | --- |
| 通用多帧对齐 | OpenCV AlignMTB 处理曝光变化下的平移；Siril 使用星点/PSF 质量与多种模型 | `WorkflowRasterService` → `WorkflowTaskPoolService` → `MultiScaleAlignmentMath` 是多尺度梯度相关的**相似变换**，包含平移、旋转、尺度；满足帧数/阶段条件时 `DenseFlowAlignmentMath` 继续做网格块匹配、RANSAC 单应和残差位移，再在全尺寸采样中使用 | **保留基础架构，升级可信度和场景适配**。不能从 `prepareTranslations` 旧函数名误判“只有平移”。网格残差不是变分光流，缺少前后向一致性与遮挡证明；大视差、重复纹理和大旋转仍需真实样片。 |
| HDR 曝光融合 | OpenCV Mertens 的曝光/对比度/饱和度权重与图像/权重金字塔；Enfuse 多种局部对比度和掩膜策略 | `HdrWorkflowExecutor.mergeNaturalExposureFusionStriped` 在线性 RGB 累积曝光权重；有对齐、诊断和条带预算，但不是上述完整多尺度融合 | **本轮修复去鬼影度量**：先用测得曝光倍率归一线性亮度，再判断残差，避免静态包围曝光被误报运动。仍需分离剪裁、运动、配准失败；当前抑制诊断不是校准后的运动概率。多尺度融合/光晕控制列后续升级。 |
| HDR 辐照度与显示 | OpenCV Debevec/Robertson 使用曝光时间和响应关系形成浮点辐照度；显示压缩是后续职责 | `mergeHdrRadianceStriped` 使用线性曝光比归一、写 32F PFM；`toneMapHdrStriped` 将结果映射到 SDR 展示 | **本轮修复逐通道肩部改色**：只压亮度 Y，再共同重映射 RGB 与压缩越界色度。PFM 数据不改；源图若已经 8-bit 剪裁，不能恢复被剪裁的信息。测量曝光比不等于标定相机响应。 |
| 景深合成 | Enfuse 的局部对比度尺度、硬/软掩膜与金字塔融合 | `FocusStackWorkflowExecutor.focusStackStriped` 使用梯度和 Laplacian，选择最佳/次佳清晰度并按置信差混合；有对齐与条带 halo | **待升级**：噪声可竞争高频分数；尚无空间正则化深度标签、多尺度清晰度、遮挡边缘处理。当前混合仍在编码 RGB；不能宣称等同专业焦点堆栈，需树枝/毛发/倍率变化样片。 |
| 降噪堆栈 | OpenCV NLM 使用模板/搜索窗口，彩色版区分亮度与色度；Siril 配准提供星点质量证据 | `StackWorkflowExecutor` / TaskPool → `StackModeMath` 使用逐通道中位数附近阈值剔除与均值；受限帧缓存、取消和条带执行 | **待升级**：阈值是编码字节域经验值，不是相机 Poisson-Gaussian / ISO 模型；逐像素逐通道创建数组排序有 CPU/GC 成本。后续应共享拒绝掩膜、线性/噪声归一化与有界选择统计；没有设备能耗数据，不报告优化百分比。 |
| 长曝光 / 去人 / 光轨 | 时间积分、稳健背景估计、亮部合成分别是不同目标，不能统一称物理快门模拟 | 长曝光为编码 RGB 均值与参考帧混合；去人除基础中位数外，完整链还包括 `TemporalCandidateMath`、候选投影和人工决策；光轨为通道亮值与有上限的短缺口修复 | **保留可解释人工接管，待升级物理域**。线性光积分更接近曝光累积；逐通道极值可能组合不同时间的颜色，短缺口连线可能连接无关灯光。不能忽略已有候选审核而称“只有一键中位数”。 |
| 全景几何 / 接缝 | Hugin 相机模型、控制点/姿态优化；Enblend/Enfuse 多尺度图像与权重边界 | `PanoramaAlignmentMath` / `ProjectiveAlignmentMath` / pose graph 有真实匹配、RANSAC、连通图和单应位姿；`PanoramaBlendService` / `MultiBandBlendMath` 有真正多带金字塔和条带 halo | **保留已测试平面/多带路径；Phase2 撤下未校准投影选择**。旧圆柱/球面近似没有可靠相机模型，不能仅加“实验”标签继续承诺；新选项只有自动/透视，旧配方保留原值并在重新运行时明确回退平面，清单记录请求和实际投影。编码域插值/混合与半透明边界仍需样片。 |
| 全景测光与白平衡 | Hugin 在对应点上联合优化曝光、WB、响应与镜头渐晕，而非比较不同构图的全图均值 | 旧链用全帧 RGB 均值估计增益；**本轮 `PanoramaPhotometricMath` 改为单应映射后的实际重叠、排除透明/剪裁、log 线性比值与 MAD 拒绝**，生产渲染在线性光应用增益 | **已修复构图误当曝光/WB的错误**。代理总量 ≤8 MiB；无可靠重叠返回单位增益，并记录有效样本数/工作域。不等于全局相机响应或渐晕联合标定；稀疏代理、配准误差和长链增益漂移需样片；单对及累计增益有界。 |
| 银河堆栈 / 缩星 | Siril 星点 PSF、FWHM、圆度和内点质量用于配准 | 银河有天空/地景分开准备、实际相似/网格残差对齐、瞬态轨迹候选和人工决策；`StarReductionWorkflowService` 使用亮度阈值、局部峰和外环背景 | **本轮修复缩星把背景填成灰色**：外环估计真实线性 RGB，使用同一径向强度缩减各通道星点残差，再在线性光重建；透明隐藏色不参与，无可靠外环不处理。仍是启发式缩星，不是 PSF 复原/无星层分离；拥挤星团、星云和强彩色星点需实拍。 |
| 几何重采样 / 镜头 | OpenCV 镜头模型显式焦距、主点、径向/切向系数；插值提供不同核 | `GeometryMath` 统一逆映射，径向/切向畸变、红/蓝相对绿色通道缩放、边缘增益；双线性按预乘 alpha 正确处理共同或分通道采样，资源/边长有硬限制 | **保留 alpha 与逆映射**。当前手动归一化系数不是相机/镜头配置文件，边缘补偿在编码字节上增益，不是物理平场校正；缩小时没有尺度自适应抗混叠。不要把彩边校正解释成全图红青/蓝黄调色，也不要承诺自动镜头标定。 |
| RAW 显影 / 白平衡 | LibRaw 黑电平、相机矩阵、as-shot WB、去马赛克；Imath binary16 边界 | `lumen_raw.cpp` 确实调用 LibRaw，线性 gamma、相机 WB/矩阵、16-bit 输出；`RawDevelopmentService` 保留精度/回退说明。`RawToneMath` 的后置温度/色调是相对 RGB 增益 | **本轮修复 binary16 边界舍入**。绝对 Kelvin 标定不能凭经验系数补造：后置控件应称相对白平衡。中间 16-bit 整数线性 TIFF 仍有范围限制，F16 后置存储不能反推恢复此前剪裁。相机白名单/ColorChecker 和真实高光余量另行验收。 |
| 延时去闪烁 / 视频 | FFmpeg 有限时间窗口；BT.709 要求传递函数、矩阵、范围匹配 | `TimelapseAnalysisMath` 中央 ROI 的线性亮度、有限窗口趋势与坏帧判断；渲染线性去闪烁/关键帧，写序列 PNG；导出按时间戳经 AVCodec/AVMuxer。旧 native 直接把 sRGB 字节乘 BT.709 矩阵 | **本轮修复实际像素传递转换**：解码显式 sRGB；透明度在线性光合成，再 BT.709 OETF、有限范围 NV12、2×2 色度平均后量化。原 BT.709 标签与像素现在一致。硬件编码器、长片取消/恢复、实际播放器标签与能耗仍需设备验证。 |

## 3. 本轮已实施的正确性修复

1. **RAW binary16**：ties-to-even；最大次正规数与最小正规数之间允许正确进位；保留正/负零。非有限像素仍按现有图像安全策略归零，超出有限范围仍饱和，不改变原有异常处理契约。
2. **HDR 去鬼影**：自然融合与辐照度两个真实执行分支都比较曝光归一后的亮度；预计算参考条带，预算增加每像素 4 字节，避免每帧重复参考计算。透明参考不参与比较。
3. **HDR SDR 显示**：Y 肩部+共同色度处理代替三通道分别压缩；中性保持中性，越界时不靠单通道硬裁切。32F 主数据不改。
4. **缩星保色**：外环提供彩色线性背景，alpha 加权且排除邻近亮星；原图与缩星图按线性光重建；复用小缓冲/LUT，没有新增整幅浮点 RGB 副本。
5. **全景重叠测光**：沿实际 pose graph 的对应帧测光，不再调用全帧均值生产路径；丢弃剪裁/透明/明显错配样本，无证据不猜色；结果清单保存 `photometricSampleCount`、`photometricWorkingSpace: linear-sRGB`。
6. **视频颜色**：独立 C++ 生产内核 `video_color_math.h`，一次解码每个 2×2 块，预建 sRGB/BT.709 LUT；正确处理透明、合法码值和行列 padding。没有在逐像素路径调用 `pow` 或分配堆内存。

这些修改影响**重新执行**工作流的输出；不会后台批量重写用户项目、已有导出文件或照片。输出已有修复应以重新生成的结果验证，不能仅比较旧缓存。

## 4. 已完成的自动化证据

2026-08-31 主机定向执行 **7 个 suite / 26 个测试全部通过**。这里不是 HarmonyOS 构建或模拟器通过声明；设备编译、ImageKit 与编码器集成由统一设备验证流程执行。

| 测试文件（`apps/harmony/tests/`） | 实际覆盖与证据级别 |
| --- | --- |
| `raw-tone-math.test.mjs`（4） | 全部 63,488 个有限 binary16 编码往返；31,743 对相邻正数中点及负数对称的 nearest-even；次正规/正规边界；F16 >1 余量与 RGBA8 编码剪裁。 |
| `hdr-exposure-math.test.mjs`（4） | 线性曝光尺度、非法样本、静态包围曝光不受抑制、真实残差与强度连续性。 |
| `hdr-deghost-runtime.test.mjs`（4） | 在内存文件适配器中执行**生产 `.ets` 自然融合和辐照度条带方法**，同时验证输出及诊断掩膜；不是另写一个数学替身。 |
| `hdr-tone-map-math.test.mjs`（4） | 12,291 个灰阶/肩部样本保持中性单调；彩色 HDR 样本的亮度、通道顺序、共同对手色方向及有限色域；坏样本不产生 NaN。 |
| `star-color-runtime.test.mjs`（2） | 实际服务检测→缩星→重建；蓝色/暖色背景、线性星点残差、未处理区域/alpha 不变、隐藏 RGB 与无可靠外环边界。 |
| `panorama-photometric-math.test.mjs`（5） | 非重叠构图不影响 gain、真实重叠曝光/WB 偏差恢复、局部运动污染、无证据单位 gain、线性 LUT ≤1 码值、预算及生产 pose/渲染接线。尚非完整全景设备运行验收。 |
| `native-video-color-math.test.mjs`（3） | clang++ 编译**实际生产 C++ 头文件**；256 灰阶+黑白、1,001 个随机/颜色/透明块，独立公式对照 ≤1 码值；色度中性、padding、边界哨兵；生产编码器与 sRGB 解码契约。未以伪 NAPI 实现替代生产数学。 |

复现：

```sh
node --test apps/harmony/tests/raw-tone-math.test.mjs apps/harmony/tests/hdr-exposure-math.test.mjs apps/harmony/tests/hdr-deghost-runtime.test.mjs apps/harmony/tests/hdr-tone-map-math.test.mjs apps/harmony/tests/star-color-runtime.test.mjs apps/harmony/tests/native-video-color-math.test.mjs apps/harmony/tests/panorama-photometric-math.test.mjs
```

## 5. 下一阶段优先级与不可省略的验收

- **最高优先：工作域与旧配方兼容**。长曝光、景深、部分多带/天空地景混合仍是编码 RGB；不能不加版本就悄悄改变历史配方。先建立线性/alpha 金样和缓存版本，再接新核。
- **高优先：配准和统计可信度**。曝光归一不能替代饱和像素/运动/噪声模型；全景需要闭环测光与相机模型，银河需要 PSF/FWHM 质量而不只全局阈值；景深需要多尺度和边缘标签。所有“置信度”应区分启发式分数与校准概率。
- **高优先：重采样、噪声和资源**。按缩放选抗混叠核，降低堆栈逐像素排序分配；并验证 preview/final 同配方、峰值内存、取消时延、长任务温升。源码复杂度推断不是设备耗电证据。
- **实拍验收**：同一机位包围曝光含树叶/水面运动、不同构图的天空/地景全景、焦点呼吸和遮挡、高 ISO 星空/星云/彩色星、真实 RAW 黑电平/高光与色卡、渐变/半透明边界、至少数分钟视频及播放器元数据读回。缺少合适素材时记录未验收，不能用合成图测试替代全部摄影质量结论。

本阶段没有同一实拍数据集在 OpenCV、Hugin、Siril 或商业产品中的对齐输出，故不报告虚构的 PSNR/ΔE、速度领先或“专业软件同级”。未具备真实模型的功能必须限制入口；已具备实现但未完成设备验收的能力仍须说明边界。

## 6. Phase2：工作流生命周期、导入与 RAW 存储边界

本阶段按 `Want/Picker → 沙箱导入 → 素材审阅 → prepare/claim → checkpoint → 暂停/取消/失败 → 已验证产物 → 系统保存目标` 检查实际调用链。没有运行用户照片、清理用户目录或批量迁移旧任务；下列清理验证全部使用内存文件适配器中的测试数据。编辑器历史/项目仓储与后台服务另由对应审计记录覆盖。

### 6.1 已确认并修复

| 问题 | 根因与修复 | 兼容与证据 |
| --- | --- | --- |
| **失败保存可能破坏已有文件** | `WorkflowArtifactDeliveryService`（PNG/PFM）、`TimelapseVideoDeliveryService`、`TimelapseSequenceDeliveryService` 原先带 TRUNC 打开目标，或在源文件失效/选择器异常时无条件清理尚未接管的 URI。现在先以不截断模式打开，只接管空目标；失败只清空仍持有的本次写入 FD，不重新按 URI 打开或 unlink。 | 非空目标明确拒绝覆盖；批量数量错误、重复目标和源目标冲突零写入。新增“未改动”状态，不把旧文件谎报为已清理。14 项生产服务故障注入覆盖四种交付、源文件在选择期间消失、部分写入、URI 中途换指向与序列部分成功。 |
| **校验完成覆盖用户取消** | `WorkflowJobService.prepareJob` 在 await 素材校验后使用过期 job 快照，可能把 cancelled 写回 ready。现成功和失败都重新读取状态，取消优先；拒绝重复 validating；普通异步校验异常落为可恢复 failed。 | 旧任务/检查点结构不变。实际仓储 JSON 写入/读回测试覆盖迟到成功、迟到错误、重复校验和异常后恢复资格。 |
| **恢复目录仅检查前缀** | checkpoint 的 outputDirectory 原先仅 startsWith，`attempt-1/../../...` 可进入失败/取消目录清理。现恢复与清理均独立要求当前 job 的精确平铺 `jobId-attempt-正整数` 目录，并校验恢复尺寸为非负安全整数。 | 合法旧 attempt 可复用；损坏/别的 job/子目录/父级跳转改用新 attempt，既有产物不触碰。不是对任意外部可写文件系统的符号链接安全认证，前提仍是应用私有目录。 |
| **并发分享绕过总量上限** | 两个 onNewWant 各自在异步复制前取得收件箱占用快照，合计可能超过 8 GiB。现整个接收事务串行，失败不会阻断后续队列。 | 逻辑大文件测试中，两批各 6 GiB 同时到达，只接收首批；测试并未在磁盘写入 GiB 数据。现有未确认单图回执与多图 payload 继续计入预算。 |
| **复制期间源增长、主线程大文件阻塞** | 新 `BoundedFileCopyService` 以固定最大 1 MiB 缓冲做异步顺序读写，完整处理短读/部分写，最多写预检字节数，额外 EOF 检查拒绝增长。接入 Want、单图导入和工作流素材导入；后者不再 copyFileSync，并提前检查系统保留空间、预留同服务并行导入预算。 | 单图取消检查透传到每段读写之间并保留 IMPORT_CANCELLED；取消只清理本次唯一目标。1 MiB 是单个主缓冲上限，部分写分片还可能产生一个同量级临时缓冲；不宣称总进程仅占 1 MiB。平台 provider 本身挂起时的 I/O 超时仍依赖系统。 |
| **同毫秒异步输出撞名** | 单图库副本、RAW 成片/预览只靠 Date.now + 文件存在性，异步创建前可能重复。现使用 UUID；Native RAW 除文件存在性还检查已预约路径，活动任务计入临时写入预算。 | 文件角色/后缀与旧文件读取不变。Native 临时删除只接受当前活动路径；异常退出的受管缓存仍由原启动清理处理。测试使用固定时钟验证并行唯一性与非活动原图不被删除。 |
| **回执与 RAW 根目录别名过宽** | 分享恢复增加 2 MiB JSON 读取前限额、文件名与 receiptId 对应、平铺文件路径/重复项/计数/类型校验；RAW 目录规范化折叠 `.`，拒绝 filesDir/. 伪子目录。 | 合法 schema v1 回执仍可恢复；无效回执不执行清理。RAW 子目录内正常 `./` 形式仍可接受，父级跳转保持禁止。 |
| **全景球面能力表述不实** | UI 撤下新建柱面/球面选项；运行时 `PanoramaProjectionPolicy` 统一实际 perspective，不再以帧数选择 cylindrical。旧请求保持不变，校验给 warning，输出 manifest 记录 requestedProjection、projection、projectionFallbackReason。 | 旧 recipe/既有输出不重写，可重新运行但明确回退；不是悄悄按旧名称生成不同投影，也没有复制 Hugin GPL 相机模型。4 项测试覆盖策略、实际 Catalog 校验、实际 manifest 写入及 UI 接线。 |

### 6.2 保留的正确边界与未验收项

- `WorkflowExecutionRuntimeService` 已有磁盘预留、条带协作让出、PNG 信封检查与受限 checkpoint；本轮保留这些能力。暂停保留状态，取消清理本次 attempt，普通失败按现有策略清理半成品后可重算；磁盘预检失败不丢弃之前已完成帧。
- 托管原始照片始终以 READ_ONLY 打开；解码/几何/合成写独立派生文件。交付更严格的空目标策略可能要求用户改一个新文件名，这是保护现有内容的明确限制。
- 文件字节长度检查不是密码学内容身份验证。源在相同长度下被外部程序改写、Provider I/O 永久挂起、进程在系统保存途中被强制终止，需要平台集成和故障测试；不能以本轮主机测试宣称均已覆盖。
- 场景画质与 RAW 相机标定仍按第 5 节实拍清单验收。全景超广角/大视差、景深遮挡、星云和彩星、长视频恢复与真实设备温升没有合适原片/真机证据，明确保持未验收。

### 6.3 可执行回归入口

新增 `workflow-delivery-safety-runtime.test.mjs`（14）、`workflow-recovery-import-runtime.test.mjs`（11）、`panorama-projection-policy.test.mjs`（4）；补充 `workflow-asset-preflight-math.test.mjs` 的根目录别名与现有工作流门禁接线测试。测试载入生产 `.ets`，只替换 FileIO/Picker/ImageKit 等平台边界，不另写状态机或复制算法替身。Native 空间内核/视频/Phase1 数学仍用各自编译或数值回归，不混称本阶段设备通过。

2026-08-31 与 Phase1 数学、Native 空间内核、Pad 导入门禁联合执行：**17 suites / 83 tests，全通过，0 跳过**；`git diff --check` 通过。以下为 Phase2 定向子集入口，完整联跑还包括第 4 节的七个算法测试、`native-photographic-spatial-parity.test.mjs` 和 `tablet-input-import-runtime.test.mjs`。

```sh
node --test apps/harmony/tests/workflow-delivery-safety-runtime.test.mjs apps/harmony/tests/workflow-recovery-import-runtime.test.mjs apps/harmony/tests/panorama-projection-policy.test.mjs apps/harmony/tests/workflow-asset-preflight-math.test.mjs apps/harmony/tests/external-import-math.test.mjs apps/harmony/tests/workflow-engine-safety-policy.test.mjs apps/harmony/tests/raw-release-gate-policy.test.mjs apps/harmony/tests/workflow-availability-policy.test.mjs
```

### 6.4 平台链接与处理资源复核

- **HarmonyOS 链接能力不能由 Node N-API 通过推断**：实际 SDK 24 的 `libace_napi.z.so` 不导出 `napi_adjust_external_memory`，已移除该内部兼容声明对应的两处调用；保留 ArrayBuffer 强引用、type-tag 校验、逐批缓冲有效性检查和 `finally` / GC 释放。新增测试以 SDK 的 `llvm-nm` 核对 aarch64、x86_64、arm 三 ABI 中所有当前调用的 N-API 导出，未安装 SDK 时显式跳过；该静态链接证据仍不代替设备生命周期测试。
- **极宽窄图与 Native 空间滤镜预算**：环形缓存行数取 `min(图高, 2×半径+1)`，不为不存在的源行分配空间；32768×1 的回归输入从原先约 486 MB 行缓冲降为约 1 MiB。大行缓冲分配前按 LUT、核权重和行缓冲计算 128 MiB 上限，超限明确拒绝并建议缩小输出，不悄悄切换算法。该上限仅针对单个空间处理器的额外工作集，不包含调用方像素、ImageKit 或整个进程。
- **HSL 热循环**：八色通道数组移到每帧预计算，色相中心使用只读约定的类常量；v1/v2 数学不变。生产管线 4096 像素仅构造一次通道表，513 个样本逐值对照旧解析结果；没有以“优化”之名改动旧配方颜色。
- **导入职责与维护预算**：工作流素材的系统保留空间检查复用 `BoundedFileCopyService.assertStorageBudget`，不放宽复制前的占用预留和 1 GiB / 10% 保留策略；`AssetSetRepositoryService` 保持现有 1320 行以内限制。

该补充在 2026-08-31 联跑 `native-photographic-spatial-parity.test.mjs`、`photographic-pipeline-runtime.test.mjs`、`workflow-recovery-import-runtime.test.mjs`：**3 suites / 31 tests 全通过，0 跳过**。这是最新定向主机复核；HarmonyOS 构建和设备结果由统一验收记录给出，不把主机耗时当成设备帧率或能耗承诺。

## 7. API 24 全景烟测冻结：计算线程与所有权修复

2026-08-31 的设备日志 `/private/tmp/lumen-api24-freeze-1918.log` 在 19:18:17 / 19:18:20 记录主线程 `THREAD_BLOCK_3S` / `THREAD_BLOCK_6S`，堆栈为 `sample → reduce → gaussianPyramid → blendRgbaMultiBand → PanoramaBlendService`。该次全景产物虽然最终通过像素检查，**不能据此认定性能验收通过**。样本输入约 320 像素长边、结果宽 576 像素，说明这不是仅在大原片上才发生的边界情况。

根因是 warp 行循环已经每 16 行协作让出，但后续完整高斯/拉普拉斯金字塔在同一 UI 线程同步执行；外层 `async` 不会自动把 CPU 计算移到后台。修复复用已有 `WorkflowTaskPoolService`，只改变调度，不改公式、层数、采样位置、浮点运算顺序或旧工作流配方：

- 新增 `@Concurrent workflowPanoramaBlendWorker`，多带金字塔和透明域恢复都在工作线程执行；主线程等待整条带后继续写核心行，halo 不重复写入。
- 三个输入（上一合成条带、当前 warp 条带、蒙版）必须是本次计算独占的紧凑 ArrayBuffer，明确 `setTransferList` 转移，不额外克隆；转移后调用方不得读取旧视图。偏移视图、底层别名、尺寸错误和超预算在转移前拒绝。返回 ArrayBuffer 沿 TaskPool 返回值的转移语义接回。此契约来自当前 SDK `@ohos.taskpool.d.ts` 和 [OpenHarmony 官方 ArrayBuffer 跨线程说明](https://github.com/openharmony/docs/blob/master/zh-cn/application-dev/arkts-utils/arraybuffer-object.md)，不是假设两个线程可以同时使用转移后的缓冲。
- 内存门禁沿用原 `9×基础像素 + 84×金字塔像素` 保守估算，包含三份输入；warp 源行与接缝证据只在外层扣一次。跨线程转移所有权不额外计入一套像素副本；这不是整个运行时、线程栈和进程 RSS 的上限承诺。
- 纯数学内核在重卷积每 128 个横向像素、简单循环每 4096 个元素（RGBA 混合每 1024 像素）设中止检查；不逐像素发送跨线程进度事件。主线程每 200 ms 检查任务是否仍运行，只通知工作线程取消，避免在轮询回调里并发执行工作流状态确认或临时目录清理。
- 工作线程完成后仍走 `cooperate`，暂停/取消优先于晚到条带；失败或停止不发布部分像素。定时器和 activeTask 在 `finally` 释放，完整合成路径的两个输出句柄仍走原 `finally` 关闭。200 ms 是轮询间隔，不是操作系统调度、文件系统响应和取消完成时延的硬实时保证。

### 7.1 可复现证据与验收边界

`panorama-taskpool-runtime.test.mjs` 使用真正的 Node 工作线程执行生产 `@Concurrent` 函数和生产纯数学代码，输入与结果均使用真实 transferList；不是把异步方法伪装为同线程调用。覆盖 576×240 合成条带与迁移前结果逐字节相同、四种透明有效域、主线程等待期间心跳、单像素/窄条带/奇数尺寸、运行中取消、转移前拒绝、平台构造/转移/执行失败、错误长度返回、晚到结果不发布以及文件句柄回收。`multi-band-blend-math.test.mjs` 补充检查点启用前后逐字节一致、在首座金字塔内中止；另从修复前生产内核 Git blob `a93d3eb` 实际生成 1×1、97×53、576×240 三组 SHA-256 金样并固化断言，避免只由当前内核互相对照。原有 halo/奇数尺寸结果一致测试保留。

```sh
node --test apps/harmony/tests/panorama-taskpool-runtime.test.mjs apps/harmony/tests/multi-band-blend-math.test.mjs apps/harmony/tests/workflow-taskpool-math.test.mjs
```

该入口本次主机执行 **4 suites / 23 tests 全通过，0 跳过**；架构守卫、`git diff --check` 通过。与全景配准、测光、投影既有回归联合执行也通过。

该补丁的主机回归用于证明输出与调度/所有权契约，不能代替 ArkTS TaskPool 在设备上的响应性、内存峰值、长全景耗时或温升验收。修复后的 HarmonyOS 构建和同场景设备重跑证据统一记录在 [全量算法与体验复核](2026-08-31全量算法与体验复核.md)，未跑完前不得把原先带冻结的成功产物作为本补丁的性能通过证明。
