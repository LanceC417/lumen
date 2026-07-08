cmake_minimum_required(VERSION 3.16)

# V1 骨架库：当前只产出静态库，等待平台级 native build 集成。
add_library(raw_native_engine STATIC
  native_raw_engine.cpp
)

if (WIN32)
  # 占位：Windows 环境仅用于本地代码托管，不参与 HarmonyOS 编译。
endif()

# 对外头文件目录，便于后续 NAPI 包装层引用。
target_include_directories(raw_native_engine
  PUBLIC
    ${CMAKE_CURRENT_LIST_DIR}/include
    ${CMAKE_CURRENT_LIST_DIR}
)
