#include "native_raw_engine.h"

#include <sstream>

namespace lumen::raw {

namespace {
// 当前第一版返回占位 payload，目的是保障链路可打通。
// TODO: 后续接入 RAW SDK 或系统能力后，在这里实现真实元数据解码。
std::string buildMockExifJson() {
  std::ostringstream builder;
  builder << "[";
  builder << R"({\"label\":\"相机\",\"value\":\"未接入\"})";
  builder << ",";
  builder << R"({\"label\":\"镜头\",\"value\":\"未接入\"})";
  builder << "]";
  return builder.str();
}
}

RawMetadata queryRawMetadata(const std::string &uri) {
  RawMetadata result;
  result.status = "native_stub_ok";
  result.imageInfo = std::string("stub://") + uri;
  result.previewStatus = "C++ 原生查询通道可达，当前返回占位 payload";
  result.exifJson = buildMockExifJson();
  return result;
}

} // namespace lumen::raw
