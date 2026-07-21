# Lumen 第三方软件声明

Lumen 的 HarmonyOS RAW 引擎动态链接以下第三方组件。此文件是工程事实清单，不替代正式
发布前的法律审查。

## LibRaw 0.22.2

- 用途：相机 RAW 解包、传感器元数据、黑白电平、AHD 去马赛克、相机白平衡/矩阵与高光重建。
- 上游：https://github.com/LibRaw/LibRaw/tree/0.22.2
- 许可选择：LGPL-2.1 动态链接方式；LibRaw 同时提供 CDDL-1.0 选项。
- Lumen 修改：未修改上游源码，只增加 OpenHarmony 动态库构建配置和独立桥接层。
- 对应源码：仓库 `third_party/libraw` 固定保存本次发布使用的完整 0.22.2 源码。
- 随包文件：`COPYRIGHT`、`LICENSE.LGPL` 与 `README-LUMEN.md` 会原样打入 HAP 的
  `rawfile/third_party/libraw`。

LibRaw 的版权归原作者所有。完整版权声明和许可证正文见 `third_party/libraw/COPYRIGHT` 与
`third_party/libraw/LICENSE.LGPL`。
