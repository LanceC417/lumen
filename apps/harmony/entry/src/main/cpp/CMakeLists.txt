cmake_minimum_required(VERSION 3.5.0)
project(lumen_video)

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
