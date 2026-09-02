# M3A 输出 Tone 与色域映射

> 状态：CPU 参考核心与自动证据完成；生产输出接线、目标设备和真实样片待验
> Owner：图像引擎 / Harmony 客户端 / QA
> 最后核验：2026-09-02
> 代码基线：本文与实现、测试位于同一提交

## 1. 决策与边界

M3A 为 scene-linear Rec.2020 工作图冻结独立的有限输出映射 `OKLAB_CHROMA_SHOULDER_V3`，目标覆盖 sRGB/D65 与 Display P3/D65。V2 解决来源白点但会硬裁 display 调整产生的超白；V3 在未接生产前改为配方驱动肩部：`SCENE_REFERRED` 使用固定高光肩部，`DISPLAY_REFERRED` 无增益时保持 1.0 参考白、有增益时平滑收白。顺序固定为：按已声明来源与配方做亮度映射、目标原色转换、OKLab 单色相轴色度压缩、目标 transfer 编码，最后才允许处理浮点边界噪声。逐通道钳制不是色域映射。

实现位于 [OutputGamutMappingMath.ts](../../apps/harmony/entry/src/main/ets/services/render/OutputGamutMappingMath.ts)，原色矩阵事实来源仍是 [WorkingColorSpaceMath.ts](../../apps/harmony/entry/src/main/ets/services/render/WorkingColorSpaceMath.ts)，M1/M3A 共用的感知矩阵集中在 [OklabD65Math.ts](../../apps/harmony/entry/src/main/ets/services/render/OklabD65Math.ts)，自动证据位于 [output-gamut-mapping-m3a.test.mjs](../../apps/harmony/tests/output-gamut-mapping-m3a.test.mjs)。

当前模块是 M3A CPU 正确性参考，不替换旧 sRGB RGBA8888 预览、合成或导出。M3B 完成分块 F16 贯通前，生产链没有安全的输入缓冲和内存边界；M4 评审前也不能改变旧项目外观。

## 2. 亮度映射

先按 Rec.2020/D65 的标准 Y 权重计算亮度。来源语义不得从单张图的最大值、直方图、裁剪、tile 或缩放代理猜测，必须来自解码证据和版本化项目合同。

`SCENE_REFERRED` 在 `Y ≤ 0.6` 时保持线性；高于 knee 后使用：

```text
x = Y - 0.6
Yout = 0.6 + 0.4 × x / (x + 0.4)
```

该曲线在 knee 两侧值与一阶导数连续，有限输入严格小于 1，超白渐近白点。`Y=1` 映射为 `0.8`，sRGB 编码为 231；这是 scene-referred 高光余量，不允许套到普通 JPEG/PNG 的 display-referred 白点上。

`DISPLAY_REFERRED` 使用与发行版保色明暗算子共用的 [ToneShoulderMath.ts](../../apps/harmony/entry/src/main/ets/services/render/ToneShoulderMath.ts)。配方峰值增益为 `G ≥ 1` 时：

```text
knee = 1 - 0.2 × (1 - 1/G)
Y ≤ knee: Yout = Y
Y > knee: Yout = knee + (1-knee) × (1-exp(-(Y-knee)/(1-knee)))
```

`G=1` 时 knee=1，未调整的 0...1 严格恒等、`Y=1` 输出 255；有正增益时才平滑压缩超白，避免曝光、基础明暗或加性柔光把高光拍成同一块 255。参考编译器 [F16OutputTonePolicyMath.ts](../../apps/harmony/entry/src/main/ets/services/render/F16OutputTonePolicyMath.ts) 只运行固定合成探针和配方节点，绝不读取用户图像；因此相同配方的所有 tile、预览和导出共享同一个 `recipePeakGain`。

选择这种显式来源/配方分流，而不使用“图像没有超白时关闭肩部”的内容自适应策略，因为后者会让相同像素随裁剪、邻近 tile、局部蒙版、预览分辨率或导出范围改变。未知来源和旧 v1 F16 合同必须拒绝接入，不得猜测；缺失 `colorPipeline` 的旧项目继续走原有 8-bit sRGB 链。

两种语义都只按共同亮度标量处理 RGB，不逐通道 tone map，因此 scene-linear 加性柔光与高光扩散不会发生 screen 公式曾出现的符号反转，也不会在输出边界突然削成三个不同色相的平顶。

`SOFT_GLOW strength=100` 与 `HIGHLIGHT_BLOOM strength=100` 的真实 M1 F16 算子会以 0.5、1、2、4、8、32 平场进入本映射：柔光在全部样本保持正增益，bloom 在阈值下保持原值、阈值上保持正增益；两者输出均单调、非黑且不提前等于 1。

## 3. 色域映射

亮度映射后的 Rec.2020 RGB 先转换到目标线性原色和 OKLab D65。对非中性色：

1. 固定 OKLab 的 L 与色相方向 `atan2(b, a)`；
2. 以 32 次二分搜索求该 L/色相在目标 profile 中的最大色度；
3. 从边界色度的 85% 开始进入 15% 柔和肩部；
4. 沿同一个 `(a,b)` 标量方向压缩，渐近而不穿越边界；
5. 转回目标线性 RGB，再执行 sRGB/Display P3 共用的 IEC 61966-2-1 形状 transfer。

这沿用了 `PhotographicToneMath.compressChroma` 的核心纪律——围绕中性轴只使用一个非负色度标量和一阶连续肩部——但把方向判据提升到 OKLab 感知域，不能把原有私有函数改名后冒充恒定感知色相。肩部必须在仍处于色域内时开始；如果只在首次越界后才压缩，边界处会从 100% 色度突然跌到约 94.5%，自动饱和度扫描会直接失败。

中性输入走精确专用路径，输出三通道逐位相等。负分量与超白允许进入映射；有限输出 RGB 必须位于 0...1，alpha 不参与 tone/gamut mapping 并逐值保留。

## 4. 自动验收

自动门禁冻结以下事实：

- 8193 级 0...32 中性梯度严格中性、单调；0...0.6 保持线性，knee 左右斜率差不超过 `1e-6`；
- display-referred 的 0、0.18、0.5、1.0 逐值保持，1.0 编码为 255；同一像素放入不同最大值和邻域的缓冲后逐位相同，禁止内容自适应白点；
- display 配方无增益时 `recipePeakGain=1`；曝光 +1EV 时精确为 2、knee 精确为 0.9、映射后 1.0 编码为 251，1.0/1.2/2.0 仍保持严格层次；柔光与曝光组合提高同一个帧级增益；
- 四个 OKLab 色相方向各扫描 1025 个色度点，色度不得反向，未进入肩部的样本不得改变色度；当色度大于 0.01 时色相角偏移小于 `0.001°`；
- 色域进入处任一线性 RGB 相邻步长小于 `0.004`、transfer 后相邻步长小于 `0.01`，避免逐通道裁切产生跳变、色带或平铺死块；
- sRGB 与 Display P3 输出均有限有界，P3 对其独有颜色保留更多感知色度；
- 真实 M1 加性 glow/bloom 超白输出保持正向滚降；
- RGBA 批处理拒绝非法尺寸、非有限 RGB、域外 alpha 和未知目标 profile，合法 alpha 精确保留；
- M3A 模块不被旧预览或 M0 的存储边界编码器引用。

定向命令：

```bash
node --test \
  apps/harmony/tests/output-gamut-mapping-m3a.test.mjs \
  apps/harmony/tests/f16-adjustment-graph-m1.test.mjs \
  apps/harmony/tests/working-raster-color-m2.test.mjs
```

## 5. ICC perceptual 对照

固定对照在 macOS ColorSync 上使用本仓库 LibRaw 风格 Rec.2020/gamma1 矩阵 ICC，向 Apple `sRGB Profile.icc` 请求 perceptual intent。四个输入与输出 RGBA8 为：

| scene-linear Rec.2020 | ICC/CMM 对照 | M3A v3 scene-referred |
| --- | --- | --- |
| `0.55, 0.20, 0.03` | `230, 111, 11` | `227, 113, 30` |
| `0.03, 0.08, 0.55` | `0, 81, 204` | `0, 90, 163` |
| `0.05, 0.70, 0.08` | `0, 229, 37` | `0, 207, 119` |
| `0.60, 0.05, 0.55` | `247, 0, 203` | `238, 25, 198` |

源矩阵 profile 没有 perceptual LUT，因此该 CMM 请求会表现为边界裁切；它是外部对照，不是正确性 oracle。固定样本中，CMM 最大 OKLab 色相误差约 `11.53°`，M3A 最大误差约 `0.000009°`；M3A 与 CMM 对照的最大 OKLab 欧氏距离约 `0.1023`，自动上限为 `0.11`。这同时防止算法完全脱离常见 CMM 外观，且不复制逐通道裁切的色相偏移。

## 6. 尚未完成

- 日落橙红、深蓝天空、霓虹、高饱和花叶、ColorChecker 与加性超白的真实样片视觉评审尚未完成；固定数学夹具不能代替摄影样片。
- 目标 HarmonyOS 设备的 sRGB/P3 面板、ImageKit profile、显示截图、耗时和能耗尚未取得。
- M3B-B6 已冻结“tile/cache 边界 F16、融合节点内部 Float32”、几何动态源包围盒、像素/蒙版共用逆映射、八种显式域混合及真实持久缓存合同；单个普通图片图层的生产执行器已让无裁切几何/蒙版后的 Float32 合成直接进入本模块并以 sRGB 工作 sink 交给既有 profile 编码边界，未增加中间 F16 往返。多层/组/几何裁切/LUT 仍 fail-closed，不得把首批能力推断为全画布生产启用。
- M4 必须把 glow/bloom 外观变化、旧项目显式迁移、输出 profile 和前后对照一并交给用户确认。
- M4 还必须展示来源语义：JPEG/PNG 等 display-referred 输入保持参考白，具备可信 scene-linear 证据的 RAW 才启用肩部；未知来源不得自动归类。

在这些证据完成前，对外只能表述为“M3A tone/gamut mapping CPU 参考与自动门禁完成”，不能表述为“宽色域输出已上线”。
