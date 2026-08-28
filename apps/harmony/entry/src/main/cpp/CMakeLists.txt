cmake_minimum_required(VERSION 3.5.0)
project(lumen_native)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(lumen_video SHARED lumen_video.cpp)
target_compile_options(lumen_video PRIVATE -Wall -Wextra -Werror=return-type)
target_link_libraries(lumen_video PUBLIC
  libace_napi.z.so
  libnative_media_core.so
  libnative_media_codecbase.so
  libnative_media_venc.so
  libnative_media_avmuxer.so
)

add_library(lumen_adjustment SHARED lumen_adjustment.cpp)
target_compile_options(lumen_adjustment PRIVATE -O3 -Wall -Wextra -Werror=return-type)
target_link_libraries(lumen_adjustment PUBLIC libace_napi.z.so)

# LibRaw 作为 RAW 文件解包、黑白电平、去马赛克和相机矩阵入口。源码固定在仓库中，
# 避免构建阶段联网下载，也确保 Pad 与 2in1 使用完全一致的解码版本。
set(LIBRAW_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../../third_party/libraw")
file(GLOB_RECURSE LIBRAW_SOURCES CONFIGURE_DEPENDS "${LIBRAW_ROOT}/src/*.cpp")
# 上游同时携带“完整后处理实现”和用于最小解包构建的 *_ph 占位实现；二者不能同时链接。
list(FILTER LIBRAW_SOURCES EXCLUDE REGEX ".*_ph\\.cpp$")

add_library(lumen_raw SHARED lumen_raw.cpp ${LIBRAW_SOURCES})
target_include_directories(lumen_raw PRIVATE "${LIBRAW_ROOT}")
target_compile_definitions(lumen_raw PRIVATE
  LIBRAW_NOTHREADS
  LIBRAW_CALLOC_RAWSTORE
  LIBRAW_MAX_PROFILE_SIZE_MB=64
  USE_ZLIB
)
target_compile_options(lumen_raw PRIVATE
  -Wall
  -Wextra
  -Wno-unused-parameter
  -Wno-unused-variable
  -Wno-sign-compare
  -Werror=return-type
)
target_link_libraries(lumen_raw PUBLIC
  libace_napi.z.so
  libz.so
)
