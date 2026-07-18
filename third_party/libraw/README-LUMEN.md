# LibRaw 0.22.2

本目录固定引入 LibRaw 0.22.2 官方源码，用于 HarmonyOS 端 RAW 解包、传感器元数据、
黑白电平、去马赛克、相机白平衡、相机矩阵和高光重建。上游源码未做行为修改，Lumen
只在 `apps/harmony/entry/src/main/cpp/CMakeLists.txt` 中增加 OpenHarmony 构建配置。

- 上游：https://github.com/LibRaw/LibRaw/tree/0.22.2
- 许可：LGPL-2.1 或 CDDL-1.0 双许可；Lumen 选择 LGPL-2.1 动态链接方式。
- 更新要求：升级版本必须重新执行 RAW 白名单、内存峰值、畸形文件和像素基准回归。

发布包必须同时保留本目录中的 `COPYRIGHT` 与 `LICENSE.LGPL`，并提供对应版本源码或
等价的书面获取方式。任何本地修改都必须以独立补丁记录，不能直接覆盖上游文件。
