#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <sys/stat.h>
#include <mutex>
#include <unordered_map>

#include "libraw/libraw.h"
#include "napi/native_api.h"

namespace {

constexpr double kMinimumExposureEv = -8.0;
constexpr double kMaximumExposureEv = 8.0;
// LibRaw 0.22.2 out_rgb[] 的第 8 项固定为 Rec.2020；第 6 项是 ACES。
constexpr int32_t kLibRawOutputColorRec2020 = 8;
constexpr const char *kOutputPrimariesRec2020D65 = "REC2020_D65";
constexpr const char *kOutputTransferSceneLinear = "SCENE_LINEAR";
constexpr const char *kOutputProfileId = "LIBRAW_REC2020_D65_GAMMA1_V1";

struct RawDecodeResult {
    int32_t width = 0;
    int32_t height = 0;
    int32_t rawWidth = 0;
    int32_t rawHeight = 0;
    int32_t sourceBits = 0;
    int32_t outputBits = 16;
    int32_t outputColor = kLibRawOutputColorRec2020;
    int32_t colors = 0;
    int32_t orientation = 1;
    uint32_t blackLevel = 0;
    uint32_t whiteLevel = 0;
    int64_t bytesWritten = 0;
    std::string make;
    std::string model;
    std::string normalizedMake;
    std::string normalizedModel;
    std::string decoder;
    std::string outputPrimaries = kOutputPrimariesRec2020D65;
    std::string outputTransfer = kOutputTransferSceneLinear;
    std::string outputProfileId = kOutputProfileId;
    float cameraWhiteBalance[4] = {0.0F, 0.0F, 0.0F, 0.0F};
    float cameraToXyz[12] = {0.0F};
};

struct RawDecodeWork {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string sourcePath;
    std::string outputPath;
    bool halfSize = false;
    double exposureEv = 0.0;
    int32_t highlightMode = 5;
    uint32_t requestId = 0;
    std::atomic<bool> cancelled{false};
    RawDecodeResult result;
    std::string errorCode;
    std::string errorMessage;
};

std::mutex gActiveDecodeMutex;
std::unordered_map<uint32_t, RawDecodeWork *> gActiveDecodes;

int RawProgressCallback(void *data, enum LibRaw_progress, int, int)
{
    auto *work = static_cast<RawDecodeWork *>(data);
    return work != nullptr && work->cancelled.load() ? 1 : 0;
}

napi_value CreateError(napi_env env, const std::string &code, const std::string &message)
{
    napi_value messageValue;
    napi_value errorValue;
    napi_value codeValue;
    napi_create_string_utf8(env, message.c_str(), NAPI_AUTO_LENGTH, &messageValue);
    napi_create_error(env, nullptr, messageValue, &errorValue);
    napi_create_string_utf8(env, code.c_str(), NAPI_AUTO_LENGTH, &codeValue);
    napi_set_named_property(env, errorValue, "code", codeValue);
    return errorValue;
}

napi_value Throw(napi_env env, const std::string &code, const std::string &message)
{
    napi_throw(env, CreateError(env, code, message));
    return nullptr;
}

bool ReadString(napi_env env, napi_value value, std::string &result)
{
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok || length == 0) {
        return false;
    }
    result.resize(length);
    size_t copied = 0;
    return napi_get_value_string_utf8(env, value, result.data(), length + 1, &copied) == napi_ok && copied == length;
}

bool ReadNamedBoolean(napi_env env, napi_value object, const char *name, bool &result)
{
    napi_value value;
    return napi_get_named_property(env, object, name, &value) == napi_ok &&
        napi_get_value_bool(env, value, &result) == napi_ok;
}

bool ReadNamedDouble(napi_env env, napi_value object, const char *name, double &result)
{
    napi_value value;
    return napi_get_named_property(env, object, name, &value) == napi_ok &&
        napi_get_value_double(env, value, &result) == napi_ok;
}

bool ReadNamedInt32(napi_env env, napi_value object, const char *name, int32_t &result)
{
    napi_value value;
    return napi_get_named_property(env, object, name, &value) == napi_ok &&
        napi_get_value_int32(env, value, &result) == napi_ok;
}

void SetLibRawError(RawDecodeWork &work, const char *operation, int code)
{
    if (code == LIBRAW_CANCELLED_BY_CALLBACK) {
        work.errorCode = "RAW_CANCELLED";
    } else if (code == LIBRAW_FILE_UNSUPPORTED || code == LIBRAW_NOT_IMPLEMENTED ||
               code == LIBRAW_REQUEST_FOR_NONEXISTENT_IMAGE) {
        work.errorCode = "RAW_UNSUPPORTED";
    } else if (code == LIBRAW_UNSUFFICIENT_MEMORY || code == LIBRAW_TOO_BIG ||
               code == LIBRAW_MEMPOOL_OVERFLOW) {
        work.errorCode = "RAW_RESOURCE_LIMIT";
    } else if (code == LIBRAW_DATA_ERROR || code == LIBRAW_IO_ERROR || code == LIBRAW_INPUT_CLOSED) {
        work.errorCode = "RAW_CORRUPT";
    } else {
        work.errorCode = "RAW_DECODE_FAILED";
    }
    const char *detail = libraw_strerror(code);
    work.errorMessage = std::string(operation) + "失败";
    if (detail != nullptr && std::strlen(detail) > 0) {
        work.errorMessage += "：";
        work.errorMessage += detail;
    }
}

void CopyMetadata(LibRaw &processor, RawDecodeResult &result)
{
    const libraw_iparams_t &identity = processor.imgdata.idata;
    const libraw_image_sizes_t &sizes = processor.imgdata.sizes;
    const libraw_colordata_t &color = processor.imgdata.color;
    result.rawWidth = sizes.raw_width;
    result.rawHeight = sizes.raw_height;
    result.width = sizes.iwidth;
    result.height = sizes.iheight;
    result.sourceBits = static_cast<int32_t>(color.raw_bps);
    // 少数相机不会填写 raw_bps，但会提供可靠的白电平。此时从最大码值反推
    // 传感器有效位数；仍无法确认时由主流程拒绝输出，不能用 16 位容器冒充源位深。
    if (result.sourceBits <= 0 && color.maximum > 0) {
        result.sourceBits = static_cast<int32_t>(std::ceil(std::log2(static_cast<double>(color.maximum) + 1.0)));
    }
    result.colors = identity.colors;
    result.orientation = sizes.flip;
    result.blackLevel = color.black;
    result.whiteLevel = color.maximum;
    result.make = identity.make;
    result.model = identity.model;
    result.normalizedMake = identity.normalized_make;
    result.normalizedModel = identity.normalized_model;
    libraw_decoder_info_t decoderInfo{};
    if (processor.get_decoder_info(&decoderInfo) == LIBRAW_SUCCESS && decoderInfo.decoder_name != nullptr) {
        result.decoder = decoderInfo.decoder_name;
    }
    for (int index = 0; index < 4; index += 1) {
        result.cameraWhiteBalance[index] = color.cam_mul[index];
    }
    for (int row = 0; row < 4; row += 1) {
        for (int column = 0; column < 3; column += 1) {
            result.cameraToXyz[row * 3 + column] = color.cam_xyz[row][column];
        }
    }
}

bool DecodeRaw(RawDecodeWork &work)
{
    if (work.cancelled.load()) {
        work.errorCode = "RAW_CANCELLED";
        work.errorMessage = "RAW 显影已取消";
        return false;
    }
    struct stat sourceStat{};
    if (stat(work.sourcePath.c_str(), &sourceStat) != 0 || sourceStat.st_size <= 0) {
        work.errorCode = "INVALID_SOURCE";
        work.errorMessage = "RAW 源文件不存在或为空";
        return false;
    }

    LibRaw processor;
    processor.set_progress_handler(RawProgressCallback, &work);
    int code = processor.open_file(work.sourcePath.c_str());
    if (code != LIBRAW_SUCCESS) {
        SetLibRawError(work, "打开 RAW", code);
        return false;
    }
    code = processor.unpack();
    if (code != LIBRAW_SUCCESS) {
        SetLibRawError(work, "解包 RAW 传感器样本", code);
        return false;
    }

    // 这里明确要求 16-bit、Rec.2020、线性 gamma并关闭自动提亮。LibRaw 负责格式解包、
    // 黑场扣除、相机白平衡、去马赛克、相机矩阵和高光重建；生成的 ICC 随 TIFF 写入。
    processor.imgdata.params.output_bps = 16;
    processor.imgdata.params.output_tiff = 1;
    processor.imgdata.params.output_color = kLibRawOutputColorRec2020;
    processor.imgdata.params.use_camera_wb = 1;
    processor.imgdata.params.use_auto_wb = 0;
    processor.imgdata.params.use_camera_matrix = 1;
    processor.imgdata.params.no_auto_bright = 1;
    processor.imgdata.params.gamm[0] = 1.0;
    processor.imgdata.params.gamm[1] = 1.0;
    processor.imgdata.params.highlight = work.highlightMode;
    processor.imgdata.params.half_size = work.halfSize ? 1 : 0;
    processor.imgdata.params.user_qual = 3;
    processor.imgdata.params.exp_correc = std::abs(work.exposureEv) > 0.0001 ? 1 : 0;
    processor.imgdata.params.exp_shift = static_cast<float>(std::pow(2.0, work.exposureEv));
    processor.imgdata.params.exp_preser = 0.5F;

    code = processor.dcraw_process();
    if (code != LIBRAW_SUCCESS) {
        SetLibRawError(work, "RAW 去马赛克与色彩转换", code);
        return false;
    }
    CopyMetadata(processor, work.result);
    if (work.result.sourceBits < 8 || work.result.sourceBits > 32) {
        work.errorCode = "RAW_PRECISION_UNKNOWN";
        work.errorMessage = "无法可靠确认 RAW 传感器有效位深";
        return false;
    }
    code = processor.dcraw_ppm_tiff_writer(work.outputPath.c_str());
    if (code != LIBRAW_SUCCESS) {
        SetLibRawError(work, "写入 16-bit TIFF", code);
        std::remove(work.outputPath.c_str());
        return false;
    }
    struct stat outputStat{};
    if (stat(work.outputPath.c_str(), &outputStat) != 0 || outputStat.st_size <= 0) {
        work.errorCode = "RAW_WRITE_FAILED";
        work.errorMessage = "Native RAW 引擎没有写出有效 TIFF";
        std::remove(work.outputPath.c_str());
        return false;
    }
    work.result.bytesWritten = outputStat.st_size;
    return true;
}

void ExecuteDecode(napi_env, void *rawData)
{
    auto *work = static_cast<RawDecodeWork *>(rawData);
    DecodeRaw(*work);
}

napi_value StringValue(napi_env env, const std::string &value)
{
    napi_value result;
    napi_create_string_utf8(env, value.c_str(), NAPI_AUTO_LENGTH, &result);
    return result;
}

void SetInt32(napi_env env, napi_value object, const char *name, int32_t value)
{
    napi_value result;
    napi_create_int32(env, value, &result);
    napi_set_named_property(env, object, name, result);
}

void SetUint32(napi_env env, napi_value object, const char *name, uint32_t value)
{
    napi_value result;
    napi_create_uint32(env, value, &result);
    napi_set_named_property(env, object, name, result);
}

napi_value FloatArray(napi_env env, const float *values, size_t length)
{
    napi_value result;
    napi_create_array_with_length(env, length, &result);
    for (size_t index = 0; index < length; index += 1) {
        napi_value value;
        napi_create_double(env, static_cast<double>(values[index]), &value);
        napi_set_element(env, result, index, value);
    }
    return result;
}

napi_value CreateDecodeResult(napi_env env, const RawDecodeResult &result)
{
    napi_value object;
    napi_create_object(env, &object);
    SetInt32(env, object, "width", result.width);
    SetInt32(env, object, "height", result.height);
    SetInt32(env, object, "rawWidth", result.rawWidth);
    SetInt32(env, object, "rawHeight", result.rawHeight);
    SetInt32(env, object, "sourceBits", result.sourceBits);
    SetInt32(env, object, "outputBits", result.outputBits);
    SetInt32(env, object, "outputColor", result.outputColor);
    SetInt32(env, object, "colors", result.colors);
    SetInt32(env, object, "orientation", result.orientation);
    SetUint32(env, object, "blackLevel", result.blackLevel);
    SetUint32(env, object, "whiteLevel", result.whiteLevel);
    napi_value bytesWritten;
    napi_create_int64(env, result.bytesWritten, &bytesWritten);
    napi_set_named_property(env, object, "bytesWritten", bytesWritten);
    napi_set_named_property(env, object, "make", StringValue(env, result.make));
    napi_set_named_property(env, object, "model", StringValue(env, result.model));
    napi_set_named_property(env, object, "normalizedMake", StringValue(env, result.normalizedMake));
    napi_set_named_property(env, object, "normalizedModel", StringValue(env, result.normalizedModel));
    napi_set_named_property(env, object, "decoder", StringValue(env, result.decoder));
    napi_set_named_property(env, object, "outputPrimaries", StringValue(env, result.outputPrimaries));
    napi_set_named_property(env, object, "outputTransfer", StringValue(env, result.outputTransfer));
    napi_set_named_property(env, object, "outputProfileId", StringValue(env, result.outputProfileId));
    napi_set_named_property(env, object, "cameraWhiteBalance", FloatArray(env, result.cameraWhiteBalance, 4));
    napi_set_named_property(env, object, "cameraToXyz", FloatArray(env, result.cameraToXyz, 12));
    return object;
}

void CompleteDecode(napi_env env, napi_status status, void *rawData)
{
    auto *work = static_cast<RawDecodeWork *>(rawData);
    {
        std::lock_guard<std::mutex> lock(gActiveDecodeMutex);
        gActiveDecodes.erase(work->requestId);
    }
    if (status != napi_ok || !work->errorCode.empty()) {
        const std::string code = work->errorCode.empty() ? "RAW_ASYNC_FAILED" : work->errorCode;
        const std::string message = work->errorMessage.empty() ? "Native RAW 异步任务失败" : work->errorMessage;
        napi_reject_deferred(env, work->deferred, CreateError(env, code, message));
    } else {
        napi_resolve_deferred(env, work->deferred, CreateDecodeResult(env, work->result));
    }
    napi_delete_async_work(env, work->work);
    delete work;
}

napi_value DecodeToLinearTiff(napi_env env, napi_callback_info info)
{
    size_t argc = 3;
    napi_value args[3]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto *work = new RawDecodeWork();
    if (argc != 3 || !ReadString(env, args[0], work->sourcePath) ||
        !ReadString(env, args[1], work->outputPath) ||
        !ReadNamedBoolean(env, args[2], "halfSize", work->halfSize) ||
        !ReadNamedDouble(env, args[2], "exposureEv", work->exposureEv) ||
        !ReadNamedInt32(env, args[2], "highlightMode", work->highlightMode) ||
        napi_get_named_property(env, args[2], "requestId", &args[0]) != napi_ok ||
        napi_get_value_uint32(env, args[0], &work->requestId) != napi_ok) {
        delete work;
        return Throw(env, "INVALID_ARGUMENT", "decodeToLinearTiff 参数不完整");
    }
    if (!std::isfinite(work->exposureEv) || work->exposureEv < kMinimumExposureEv ||
        work->exposureEv > kMaximumExposureEv || work->highlightMode < 0 || work->highlightMode > 9 ||
        work->sourcePath == work->outputPath || work->requestId == 0) {
        delete work;
        return Throw(env, "INVALID_ARGUMENT", "RAW 显影参数超出安全范围");
    }

    napi_value promise;
    napi_value resourceName;
    if (napi_create_promise(env, &work->deferred, &promise) != napi_ok ||
        napi_create_string_utf8(env, "LumenDecodeRaw", NAPI_AUTO_LENGTH, &resourceName) != napi_ok ||
        napi_create_async_work(env, nullptr, resourceName, ExecuteDecode, CompleteDecode,
                               work, &work->work) != napi_ok) {
        if (work->work != nullptr) {
            napi_delete_async_work(env, work->work);
        }
        delete work;
        return Throw(env, "RAW_ASYNC_FAILED", "无法创建 Native RAW 解码任务");
    }
    {
        std::lock_guard<std::mutex> lock(gActiveDecodeMutex);
        if (gActiveDecodes.find(work->requestId) != gActiveDecodes.end()) {
            napi_delete_async_work(env, work->work);
            delete work;
            return Throw(env, "INVALID_ARGUMENT", "RAW 请求 ID 重复");
        }
        gActiveDecodes[work->requestId] = work;
    }
    if (napi_queue_async_work(env, work->work) != napi_ok) {
        {
            std::lock_guard<std::mutex> lock(gActiveDecodeMutex);
            gActiveDecodes.erase(work->requestId);
        }
        napi_delete_async_work(env, work->work);
        delete work;
        return Throw(env, "RAW_ASYNC_FAILED", "无法启动 Native RAW 解码任务");
    }
    return promise;
}

napi_value CancelDecode(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value args[1]{};
    uint32_t requestId = 0;
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc != 1 || napi_get_value_uint32(env, args[0], &requestId) != napi_ok || requestId == 0) {
        return Throw(env, "INVALID_ARGUMENT", "cancelDecode 参数无效");
    }
    {
        std::lock_guard<std::mutex> lock(gActiveDecodeMutex);
        const auto found = gActiveDecodes.find(requestId);
        if (found != gActiveDecodes.end()) found->second->cancelled.store(true);
    }
    napi_value result;
    napi_get_undefined(env, &result);
    return result;
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor descriptors[] = {
        {"decodeToLinearTiff", nullptr, DecodeToLinearTiff, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancelDecode", nullptr, CancelDecode, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors);
    return exports;
}

} // namespace

static napi_module lumenRawModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "lumen_raw",
    .nm_priv = nullptr,
    .reserved = {nullptr, nullptr, nullptr, nullptr},
};

extern "C" __attribute__((constructor)) void RegisterLumenRawModule()
{
    napi_module_register(&lumenRawModule);
}
