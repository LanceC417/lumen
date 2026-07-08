#ifndef LUMEN_NATIVE_RAW_ENGINE_H
#define LUMEN_NATIVE_RAW_ENGINE_H

#include <string>

// 第一版 V1 原生补丁骨架：仅保留可测试签名，内部逻辑在 C++ 实现文件内逐步补齐。
// 目标是给 ArkTS 层提供稳定的 queryRawMetadata 接口。

namespace lumen::raw {

struct RawMetadata {
  // 统一返回文本化字段，ArkTS 侧可按字段映射到展现模型。
  std::string status;
  std::string imageInfo;
  std::string previewStatus;
  std::string exifJson;
};

// 根据 URI 提取 RAW 元数据。
RawMetadata queryRawMetadata(const std::string &uri);

} // namespace lumen::raw

#endif // LUMEN_NATIVE_RAW_ENGINE_H
