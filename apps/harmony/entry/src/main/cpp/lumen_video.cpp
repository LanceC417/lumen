#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <deque>
#include <fcntl.h>
#include <memory>
#include <mutex>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <unordered_map>

#include "multimedia/player_framework/native_avbuffer.h"
#include "multimedia/player_framework/native_avcapability.h"
#include "multimedia/player_framework/native_avcodec_base.h"
#include "multimedia/player_framework/native_avcodec_videoencoder.h"
#include "multimedia/player_framework/native_avformat.h"
#include "multimedia/player_framework/native_avmuxer.h"
#include "napi/native_api.h"

namespace {

constexpr int32_t kMaximumEdge = 8192;
constexpr int64_t kMaximumPixels = 32'000'000;
constexpr std::chrono::seconds kInputTimeout(10);
constexpr std::chrono::seconds kFinishTimeout(90);

struct InputSlot {
    uint32_t index = 0;
    OH_AVBuffer *buffer = nullptr;
};

struct FinishResult {
    uint32_t sampleCount = 0;
    int64_t fileSize = 0;
};

class EncoderSession {
public:
    EncoderSession(std::string outputPath, int32_t width, int32_t height, int32_t frameRate, int64_t bitrate)
        : outputPath_(std::move(outputPath)), width_(width), height_(height), frameRate_(frameRate), bitrate_(bitrate) {}

    ~EncoderSession()
    {
        Cleanup(false);
    }

    bool Start(std::string &error)
    {
        if (!ValidateCapability(error)) {
            return false;
        }
        fd_ = open(outputPath_.c_str(), O_RDWR | O_CREAT | O_TRUNC, 0600);
        if (fd_ < 0) {
            error = "无法创建 MP4 输出文件";
            return false;
        }
        muxer_ = OH_AVMuxer_Create(fd_, AV_OUTPUT_FORMAT_MPEG_4);
        if (muxer_ == nullptr) {
            error = "系统无法创建 MPEG-4 封装器";
            Cleanup(true);
            return false;
        }
        codec_ = OH_VideoEncoder_CreateByMime(OH_AVCODEC_MIMETYPE_VIDEO_AVC);
        if (codec_ == nullptr) {
            error = "当前设备没有可用的 H.264 编码器";
            Cleanup(true);
            return false;
        }

        OH_AVCodecCallback callback{};
        callback.onError = OnCodecError;
        callback.onStreamChanged = OnStreamChanged;
        callback.onNeedInputBuffer = OnNeedInputBuffer;
        callback.onNewOutputBuffer = OnNewOutputBuffer;
        if (!Check(OH_VideoEncoder_RegisterCallback(codec_, callback, this), "注册 H.264 编码回调", error)) {
            Cleanup(true);
            return false;
        }

        OH_AVFormat *format = OH_AVFormat_CreateVideoFormat(
            OH_AVCODEC_MIMETYPE_VIDEO_AVC, width_, height_);
        if (format == nullptr) {
            error = "无法创建 H.264 编码参数";
            Cleanup(true);
            return false;
        }
        bool formatOk = OH_AVFormat_SetIntValue(format, OH_MD_KEY_PIXEL_FORMAT, AV_PIXEL_FORMAT_NV12) &&
            OH_AVFormat_SetDoubleValue(format, OH_MD_KEY_FRAME_RATE, static_cast<double>(frameRate_)) &&
            OH_AVFormat_SetLongValue(format, OH_MD_KEY_BITRATE, bitrate_) &&
            OH_AVFormat_SetIntValue(format, OH_MD_KEY_VIDEO_ENCODE_BITRATE_MODE,
                                    static_cast<int32_t>(bitrateMode_)) &&
            OH_AVFormat_SetIntValue(format, OH_MD_KEY_RANGE_FLAG, 0) &&
            OH_AVFormat_SetIntValue(format, OH_MD_KEY_COLOR_PRIMARIES, COLOR_PRIMARY_BT709) &&
            OH_AVFormat_SetIntValue(format, OH_MD_KEY_TRANSFER_CHARACTERISTICS,
                                    TRANSFER_CHARACTERISTIC_BT709) &&
            OH_AVFormat_SetIntValue(format, OH_MD_KEY_MATRIX_COEFFICIENTS, MATRIX_COEFFICIENT_BT709) &&
            OH_AVFormat_SetIntValue(format, OH_MD_KEY_I_FRAME_INTERVAL, 1000);
        if (!formatOk) {
            OH_AVFormat_Destroy(format);
            error = "无法写入 H.264 编码参数";
            Cleanup(true);
            return false;
        }
        OH_AVErrCode configureCode = OH_VideoEncoder_Configure(codec_, format);
        OH_AVFormat_Destroy(format);
        if (!Check(configureCode, "配置 H.264 编码器", error) || !ResolveInputLayout(error) ||
            !Check(OH_VideoEncoder_Prepare(codec_), "准备 H.264 编码器", error) ||
            !Check(OH_VideoEncoder_Start(codec_), "启动 H.264 编码器", error)) {
            Cleanup(true);
            return false;
        }
        codecStarted_ = true;
        return true;
    }

    bool PushRgba(const uint8_t *rgba, size_t byteLength, int64_t ptsUs,
                  uint8_t backgroundRed, uint8_t backgroundGreen, uint8_t backgroundBlue,
                  std::string &error)
    {
        std::lock_guard<std::mutex> operationLock(operationMutex_);
        const size_t expectedBytes = static_cast<size_t>(width_) * static_cast<size_t>(height_) * 4U;
        if (rgba == nullptr || byteLength != expectedBytes) {
            error = "RGBA 帧缓冲区长度与视频尺寸不一致";
            return false;
        }
        InputSlot slot;
        if (!WaitForInput(slot, error)) {
            return false;
        }
        const size_t nv12Bytes = static_cast<size_t>(inputStride_) *
            static_cast<size_t>(inputSliceHeight_) * 3U / 2U;
        uint8_t *destination = OH_AVBuffer_GetAddr(slot.buffer);
        int32_t capacity = OH_AVBuffer_GetCapacity(slot.buffer);
        if (destination == nullptr || capacity < 0 || static_cast<size_t>(capacity) < nv12Bytes) {
            error = "H.264 编码器提供的输入缓冲区不足以容纳 NV12 帧";
            SetError(error);
            return false;
        }
        ConvertRgbaToNv12(rgba, destination, backgroundRed, backgroundGreen, backgroundBlue);
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (cancelled_) {
                error = "视频编码已取消";
                return false;
            }
        }
        OH_AVCodecBufferAttr attr{};
        attr.pts = ptsUs;
        attr.size = static_cast<int32_t>(nv12Bytes);
        attr.offset = 0;
        attr.flags = AVCODEC_BUFFER_FLAGS_NONE;
        OH_AVErrCode attrCode = OH_AVBuffer_SetBufferAttr(slot.buffer, &attr);
        if (attrCode != AV_ERR_OK) {
            error = ErrorWithCode("设置 H.264 输入帧时间戳", attrCode);
            SetError(error);
            return false;
        }
        OH_AVErrCode pushCode = OH_VideoEncoder_PushInputBuffer(codec_, slot.index);
        if (pushCode != AV_ERR_OK) {
            error = ErrorWithCode("提交 H.264 输入帧", pushCode);
            SetError(error);
            return false;
        }
        return true;
    }

    bool Finish(int64_t eosPtsUs, FinishResult &result, std::string &error)
    {
        std::lock_guard<std::mutex> operationLock(operationMutex_);
        InputSlot slot;
        if (!WaitForInput(slot, error)) {
            Cleanup(true);
            return false;
        }
        OH_AVCodecBufferAttr attr{};
        attr.pts = eosPtsUs;
        attr.size = 0;
        attr.offset = 0;
        attr.flags = AVCODEC_BUFFER_FLAGS_EOS;
        OH_AVErrCode attrCode = OH_AVBuffer_SetBufferAttr(slot.buffer, &attr);
        if (attrCode != AV_ERR_OK) {
            error = ErrorWithCode("设置 H.264 结束帧", attrCode);
            Cleanup(true);
            return false;
        }
        OH_AVErrCode pushCode = OH_VideoEncoder_PushInputBuffer(codec_, slot.index);
        if (pushCode != AV_ERR_OK) {
            error = ErrorWithCode("提交 H.264 结束帧", pushCode);
            Cleanup(true);
            return false;
        }

        {
            std::unique_lock<std::mutex> lock(mutex_);
            bool completed = finishCondition_.wait_for(lock, kFinishTimeout, [this] {
                return outputEos_ || cancelled_ || !error_.empty();
            });
            if (!completed) {
                error = "等待 H.264 编码器完成超时";
            } else if (!error_.empty()) {
                error = error_;
            } else if (cancelled_) {
                error = "视频编码已取消";
            }
        }
        if (!error.empty()) {
            Cleanup(true);
            return false;
        }

        if (codec_ != nullptr && codecStarted_) {
            OH_AVErrCode stopCode = OH_VideoEncoder_Stop(codec_);
            codecStarted_ = false;
            if (stopCode != AV_ERR_OK) {
                error = ErrorWithCode("停止 H.264 编码器", stopCode);
                Cleanup(true);
                return false;
            }
        }
        if (muxer_ == nullptr || !muxerStarted_) {
            error = "H.264 编码器没有产生可封装的视频轨道";
            Cleanup(true);
            return false;
        }
        OH_AVErrCode muxerStopCode = OH_AVMuxer_Stop(muxer_);
        muxerStarted_ = false;
        if (muxerStopCode != AV_ERR_OK) {
            error = ErrorWithCode("完成 MPEG-4 封装", muxerStopCode);
            Cleanup(true);
            return false;
        }
        fsync(fd_);
        struct stat fileStat{};
        if (fstat(fd_, &fileStat) != 0 || fileStat.st_size <= 0) {
            error = "MP4 封装器没有写出有效文件";
            Cleanup(true);
            return false;
        }
        result.sampleCount = writtenSamples_;
        result.fileSize = fileStat.st_size;
        Cleanup(false);
        return true;
    }

    void RequestCancel()
    {
        std::lock_guard<std::mutex> lock(mutex_);
        cancelled_ = true;
        inputCondition_.notify_all();
        finishCondition_.notify_all();
    }

    void CompleteCancel()
    {
        std::lock_guard<std::mutex> operationLock(operationMutex_);
        Cleanup(true);
    }

private:
    static void OnCodecError(OH_AVCodec *, int32_t errorCode, void *userData)
    {
        auto *session = static_cast<EncoderSession *>(userData);
        if (session != nullptr) {
            session->SetError("H.264 编码器异步错误（" + std::to_string(errorCode) + "）");
        }
    }

    static void OnStreamChanged(OH_AVCodec *, OH_AVFormat *format, void *userData)
    {
        auto *session = static_cast<EncoderSession *>(userData);
        if (session == nullptr || format == nullptr) {
            return;
        }
        std::lock_guard<std::mutex> lock(session->mutex_);
        if (session->cancelled_ || !session->error_.empty() || session->muxerStarted_) {
            return;
        }
        int32_t trackIndex = -1;
        OH_AVErrCode addCode = OH_AVMuxer_AddTrack(session->muxer_, &trackIndex, format);
        if (addCode != AV_ERR_OK || trackIndex < 0) {
            session->SetErrorLocked(ErrorWithCode("添加 H.264 视频轨道", addCode));
            return;
        }
        OH_AVErrCode startCode = OH_AVMuxer_Start(session->muxer_);
        if (startCode != AV_ERR_OK) {
            session->SetErrorLocked(ErrorWithCode("启动 MPEG-4 封装器", startCode));
            return;
        }
        session->trackIndex_ = trackIndex;
        session->muxerStarted_ = true;
    }

    static void OnNeedInputBuffer(OH_AVCodec *, uint32_t index, OH_AVBuffer *buffer, void *userData)
    {
        auto *session = static_cast<EncoderSession *>(userData);
        if (session == nullptr || buffer == nullptr) {
            return;
        }
        std::lock_guard<std::mutex> lock(session->mutex_);
        if (session->cancelled_ || !session->error_.empty()) {
            return;
        }
        session->inputSlots_.push_back({index, buffer});
        session->inputCondition_.notify_one();
    }

    static void OnNewOutputBuffer(OH_AVCodec *codec, uint32_t index, OH_AVBuffer *buffer, void *userData)
    {
        auto *session = static_cast<EncoderSession *>(userData);
        if (session == nullptr || buffer == nullptr) {
            if (codec != nullptr) {
                OH_VideoEncoder_FreeOutputBuffer(codec, index);
            }
            return;
        }
        OH_AVCodecBufferAttr attr{};
        OH_AVErrCode attrCode = OH_AVBuffer_GetBufferAttr(buffer, &attr);
        bool eos = attrCode == AV_ERR_OK && (attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0;
        if (attrCode != AV_ERR_OK) {
            session->SetError(ErrorWithCode("读取 H.264 输出缓冲属性", attrCode));
        } else if (attr.size > 0 && (attr.flags & AVCODEC_BUFFER_FLAGS_CODEC_DATA) == 0) {
            std::lock_guard<std::mutex> lock(session->mutex_);
            if (!session->cancelled_ && session->error_.empty()) {
                if (!session->muxerStarted_ || session->trackIndex_ < 0) {
                    session->SetErrorLocked("H.264 输出先于视频轨道就绪，无法安全封装");
                } else {
                    OH_AVErrCode writeCode = OH_AVMuxer_WriteSampleBuffer(
                        session->muxer_, static_cast<uint32_t>(session->trackIndex_), buffer);
                    if (writeCode != AV_ERR_OK) {
                        session->SetErrorLocked(ErrorWithCode("写入 MPEG-4 视频样本", writeCode));
                    } else {
                        session->writtenSamples_ += 1;
                    }
                }
            }
        }
        OH_AVErrCode freeCode = OH_VideoEncoder_FreeOutputBuffer(codec, index);
        if (freeCode != AV_ERR_OK) {
            session->SetError(ErrorWithCode("归还 H.264 输出缓冲区", freeCode));
        }
        if (eos) {
            std::lock_guard<std::mutex> lock(session->mutex_);
            session->outputEos_ = true;
            session->finishCondition_.notify_all();
        }
    }

    bool ValidateCapability(std::string &error)
    {
        if (width_ <= 0 || height_ <= 0 || width_ > kMaximumEdge || height_ > kMaximumEdge ||
            width_ % 2 != 0 || height_ % 2 != 0 ||
            static_cast<int64_t>(width_) * static_cast<int64_t>(height_) > kMaximumPixels) {
            error = "H.264 视频宽高必须为偶数，且不能超过本地安全尺寸上限";
            return false;
        }
        if (frameRate_ < 1 || frameRate_ > 120 || bitrate_ < 100'000 || bitrate_ > 200'000'000) {
            error = "帧率或码率超出本地安全范围";
            return false;
        }
        OH_AVCapability *capability = OH_AVCodec_GetCapability(OH_AVCODEC_MIMETYPE_VIDEO_AVC, true);
        if (capability == nullptr) {
            error = "当前设备没有声明 H.264 编码能力";
            return false;
        }
        if (!OH_AVCapability_AreVideoSizeAndFrameRateSupported(capability, width_, height_, frameRate_)) {
            error = "当前设备的 H.264 编码器不支持请求的尺寸与帧率组合";
            return false;
        }
        const int32_t *pixelFormats = nullptr;
        uint32_t pixelFormatCount = 0;
        if (OH_AVCapability_GetVideoSupportedPixelFormats(capability, &pixelFormats, &pixelFormatCount) != AV_ERR_OK ||
            pixelFormats == nullptr) {
            error = "无法读取当前 H.264 编码器的输入像素格式";
            return false;
        }
        bool supportsNv12 = false;
        for (uint32_t index = 0; index < pixelFormatCount; index += 1) {
            if (pixelFormats[index] == AV_PIXEL_FORMAT_NV12) {
                supportsNv12 = true;
                break;
            }
        }
        if (!supportsNv12) {
            error = "当前 H.264 编码器不支持 NV12 缓冲输入";
            return false;
        }
        if (OH_AVCapability_IsEncoderBitrateModeSupported(capability, BITRATE_MODE_VBR)) {
            bitrateMode_ = BITRATE_MODE_VBR;
        } else if (OH_AVCapability_IsEncoderBitrateModeSupported(capability, BITRATE_MODE_CBR)) {
            bitrateMode_ = BITRATE_MODE_CBR;
        } else {
            error = "当前 H.264 编码器不支持可控的 VBR 或 CBR 码率模式";
            return false;
        }
        OH_AVRange bitrateRange{};
        if (OH_AVCapability_GetEncoderBitrateRange(capability, &bitrateRange) == AV_ERR_OK &&
            (bitrate_ < bitrateRange.minVal || bitrate_ > bitrateRange.maxVal)) {
            error = "请求码率不在当前 H.264 编码器支持范围内";
            return false;
        }
        return true;
    }

    bool ResolveInputLayout(std::string &error)
    {
        OH_AVFormat *description = OH_VideoEncoder_GetInputDescription(codec_);
        if (description == nullptr) {
            error = "H.264 编码器没有返回 NV12 输入缓冲布局";
            return false;
        }
        int32_t stride = width_;
        int32_t sliceHeight = height_;
        int32_t describedStride = 0;
        int32_t describedSliceHeight = 0;
        if (OH_AVFormat_GetIntValue(description, OH_MD_KEY_VIDEO_STRIDE, &describedStride)) {
            stride = describedStride;
        }
        if (OH_AVFormat_GetIntValue(description, OH_MD_KEY_VIDEO_SLICE_HEIGHT, &describedSliceHeight)) {
            sliceHeight = describedSliceHeight;
        }
        OH_AVFormat_Destroy(description);
        if (stride < width_ || sliceHeight < height_ || stride % 2 != 0 || sliceHeight % 2 != 0) {
            error = "H.264 编码器返回了无效的 NV12 步幅或平面高度";
            return false;
        }
        const int64_t bufferBytes = static_cast<int64_t>(stride) * static_cast<int64_t>(sliceHeight) * 3 / 2;
        if (bufferBytes <= 0 || bufferBytes > INT32_MAX) {
            error = "H.264 编码器返回的 NV12 输入布局超出安全范围";
            return false;
        }
        inputStride_ = stride;
        inputSliceHeight_ = sliceHeight;
        return true;
    }

    bool WaitForInput(InputSlot &slot, std::string &error)
    {
        std::unique_lock<std::mutex> lock(mutex_);
        bool available = inputCondition_.wait_for(lock, kInputTimeout, [this] {
            return !inputSlots_.empty() || cancelled_ || !error_.empty();
        });
        if (!available) {
            error = "等待 H.264 输入缓冲区超时";
            return false;
        }
        if (!error_.empty()) {
            error = error_;
            return false;
        }
        if (cancelled_) {
            error = "视频编码已取消";
            return false;
        }
        slot = inputSlots_.front();
        inputSlots_.pop_front();
        return true;
    }

    void ConvertRgbaToNv12(const uint8_t *rgba, uint8_t *nv12,
                           uint8_t backgroundRed, uint8_t backgroundGreen, uint8_t backgroundBlue) const
    {
        const int32_t yPlaneBytes = inputStride_ * inputSliceHeight_;
        uint8_t *uvPlane = nv12 + yPlaneBytes;
        std::memset(nv12, 16, static_cast<size_t>(yPlaneBytes));
        std::memset(uvPlane, 128, static_cast<size_t>(yPlaneBytes) / 2U);
        for (int32_t y = 0; y < height_; y += 1) {
            for (int32_t x = 0; x < width_; x += 1) {
                const size_t offset = (static_cast<size_t>(y) * width_ + x) * 4U;
                int32_t alpha = rgba[offset + 3];
                int32_t inverseAlpha = 255 - alpha;
                int32_t red = (rgba[offset] * alpha + backgroundRed * inverseAlpha + 127) / 255;
                int32_t green = (rgba[offset + 1] * alpha + backgroundGreen * inverseAlpha + 127) / 255;
                int32_t blue = (rgba[offset + 2] * alpha + backgroundBlue * inverseAlpha + 127) / 255;
                nv12[y * inputStride_ + x] =
                    ClampByte(((47 * red + 157 * green + 16 * blue + 128) >> 8) + 16);
            }
        }
        for (int32_t y = 0; y < height_; y += 2) {
            for (int32_t x = 0; x < width_; x += 2) {
                int32_t sumU = 0;
                int32_t sumV = 0;
                for (int32_t deltaY = 0; deltaY < 2; deltaY += 1) {
                    for (int32_t deltaX = 0; deltaX < 2; deltaX += 1) {
                        const size_t offset = (static_cast<size_t>(y + deltaY) * width_ + x + deltaX) * 4U;
                        int32_t alpha = rgba[offset + 3];
                        int32_t inverseAlpha = 255 - alpha;
                        int32_t red = (rgba[offset] * alpha + backgroundRed * inverseAlpha + 127) / 255;
                        int32_t green = (rgba[offset + 1] * alpha + backgroundGreen * inverseAlpha + 127) / 255;
                        int32_t blue = (rgba[offset + 2] * alpha + backgroundBlue * inverseAlpha + 127) / 255;
                        sumU += ((-26 * red - 87 * green + 112 * blue + 128) >> 8) + 128;
                        sumV += ((112 * red - 102 * green - 10 * blue + 128) >> 8) + 128;
                    }
                }
                size_t uvOffset = static_cast<size_t>(y / 2) * inputStride_ + x;
                uvPlane[uvOffset] = ClampByte((sumU + 2) / 4);
                uvPlane[uvOffset + 1] = ClampByte((sumV + 2) / 4);
            }
        }
    }

    static uint8_t ClampByte(int32_t value)
    {
        return static_cast<uint8_t>(std::max(0, std::min(255, value)));
    }

    static bool Check(OH_AVErrCode code, const std::string &operation, std::string &error)
    {
        if (code == AV_ERR_OK) {
            return true;
        }
        error = ErrorWithCode(operation, code);
        return false;
    }

    static std::string ErrorWithCode(const std::string &operation, OH_AVErrCode code)
    {
        return operation + "失败（AVCodec 错误 " + std::to_string(static_cast<int32_t>(code)) + "）";
    }

    void SetError(const std::string &message)
    {
        std::lock_guard<std::mutex> lock(mutex_);
        SetErrorLocked(message);
    }

    void SetErrorLocked(const std::string &message)
    {
        if (error_.empty()) {
            error_ = message;
        }
        inputCondition_.notify_all();
        finishCondition_.notify_all();
    }

    void Cleanup(bool removeOutput)
    {
        if (codec_ != nullptr) {
            if (codecStarted_) {
                OH_VideoEncoder_Stop(codec_);
                codecStarted_ = false;
            }
            OH_VideoEncoder_Destroy(codec_);
            codec_ = nullptr;
        }
        if (muxer_ != nullptr) {
            if (muxerStarted_) {
                OH_AVMuxer_Stop(muxer_);
                muxerStarted_ = false;
            }
            OH_AVMuxer_Destroy(muxer_);
            muxer_ = nullptr;
        }
        if (fd_ >= 0) {
            close(fd_);
            fd_ = -1;
        }
        if (removeOutput) {
            unlink(outputPath_.c_str());
        }
    }

    std::string outputPath_;
    int32_t width_;
    int32_t height_;
    int32_t frameRate_;
    int64_t bitrate_;
    OH_BitrateMode bitrateMode_ = BITRATE_MODE_VBR;
    int32_t inputStride_ = 0;
    int32_t inputSliceHeight_ = 0;
    int32_t fd_ = -1;
    OH_AVCodec *codec_ = nullptr;
    OH_AVMuxer *muxer_ = nullptr;
    int32_t trackIndex_ = -1;
    bool codecStarted_ = false;
    bool muxerStarted_ = false;
    bool outputEos_ = false;
    bool cancelled_ = false;
    uint32_t writtenSamples_ = 0;
    std::string error_;
    std::mutex operationMutex_;
    std::mutex mutex_;
    std::condition_variable inputCondition_;
    std::condition_variable finishCondition_;
    std::deque<InputSlot> inputSlots_;
};

std::mutex gSessionsMutex;
std::unordered_map<int64_t, std::shared_ptr<EncoderSession>> gSessions;
int64_t gNextSessionId = 1;

napi_value Throw(napi_env env, const char *code, const std::string &message)
{
    napi_throw_error(env, code, message.c_str());
    return nullptr;
}

bool ReadInt32(napi_env env, napi_value value, int32_t &result)
{
    return napi_get_value_int32(env, value, &result) == napi_ok;
}

bool ReadInt64(napi_env env, napi_value value, int64_t &result)
{
    return napi_get_value_int64(env, value, &result) == napi_ok;
}

bool ReadString(napi_env env, napi_value value, std::string &result)
{
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok || length == 0) {
        return false;
    }
    std::unique_ptr<char[]> buffer(new char[length + 1]);
    size_t written = 0;
    if (napi_get_value_string_utf8(env, value, buffer.get(), length + 1, &written) != napi_ok) {
        return false;
    }
    result.assign(buffer.get(), written);
    return true;
}

std::shared_ptr<EncoderSession> FindSession(int64_t sessionId)
{
    std::lock_guard<std::mutex> lock(gSessionsMutex);
    auto iterator = gSessions.find(sessionId);
    return iterator == gSessions.end() ? nullptr : iterator->second;
}

napi_value CreateEncoder(napi_env env, napi_callback_info info)
{
    size_t argc = 5;
    napi_value args[5]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc != 5) {
        return Throw(env, "INVALID_ARGUMENT", "createEncoder 需要输出路径、宽、高、帧率和码率");
    }
    std::string outputPath;
    int32_t width = 0;
    int32_t height = 0;
    int32_t frameRate = 0;
    int64_t bitrate = 0;
    if (!ReadString(env, args[0], outputPath) || !ReadInt32(env, args[1], width) ||
        !ReadInt32(env, args[2], height) || !ReadInt32(env, args[3], frameRate) ||
        !ReadInt64(env, args[4], bitrate)) {
        return Throw(env, "INVALID_ARGUMENT", "H.264 编码参数类型不正确");
    }
    auto session = std::make_shared<EncoderSession>(outputPath, width, height, frameRate, bitrate);
    std::string error;
    if (!session->Start(error)) {
        return Throw(env, "ENCODER_CREATE_FAILED", error);
    }
    int64_t sessionId;
    {
        std::lock_guard<std::mutex> lock(gSessionsMutex);
        sessionId = gNextSessionId++;
        gSessions.emplace(sessionId, std::move(session));
    }
    napi_value result;
    napi_create_int64(env, sessionId, &result);
    return result;
}

napi_value CreateError(napi_env env, const char *code, const std::string &message)
{
    napi_value codeValue;
    napi_value messageValue;
    napi_value errorValue;
    napi_create_string_utf8(env, code, NAPI_AUTO_LENGTH, &codeValue);
    napi_create_string_utf8(env, message.c_str(), NAPI_AUTO_LENGTH, &messageValue);
    napi_create_error(env, codeValue, messageValue, &errorValue);
    return errorValue;
}

struct PushFrameWork {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    napi_ref arrayBufferReference = nullptr;
    std::shared_ptr<EncoderSession> session;
    const uint8_t *rgba = nullptr;
    size_t byteLength = 0;
    int64_t ptsUs = 0;
    uint8_t red = 0;
    uint8_t green = 0;
    uint8_t blue = 0;
    bool success = false;
    std::string error;
};

void ExecutePushFrame(napi_env, void *rawData)
{
    auto *data = static_cast<PushFrameWork *>(rawData);
    data->success = data->session->PushRgba(data->rgba, data->byteLength, data->ptsUs,
                                            data->red, data->green, data->blue, data->error);
}

void CompletePushFrame(napi_env env, napi_status status, void *rawData)
{
    auto *data = static_cast<PushFrameWork *>(rawData);
    if (data->arrayBufferReference != nullptr) {
        napi_delete_reference(env, data->arrayBufferReference);
    }
    if (status != napi_ok || !data->success) {
        const std::string message = data->error.empty() ? "H.264 异步帧任务没有正常完成" : data->error;
        napi_reject_deferred(env, data->deferred, CreateError(env, "FRAME_ENCODE_FAILED", message));
    } else {
        napi_value undefinedValue;
        napi_get_undefined(env, &undefinedValue);
        napi_resolve_deferred(env, data->deferred, undefinedValue);
    }
    napi_delete_async_work(env, data->work);
    delete data;
}

napi_value PushRgbaFrame(napi_env env, napi_callback_info info)
{
    size_t argc = 7;
    napi_value args[7]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc != 7) {
        return Throw(env, "INVALID_ARGUMENT", "pushRgbaFrame 参数数量不正确");
    }
    int64_t sessionId = 0;
    int64_t ptsUs = 0;
    int32_t red = 0;
    int32_t green = 0;
    int32_t blue = 0;
    void *rgba = nullptr;
    size_t byteLength = 0;
    if (!ReadInt64(env, args[0], sessionId) ||
        napi_get_arraybuffer_info(env, args[1], &rgba, &byteLength) != napi_ok ||
        !ReadInt64(env, args[2], ptsUs) || !ReadInt32(env, args[3], red) ||
        !ReadInt32(env, args[4], green) || !ReadInt32(env, args[5], blue)) {
        return Throw(env, "INVALID_ARGUMENT", "RGBA 帧参数类型不正确");
    }
    // 第七个参数为保留位，必须是 0，避免 JS/Native 接口版本悄悄错位。
    int32_t reserved = -1;
    if (!ReadInt32(env, args[6], reserved) || reserved != 0 || red < 0 || red > 255 ||
        green < 0 || green > 255 || blue < 0 || blue > 255) {
        return Throw(env, "INVALID_ARGUMENT", "背景色或 Native 接口版本不正确");
    }
    std::shared_ptr<EncoderSession> session = FindSession(sessionId);
    if (session == nullptr) {
        return Throw(env, "SESSION_NOT_FOUND", "H.264 编码会话不存在或已结束");
    }

    auto *data = new PushFrameWork();
    data->session = session;
    data->rgba = static_cast<const uint8_t *>(rgba);
    data->byteLength = byteLength;
    data->ptsUs = ptsUs;
    data->red = static_cast<uint8_t>(red);
    data->green = static_cast<uint8_t>(green);
    data->blue = static_cast<uint8_t>(blue);
    napi_value promise;
    napi_value resourceName;
    if (napi_create_promise(env, &data->deferred, &promise) != napi_ok ||
        napi_create_reference(env, args[1], 1, &data->arrayBufferReference) != napi_ok ||
        napi_create_string_utf8(env, "LumenPushVideoFrame", NAPI_AUTO_LENGTH, &resourceName) != napi_ok ||
        napi_create_async_work(env, nullptr, resourceName, ExecutePushFrame, CompletePushFrame,
                               data, &data->work) != napi_ok ||
        napi_queue_async_work(env, data->work) != napi_ok) {
        if (data->work != nullptr) {
            napi_delete_async_work(env, data->work);
        }
        if (data->arrayBufferReference != nullptr) {
            napi_delete_reference(env, data->arrayBufferReference);
        }
        delete data;
        return Throw(env, "ASYNC_WORK_FAILED", "无法创建 H.264 异步帧任务");
    }
    return promise;
}

struct FinishEncoderWork {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    int64_t sessionId = 0;
    int64_t eosPtsUs = 0;
    std::shared_ptr<EncoderSession> session;
    FinishResult result;
    bool success = false;
    std::string error;
};

void ExecuteFinishEncoder(napi_env, void *rawData)
{
    auto *data = static_cast<FinishEncoderWork *>(rawData);
    data->success = data->session->Finish(data->eosPtsUs, data->result, data->error);
}

void CompleteFinishEncoder(napi_env env, napi_status status, void *rawData)
{
    auto *data = static_cast<FinishEncoderWork *>(rawData);
    {
        std::lock_guard<std::mutex> lock(gSessionsMutex);
        auto iterator = gSessions.find(data->sessionId);
        if (iterator != gSessions.end() && iterator->second == data->session) {
            gSessions.erase(iterator);
        }
    }
    if (status != napi_ok || !data->success) {
        const std::string message = data->error.empty() ? "H.264 异步完成任务没有正常结束" : data->error;
        napi_reject_deferred(env, data->deferred, CreateError(env, "ENCODER_FINISH_FAILED", message));
    } else {
        napi_value resultValue;
        napi_value sampleCount;
        napi_value fileSize;
        napi_create_object(env, &resultValue);
        napi_create_uint32(env, data->result.sampleCount, &sampleCount);
        napi_create_int64(env, data->result.fileSize, &fileSize);
        napi_set_named_property(env, resultValue, "sampleCount", sampleCount);
        napi_set_named_property(env, resultValue, "fileSize", fileSize);
        napi_resolve_deferred(env, data->deferred, resultValue);
    }
    napi_delete_async_work(env, data->work);
    delete data;
}

napi_value FinishEncoder(napi_env env, napi_callback_info info)
{
    size_t argc = 2;
    napi_value args[2]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sessionId = 0;
    int64_t eosPtsUs = 0;
    if (argc != 2 || !ReadInt64(env, args[0], sessionId) || !ReadInt64(env, args[1], eosPtsUs)) {
        return Throw(env, "INVALID_ARGUMENT", "finishEncoder 参数不正确");
    }
    std::shared_ptr<EncoderSession> session = FindSession(sessionId);
    if (session == nullptr) {
        return Throw(env, "SESSION_NOT_FOUND", "H.264 编码会话不存在或已结束");
    }

    auto *data = new FinishEncoderWork();
    data->sessionId = sessionId;
    data->eosPtsUs = eosPtsUs;
    data->session = session;
    napi_value promise;
    napi_value resourceName;
    if (napi_create_promise(env, &data->deferred, &promise) != napi_ok ||
        napi_create_string_utf8(env, "LumenFinishVideo", NAPI_AUTO_LENGTH, &resourceName) != napi_ok ||
        napi_create_async_work(env, nullptr, resourceName, ExecuteFinishEncoder, CompleteFinishEncoder,
                               data, &data->work) != napi_ok ||
        napi_queue_async_work(env, data->work) != napi_ok) {
        if (data->work != nullptr) {
            napi_delete_async_work(env, data->work);
        }
        delete data;
        return Throw(env, "ASYNC_WORK_FAILED", "无法创建 H.264 异步完成任务");
    }
    return promise;
}

struct CancelEncoderWork {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::shared_ptr<EncoderSession> session;
};

void ExecuteCancelEncoder(napi_env, void *rawData)
{
    auto *data = static_cast<CancelEncoderWork *>(rawData);
    if (data->session != nullptr) {
        data->session->CompleteCancel();
    }
}

void CompleteCancelEncoder(napi_env env, napi_status, void *rawData)
{
    auto *data = static_cast<CancelEncoderWork *>(rawData);
    napi_value undefinedValue;
    napi_get_undefined(env, &undefinedValue);
    napi_resolve_deferred(env, data->deferred, undefinedValue);
    napi_delete_async_work(env, data->work);
    delete data;
}

napi_value CancelEncoder(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sessionId = 0;
    if (argc != 1 || !ReadInt64(env, args[0], sessionId)) {
        return Throw(env, "INVALID_ARGUMENT", "cancelEncoder 参数不正确");
    }
    std::shared_ptr<EncoderSession> session;
    {
        std::lock_guard<std::mutex> lock(gSessionsMutex);
        auto iterator = gSessions.find(sessionId);
        if (iterator != gSessions.end()) {
            session = iterator->second;
            gSessions.erase(iterator);
        }
    }
    if (session != nullptr) {
        session->RequestCancel();
    }

    auto *data = new CancelEncoderWork();
    data->session = session;
    napi_value promise;
    napi_value resourceName;
    if (napi_create_promise(env, &data->deferred, &promise) != napi_ok ||
        napi_create_string_utf8(env, "LumenCancelVideo", NAPI_AUTO_LENGTH, &resourceName) != napi_ok ||
        napi_create_async_work(env, nullptr, resourceName, ExecuteCancelEncoder, CompleteCancelEncoder,
                               data, &data->work) != napi_ok ||
        napi_queue_async_work(env, data->work) != napi_ok) {
        if (data->work != nullptr) {
            napi_delete_async_work(env, data->work);
        }
        if (session != nullptr) {
            session->CompleteCancel();
        }
        delete data;
        return Throw(env, "ASYNC_WORK_FAILED", "无法创建 H.264 异步取消任务");
    }
    return promise;
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor descriptors[] = {
        {"createEncoder", nullptr, CreateEncoder, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"pushRgbaFrame", nullptr, PushRgbaFrame, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"finishEncoder", nullptr, FinishEncoder, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancelEncoder", nullptr, CancelEncoder, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors);
    return exports;
}

} // namespace

static napi_module lumenVideoModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "lumen_video",
    .nm_priv = nullptr,
    .reserved = {nullptr, nullptr, nullptr, nullptr},
};

extern "C" __attribute__((constructor)) void RegisterLumenVideoModule()
{
    napi_module_register(&lumenVideoModule);
}
