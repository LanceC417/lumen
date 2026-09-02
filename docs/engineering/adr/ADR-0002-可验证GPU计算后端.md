# ADR-0002：可验证 GPU 计算后端

> 状态：G1-G4 代码侧合同与隔离已完成；目标设备长任务证据待取
> Owner：图像引擎 / Harmony 性能
> 决策日期：2026-09-02

## 背景

当前热点主要由 ArkTS、TaskPool 和 C++ CPU 执行。GPU 缺失会限制高分辨率实时预览，但直接把画布改成 GPU 纹理会同时改变色彩、alpha、同步、取消和资源生命周期，风险高于单纯性能优化。

## 决策

建立与 UI 解耦的 Render Backend 边界。CPU 参考实现是正确性权威；GPU 是可隔离、可熔断的执行后端，不是项目事实来源。每个节点分别声明：像素合同、精度、tile/halo、确定性阈值、设备能力、估算内存、取消粒度和 CPU 回退。

首个候选节点应是无邻域或小邻域、输入输出明确的全局色调，不从复杂修复或全图合成开始。具体采用 Vulkan compute 还是 OpenGL ES compute，必须先以 API 23/24 目标 SDK 声明、驱动探测、调试工具和目标 MatePad 实测作技术 spike；本 ADR 不靠桌面经验虚构平台可用性。

## 运行规则

- 启动探测只生成设备能力快照，不永久承诺某驱动。快照必须分别记录着色器各阶段的有效浮点精度、是否能强制 `highp`、FP16 算术、FP16 storage image/texture、采样/写回格式与必要扩展；不能用“支持 GPU”一个布尔值代替精度事实。
- 同一节点首次启用 GPU 前运行小型已知答案自检；失败后本次进程熔断并回 CPU。
- Shader、常量和色彩矩阵带实现版本，参与缓存签名。
- GPU 任务不得绕过 latest-only、取消、超时和内存预算。
- 输出按节点阈值与 CPU 参考比对；不得因“肉眼相同”放宽 alpha、边缘或高光错误。
- 导出默认继续 CPU，直到同一节点的设备矩阵、长任务稳定性和能耗证据完成。

## 阶段

1. G1：Backend 合同、含精度维度的能力探测、已知答案精度自检、故障注入和 CPU-only 默认。
2. G2：单个全局节点的 GPU 实现、像素差与运行时熔断。
3. G3：加入空间节点和 tile halo；仅用于有界预览。
4. G4：评审导出与混合；必须证明精度、内存、热稳定和取消。

## G1 代码侧结果

`GpuBackendMath.ts` 已冻结 `GPU_BACKEND_CONTRACT_V1`：能力快照分别记录 vertex/fragment/compute
shader 的有效尾数位、指数范围、是否可强制 `highp`、FP16 arithmetic/storage、采样与写回格式及扩展，
缺失任一必要事实即失败关闭。`snapshotFromGpuProbe` 不根据设备型号猜测精度；`GpuBackendService` 只提供
进程级熔断状态，默认 `GPU_COMPUTE_DEFAULT_ENABLED = false`，不接管当前 CPU/F16 生产渲染。

`GPU_KNOWN_ANSWER_V1` 使用带 alpha、含负分量和超白的无邻域仿射夹具。实际 GPU 首次启用前必须与 CPU
答案比较；alpha 逐位一致，颜色误差不得超过声明精度推导的阈值。探测失败、精度自检失败、超时或故障注入
都会在本进程熔断并返回 CPU 参考，不能发布半成品或旧帧冒充 GPU 结果。后续 shader/常量版本及完整设备
精度事实参与后端身份，避免缓存误命中。

## G2/G3 代码侧结果

`GpuRenderBackendMath.ts` 将首个候选固定为 `EXPOSURE` 全局节点（G2），空间扩展固定为
`SPATIAL_DETAIL` tile 节点（G3）。两者都通过显式 executor 边界接收 GPU 输出，再与
`F16AdjustmentGraphMath.renderFloat32Source` 的 CPU 参考逐通道比较；默认门禁为有限输出、
最大/p99 绝对误差不超过 `0.002`，alpha 必须逐位一致。GPU executor 不得修改输入缓冲区，
输出尺寸或非有限值会立即失败。

G3 只能消费 `F16TilePipelineMath` 生成的带 halo 源块，`SPATIAL_DETAIL` 强制至少 2 像素
halo，并且只返回 core。取消与超时在执行前后都检查，任何失败都不发布部分 tile；进程熔断
仍由 G1 服务统一维护。当前 executor 只是一层可替换合同，尚未接入现有生产预览/导出，也
没有把主机模拟当作 MatePad GPU 证据。G4 才评审真实驱动、长任务稳定性、热/能耗与导出放行。

## G4 代码侧结果

`GpuG4EvaluationMath.ts` 汇总真实 runner 上传的长任务耗时、峰值工作内存、热状态、能耗、取消延迟和输出哈希。
任一指标超限、样本数量不足、输出不稳定或证据非有限都会保持 `BLOCKED`。导出默认使用 CPU；只有后端能力/自检与 G4
设备证据同时通过，才允许显式请求 GPU 导出。代码侧判据不把桌面模拟、预览流畅度或 HAP 构建当作 MatePad 热稳定/能耗证据。

## 不接受的方案

- 仅用 ArkUI 动画流畅度证明 GPU 算法正确。
- GPU 失败后返回半成品或旧帧冒充精确帧。
- CPU/GPU 分别维护两套参数定义。
- 为了命中驱动快路径改变工作色域、算子顺序或 alpha 语义。
