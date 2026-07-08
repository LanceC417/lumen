cmake_minimum_required(VERSION 3.16)

# V1 原生层只提供开发骨架，不参与当前 ArkTS 编译流水线。
# 后续接入 NAPI 或系统补丁后，将此目录加入 entry 的 native build 配置。
add_subdirectory(raw_native)
