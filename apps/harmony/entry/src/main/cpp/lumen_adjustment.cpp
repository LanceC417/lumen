#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>

#include "napi/native_api.h"
#include "photographic_tone_math.h"
#include "photographic_spatial_math.h"

namespace {

constexpr std::size_t kDecodeLutSize = 256;
constexpr std::size_t kEncodeLutSize = 4096;
constexpr std::size_t kHistogramBinCount = 64;
constexpr std::size_t kHistogramValueCount = kHistogramBinCount * 4 + 5;

struct BasicAdjustmentOptions {
    double toneModelVersion = 1.0;
    double exposure = 0.0;
    double brightness = 0.0;
    double contrast = 0.0;
    double highlights = 0.0;
    double shadows = 0.0;
    double whites = 0.0;
    double blacks = 0.0;
    double temperature = 0.0;
    double tint = 0.0;
    double vibrance = 0.0;
    double saturation = 0.0;
    double dehaze = 0.0;
    const float *masterCurveLut = nullptr;
    std::size_t masterCurveSize = 0;
};

double Clamp(double value, double minimum, double maximum)
{
    return std::max(minimum, std::min(maximum, value));
}

double SrgbToLinear(double encoded)
{
    encoded = Clamp(encoded, 0.0, 1.0);
    return encoded <= 0.04045 ? encoded / 12.92 :
        std::pow((encoded + 0.055) / 1.055, 2.4);
}

double LinearToSrgb(double linear)
{
    linear = std::max(0.0, linear);
    return linear <= 0.0031308 ? Clamp(linear * 12.92, 0.0, 1.0) :
        Clamp(1.055 * std::pow(linear, 1.0 / 2.4) - 0.055, 0.0, 1.0);
}

double Sample(const std::array<float, kEncodeLutSize> &lut, double value)
{
    const double position = Clamp(value, 0.0, 1.0) * static_cast<double>(lut.size() - 1);
    const auto left = static_cast<std::size_t>(position);
    const auto right = std::min(lut.size() - 1, left + 1);
    const double mix = position - static_cast<double>(left);
    return static_cast<double>(lut[left]) +
        (static_cast<double>(lut[right]) - static_cast<double>(lut[left])) * mix;
}

bool ReadNamedDouble(napi_env env, napi_value object, const char *name, double &result)
{
    napi_value value;
    return napi_get_named_property(env, object, name, &value) == napi_ok &&
        napi_get_value_double(env, value, &result) == napi_ok && std::isfinite(result);
}

napi_value Throw(napi_env env, const std::string &message)
{
    napi_throw_error(env, "ADJUSTMENT_INVALID_ARGUMENT", message.c_str());
    return nullptr;
}

bool ReadOptions(napi_env env, napi_value value, BasicAdjustmentOptions &options)
{
    bool hasVersion = false;
    bool hasDehaze = false;
    if (napi_has_named_property(env, value, "toneModelVersion", &hasVersion) != napi_ok ||
        (hasVersion && (!ReadNamedDouble(env, value, "toneModelVersion", options.toneModelVersion) ||
            (options.toneModelVersion != 1.0 && options.toneModelVersion != 2.0))) ||
        napi_has_named_property(env, value, "dehaze", &hasDehaze) != napi_ok ||
        (hasDehaze && !ReadNamedDouble(env, value, "dehaze", options.dehaze))) return false;
    bool hasCurve = false;
    if (napi_has_named_property(env, value, "masterCurveLut", &hasCurve) != napi_ok) return false;
    if (hasCurve) {
        napi_value buffer;
        void *data = nullptr;
        std::size_t bytes = 0;
        if (options.toneModelVersion != 2.0 ||
            napi_get_named_property(env, value, "masterCurveLut", &buffer) != napi_ok ||
            napi_get_arraybuffer_info(env, buffer, &data, &bytes) != napi_ok || data == nullptr ||
            bytes % sizeof(float) != 0 || bytes < 2 * sizeof(float) || bytes > 65536 * sizeof(float)) return false;
        options.masterCurveLut = static_cast<const float *>(data);
        options.masterCurveSize = bytes / sizeof(float);
        if (!lumen::photographic::ValidateMasterCurve(options.masterCurveLut, options.masterCurveSize)) return false;
    }
    return ReadNamedDouble(env, value, "exposure", options.exposure) &&
        ReadNamedDouble(env, value, "brightness", options.brightness) &&
        ReadNamedDouble(env, value, "contrast", options.contrast) &&
        ReadNamedDouble(env, value, "highlights", options.highlights) &&
        ReadNamedDouble(env, value, "shadows", options.shadows) &&
        ReadNamedDouble(env, value, "whites", options.whites) &&
        ReadNamedDouble(env, value, "blacks", options.blacks) &&
        ReadNamedDouble(env, value, "temperature", options.temperature) &&
        ReadNamedDouble(env, value, "tint", options.tint) &&
        ReadNamedDouble(env, value, "vibrance", options.vibrance) &&
        ReadNamedDouble(env, value, "saturation", options.saturation);
}

// 句柄只能在创建它的 ArkTS 环境使用；不能通过可伪造的数字指针操作其他对象。
constexpr napi_type_tag kSpatialHandleTag = {0xa1c43d8f291047b2ULL, 0x83b7e563c992d104ULL};

struct SpatialHandle {
    napi_env env;
    napi_ref bufferReference = nullptr;
    void *buffer = nullptr;
    std::size_t byteLength = 0;
    std::unique_ptr<lumen::spatial::Processor> processor;

    explicit SpatialHandle(napi_env environment) : env(environment) {}

    void Dispose()
    {
        processor.reset();
        if (bufferReference != nullptr) {
            napi_delete_reference(env, bufferReference);
            bufferReference = nullptr;
        }
    }

    ~SpatialHandle() { Dispose(); }
};

void FinalizeSpatial(napi_env, void *data, void *)
{
    // 显式 finally 释放后，析构仍然安全；异常中断/GC 是第二道保险。
    delete static_cast<SpatialHandle *>(data);
}

bool ReadInteger(napi_env env, napi_value value, int minimum, int maximum, int &result)
{
    double number = 0;
    if (napi_get_value_double(env, value, &number) != napi_ok || !std::isfinite(number) ||
        number < minimum || number > maximum || std::floor(number) != number) return false;
    result = static_cast<int>(number);
    return true;
}

bool ReadSpatialControl(napi_env env, napi_value object, const char *name, double &result)
{
    napi_value value;
    // 与纯 TS 核一致：控制量 NaN/Infinity 归零；尺寸、版本和尺度仍严格拒绝。
    return napi_get_named_property(env, object, name, &value) == napi_ok &&
        napi_get_value_double(env, value, &result) == napi_ok;
}

SpatialHandle *UnwrapSpatial(napi_env env, napi_value value)
{
    napi_valuetype type = napi_undefined;
    bool tagged = false;
    void *data = nullptr;
    if (napi_typeof(env, value, &type) != napi_ok || type != napi_object ||
        napi_check_object_type_tag(env, value, &kSpatialHandleTag, &tagged) != napi_ok || !tagged ||
        napi_unwrap(env, value, &data) != napi_ok || data == nullptr) return nullptr;
    return static_cast<SpatialHandle *>(data);
}

napi_value CreateSpatialRgba(napi_env env, napi_callback_info info)
{
    std::size_t argc = 4;
    napi_value args[4];
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc != 4) {
        return Throw(env, "createSpatialRgba 需要像素、宽度、高度和参数");
    }
    void *data = nullptr;
    std::size_t bytes = 0;
    int width = 0;
    int height = 0;
    double version = 0;
    double pixelScale = 0;
    lumen::spatial::Input input;
    if (napi_get_arraybuffer_info(env, args[0], &data, &bytes) != napi_ok || data == nullptr ||
        !ReadInteger(env, args[1], 1, 32768, width) || !ReadInteger(env, args[2], 1, 32768, height) ||
        !ReadNamedDouble(env, args[3], "spatialModelVersion", version) || version != 2 ||
        !ReadNamedDouble(env, args[3], "pixelScale", pixelScale) ||
        !ReadSpatialControl(env, args[3], "texture", input.texture) ||
        !ReadSpatialControl(env, args[3], "clarity", input.clarity) ||
        !ReadSpatialControl(env, args[3], "sharpening", input.sharpening) ||
        !ReadSpatialControl(env, args[3], "noiseReduction", input.noiseReduction)) {
        return Throw(env, "createSpatialRgba 参数无效，仅接受显式空间算法版本 2");
    }
    try {
        auto handle = std::make_unique<SpatialHandle>(env);
        if (napi_create_reference(env, args[0], 1, &handle->bufferReference) != napi_ok) {
            return Throw(env, "空间滤镜无法持有像素缓冲区");
        }
        handle->buffer = data;
        handle->byteLength = bytes;
        handle->processor = std::make_unique<lumen::spatial::Processor>(
            static_cast<uint8_t *>(data), bytes, width, height, input, pixelScale);
        // HarmonyOS 的 external-memory 调整接口不是公开可链接符号；不能因 Node 支持就调用。
        // Processor 自身约束工作集，ArkTS finally 立即释放；强引用和 finalizer 负责生命周期兜底。
        napi_value result;
        if (napi_create_object(env, &result) != napi_ok ||
            napi_type_tag_object(env, result, &kSpatialHandleTag) != napi_ok ||
            napi_wrap(env, result, handle.get(), FinalizeSpatial, nullptr, nullptr) != napi_ok) {
            return Throw(env, "空间滤镜无法创建原生句柄");
        }
        handle.release();
        return result;
    } catch (const std::exception &error) {
        return Throw(env, std::string("空间滤镜创建失败：") + error.what());
    }
}

napi_value RenderSpatialRows(napi_env env, napi_callback_info info)
{
    std::size_t argc = 2;
    napi_value args[2];
    int rows = 0;
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc != 2 ||
        !ReadInteger(env, args[1], 1, 32768, rows)) return Throw(env, "空间滤镜行批参数无效");
    auto *handle = UnwrapSpatial(env, args[0]);
    if (handle == nullptr || !handle->processor) return Throw(env, "空间滤镜句柄无效或已释放");
    napi_value buffer;
    void *data = nullptr;
    std::size_t bytes = 0;
    // 强引用不能阻止外部主动 transfer/detach；每批重新校验，不能使用悬空像素指针。
    if (napi_get_reference_value(env, handle->bufferReference, &buffer) != napi_ok ||
        napi_get_arraybuffer_info(env, buffer, &data, &bytes) != napi_ok ||
        data != handle->buffer || bytes != handle->byteLength) {
        return Throw(env, "空间滤镜像素缓冲区已分离或替换");
    }
    try {
        napi_value result;
        napi_get_boolean(env, handle->processor->RenderNextRows(rows), &result);
        return result;
    } catch (const std::exception &error) {
        return Throw(env, std::string("空间滤镜执行失败：") + error.what());
    }
}

napi_value DisposeSpatialRgba(napi_env env, napi_callback_info info)
{
    std::size_t argc = 1;
    napi_value args[1];
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc != 1) {
        return Throw(env, "空间滤镜释放参数无效");
    }
    auto *handle = UnwrapSpatial(env, args[0]);
    if (handle == nullptr) return Throw(env, "空间滤镜句柄无效");
    handle->Dispose();
    napi_value result;
    napi_get_undefined(env, &result);
    return result;
}

napi_value ApplyBasicRgba(napi_env env, napi_callback_info info)
{
    std::size_t argc = 5;
    napi_value args[5];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc != 5) return Throw(env, "applyBasicRgba 需要像素、宽度、高度、参数和直方图缓冲区");

    void *rawData = nullptr;
    std::size_t byteLength = 0;
    void *histogramRawData = nullptr;
    std::size_t histogramByteLength = 0;
    uint32_t width = 0;
    uint32_t height = 0;
    BasicAdjustmentOptions options;
    if (napi_get_arraybuffer_info(env, args[0], &rawData, &byteLength) != napi_ok || rawData == nullptr ||
        napi_get_value_uint32(env, args[1], &width) != napi_ok ||
        napi_get_value_uint32(env, args[2], &height) != napi_ok || !ReadOptions(env, args[3], options) ||
        napi_get_arraybuffer_info(env, args[4], &histogramRawData, &histogramByteLength) != napi_ok ||
        histogramRawData == nullptr || histogramByteLength != kHistogramValueCount * sizeof(double) ||
        width == 0 || height == 0 || byteLength != static_cast<std::size_t>(width) * height * 4) {
        return Throw(env, "applyBasicRgba 参数或像素尺寸无效");
    }

    std::array<float, kDecodeLutSize> decodeLut{};
    for (std::size_t index = 0; index < decodeLut.size(); ++index) {
        decodeLut[index] = static_cast<float>(SrgbToLinear(static_cast<double>(index) / 255.0));
    }
    std::array<float, kEncodeLutSize> encodeLut{};
    for (std::size_t index = 0; index < encodeLut.size(); ++index) {
        encodeLut[index] = static_cast<float>(LinearToSrgb(
            static_cast<double>(index) / static_cast<double>(encodeLut.size() - 1)));
    }

    const double exposureGain = std::pow(2.0, Clamp(options.exposure, -5.0, 5.0));
    const double brightnessGain = std::max(0.0, 1.0 + Clamp(options.brightness, -100.0, 100.0) / 100.0);
    const double contrastGain = std::pow(2.0, Clamp(options.contrast, -100.0, 100.0) / 100.0);
    const double saturationGain = std::max(0.0, 1.0 + Clamp(options.saturation, -100.0, 100.0) / 100.0);
    const double temperature = Clamp(options.temperature, -100.0, 100.0) / 100.0;
    const double tint = Clamp(options.tint, -100.0, 100.0) / 100.0;
    const double highlights = Clamp(options.highlights, -100.0, 100.0) / 100.0;
    const double shadows = Clamp(options.shadows, -100.0, 100.0) / 100.0;
    const double whites = Clamp(options.whites, -100.0, 100.0) / 100.0;
    const double blacks = Clamp(options.blacks, -100.0, 100.0) / 100.0;
    const double vibrance = Clamp(options.vibrance, -100.0, 100.0) / 100.0;
    const double redWhiteBalance = std::max(0.55, 1.0 + temperature * 0.22 + tint * 0.07);
    const double greenWhiteBalance = std::max(0.55, 1.0 - tint * 0.14);
    const double blueWhiteBalance = std::max(0.55, 1.0 - temperature * 0.22 + tint * 0.07);
    const bool photographicTone = options.toneModelVersion == 2.0;
    lumen::photographic::Kernel photographicKernel;
    if (photographicTone) {
        lumen::photographic::Input input;
        input.exposure = options.exposure;
        input.brightness = options.brightness;
        input.contrast = options.contrast;
        input.highlights = options.highlights;
        input.shadows = options.shadows;
        input.whites = options.whites;
        input.blacks = options.blacks;
        input.temperature = options.temperature;
        input.tint = options.tint;
        input.vibrance = options.vibrance;
        input.saturation = options.saturation;
        input.dehaze = options.dehaze;
        photographicKernel = lumen::photographic::CreateKernel(input);
    }
    auto *pixels = static_cast<uint8_t *>(rawData);
    auto *histogram = static_cast<double *>(histogramRawData);
    std::array<uint64_t, kHistogramBinCount> luminanceCounts{};
    std::array<uint64_t, kHistogramBinCount> redCounts{};
    std::array<uint64_t, kHistogramBinCount> greenCounts{};
    std::array<uint64_t, kHistogramBinCount> blueCounts{};
    uint64_t samples = 0;
    uint64_t shadowsClipped = 0;
    uint64_t highlightsClipped = 0;
    uint64_t redTotal = 0;
    uint64_t greenTotal = 0;
    uint64_t blueTotal = 0;
    const std::size_t pixelCount = static_cast<std::size_t>(width) * height;

    for (std::size_t pixel = 0; pixel < pixelCount; ++pixel) {
        const std::size_t offset = pixel * 4;
        double red;
        double green;
        double blue;
        if (photographicTone) {
            std::array<double, 3> result;
            lumen::photographic::Apply(decodeLut[pixels[offset]], decodeLut[pixels[offset + 1]],
                decodeLut[pixels[offset + 2]], photographicKernel, result);
            if (options.masterCurveLut != nullptr) {
                lumen::photographic::ApplyMasterCurve(result, encodeLut.data(), encodeLut.size(),
                    options.masterCurveLut, options.masterCurveSize);
            }
            red = Sample(encodeLut, result[0]);
            green = Sample(encodeLut, result[1]);
            blue = Sample(encodeLut, result[2]);
        } else {
            // Version 1 stays byte-compatible with existing saved recipes.
            red = decodeLut[pixels[offset]] * redWhiteBalance * exposureGain * brightnessGain;
            green = decodeLut[pixels[offset + 1]] * greenWhiteBalance * exposureGain * brightnessGain;
            blue = decodeLut[pixels[offset + 2]] * blueWhiteBalance * exposureGain * brightnessGain;
            double luminance = Clamp(red * 0.2126 + green * 0.7152 + blue * 0.0722, 0.0, 1.0);
            const double inverse = 1.0 - luminance;
            const double shadowMask = inverse * inverse;
            const double highlightMask = luminance * luminance;
            const double toneShift = shadows * 0.38 * shadowMask + highlights * 0.34 * highlightMask +
                blacks * 0.28 * inverse * shadowMask + whites * 0.28 * luminance * highlightMask;
            red = (red + toneShift - 0.5) * contrastGain + 0.5;
            green = (green + toneShift - 0.5) * contrastGain + 0.5;
            blue = (blue + toneShift - 0.5) * contrastGain + 0.5;
            luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722;
            const double maximum = std::max(red, std::max(green, blue));
            const double minimum = std::min(red, std::min(green, blue));
            const double currentSaturation = maximum <= 0.0001 ? 0.0 :
                Clamp((maximum - minimum) / maximum, 0.0, 1.0);
            const double vibranceWeight = 0.25 + (1.0 - currentSaturation) * 0.75;
            const double colorGain = std::max(0.0, saturationGain *
                std::max(0.0, 1.0 + vibrance * vibranceWeight * 0.9));
            red = Sample(encodeLut, luminance + (red - luminance) * colorGain);
            green = Sample(encodeLut, luminance + (green - luminance) * colorGain);
            blue = Sample(encodeLut, luminance + (blue - luminance) * colorGain);
        }
        const auto outputRed = static_cast<uint8_t>(Clamp(red * 255.0 + 0.5, 0.0, 255.0));
        const auto outputGreen = static_cast<uint8_t>(Clamp(green * 255.0 + 0.5, 0.0, 255.0));
        const auto outputBlue = static_cast<uint8_t>(Clamp(blue * 255.0 + 0.5, 0.0, 255.0));
        pixels[offset] = outputRed;
        pixels[offset + 1] = outputGreen;
        pixels[offset + 2] = outputBlue;
        if (pixels[offset + 3] != 0) {
            const auto outputLuminance = static_cast<uint8_t>(Clamp(
                outputRed * 0.2126 + outputGreen * 0.7152 + outputBlue * 0.0722 + 0.5, 0.0, 255.0));
            luminanceCounts[std::min(kHistogramBinCount - 1,
                static_cast<std::size_t>(outputLuminance) * kHistogramBinCount / 256)]++;
            redCounts[static_cast<std::size_t>(outputRed) * kHistogramBinCount / 256]++;
            greenCounts[static_cast<std::size_t>(outputGreen) * kHistogramBinCount / 256]++;
            blueCounts[static_cast<std::size_t>(outputBlue) * kHistogramBinCount / 256]++;
            redTotal += outputRed;
            greenTotal += outputGreen;
            blueTotal += outputBlue;
            samples++;
            if (outputRed <= 4 && outputGreen <= 4 && outputBlue <= 4) shadowsClipped++;
            if (outputRed >= 251 || outputGreen >= 251 || outputBlue >= 251) highlightsClipped++;
        }
    }

    const auto writeNormalized = [histogram](const std::array<uint64_t, kHistogramBinCount> &counts,
                                              std::size_t offset) {
        const uint64_t peak = *std::max_element(counts.begin(), counts.end());
        for (std::size_t index = 0; index < counts.size(); ++index) {
            histogram[offset + index] = peak == 0 ? 0.0 :
                static_cast<double>(counts[index]) / static_cast<double>(peak);
        }
    };
    writeNormalized(luminanceCounts, 0);
    writeNormalized(redCounts, kHistogramBinCount);
    writeNormalized(greenCounts, kHistogramBinCount * 2);
    writeNormalized(blueCounts, kHistogramBinCount * 3);
    const std::size_t statisticsOffset = kHistogramBinCount * 4;
    histogram[statisticsOffset] = samples == 0 ? 0.0 :
        static_cast<double>(redTotal) / static_cast<double>(samples) / 255.0;
    histogram[statisticsOffset + 1] = samples == 0 ? 0.0 :
        static_cast<double>(greenTotal) / static_cast<double>(samples) / 255.0;
    histogram[statisticsOffset + 2] = samples == 0 ? 0.0 :
        static_cast<double>(blueTotal) / static_cast<double>(samples) / 255.0;
    histogram[statisticsOffset + 3] = samples == 0 ? 0.0 :
        static_cast<double>(shadowsClipped) / static_cast<double>(samples);
    histogram[statisticsOffset + 4] = samples == 0 ? 0.0 :
        static_cast<double>(highlightsClipped) / static_cast<double>(samples);

    napi_value result;
    napi_get_boolean(env, true, &result);
    return result;
}

napi_value ApplyCubeLutRgba(napi_env env, napi_callback_info info)
{
    std::size_t argc = 8;
    napi_value args[8];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc != 8) return Throw(env, "applyCubeLutRgba 需要像素、尺寸、LUT、色域和强度");

    void *rawPixels = nullptr;
    std::size_t pixelBytes = 0;
    void *rawLut = nullptr;
    std::size_t lutBytes = 0;
    void *rawMinimum = nullptr;
    std::size_t minimumBytes = 0;
    void *rawMaximum = nullptr;
    std::size_t maximumBytes = 0;
    uint32_t width = 0;
    uint32_t height = 0;
    uint32_t size = 0;
    double strength = 0;
    if (napi_get_arraybuffer_info(env, args[0], &rawPixels, &pixelBytes) != napi_ok || rawPixels == nullptr ||
        napi_get_value_uint32(env, args[1], &width) != napi_ok ||
        napi_get_value_uint32(env, args[2], &height) != napi_ok ||
        napi_get_arraybuffer_info(env, args[3], &rawLut, &lutBytes) != napi_ok || rawLut == nullptr ||
        napi_get_value_uint32(env, args[4], &size) != napi_ok ||
        napi_get_arraybuffer_info(env, args[5], &rawMinimum, &minimumBytes) != napi_ok || rawMinimum == nullptr ||
        napi_get_arraybuffer_info(env, args[6], &rawMaximum, &maximumBytes) != napi_ok || rawMaximum == nullptr ||
        napi_get_value_double(env, args[7], &strength) != napi_ok ||
        width == 0 || height == 0 || size < 2 || size > 65 || !std::isfinite(strength) ||
        strength < 0 || strength > 1 ||
        pixelBytes != static_cast<std::size_t>(width) * height * 4 ||
        minimumBytes != 3 * sizeof(double) || maximumBytes != 3 * sizeof(double)) {
        return Throw(env, "applyCubeLutRgba 参数或像素尺寸无效");
    }
    const std::size_t sampleCount = static_cast<std::size_t>(size) * size * size * 3;
    if (lutBytes != sampleCount * sizeof(double)) {
        return Throw(env, "applyCubeLutRgba LUT 样本数量无效");
    }

    auto *pixels = static_cast<uint8_t *>(rawPixels);
    const auto *lut = static_cast<const double *>(rawLut);
    const auto *minimum = static_cast<const double *>(rawMinimum);
    const auto *maximum = static_cast<const double *>(rawMaximum);
    for (std::size_t channel = 0; channel < 3; ++channel) {
        if (!std::isfinite(minimum[channel]) || !std::isfinite(maximum[channel]) ||
            maximum[channel] <= minimum[channel]) {
            return Throw(env, "applyCubeLutRgba LUT 输入色域无效");
        }
    }
    for (std::size_t index = 0; index < sampleCount; ++index) {
        if (!std::isfinite(lut[index]) || std::abs(lut[index]) > 16) {
            return Throw(env, "applyCubeLutRgba LUT 包含无效样本");
        }
    }
    if (strength == 0) {
        napi_value result;
        napi_get_boolean(env, true, &result);
        return result;
    }

    const auto sample = [lut, size](uint32_t red, uint32_t green, uint32_t blue,
                                    std::size_t channel) -> double {
        const std::size_t index = ((static_cast<std::size_t>(blue) * size + green) * size + red) * 3 + channel;
        return lut[index];
    };
    const std::size_t pixelCount = static_cast<std::size_t>(width) * height;
    for (std::size_t pixel = 0; pixel < pixelCount; ++pixel) {
        const std::size_t offset = pixel * 4;
        const double input[3] = {
            static_cast<double>(pixels[offset]) / 255.0,
            static_cast<double>(pixels[offset + 1]) / 255.0,
            static_cast<double>(pixels[offset + 2]) / 255.0
        };
        double coordinate[3];
        uint32_t lower[3];
        uint32_t upper[3];
        double mix[3];
        for (std::size_t channel = 0; channel < 3; ++channel) {
            coordinate[channel] = Clamp((input[channel] - minimum[channel]) /
                (maximum[channel] - minimum[channel]), 0.0, 1.0) * static_cast<double>(size - 1);
            lower[channel] = static_cast<uint32_t>(std::floor(coordinate[channel]));
            upper[channel] = std::min(size - 1, lower[channel] + 1);
            mix[channel] = coordinate[channel] - static_cast<double>(lower[channel]);
        }
        for (std::size_t channel = 0; channel < 3; ++channel) {
            const double c000 = sample(lower[0], lower[1], lower[2], channel);
            const double c100 = sample(upper[0], lower[1], lower[2], channel);
            const double c010 = sample(lower[0], upper[1], lower[2], channel);
            const double c110 = sample(upper[0], upper[1], lower[2], channel);
            const double c001 = sample(lower[0], lower[1], upper[2], channel);
            const double c101 = sample(upper[0], lower[1], upper[2], channel);
            const double c011 = sample(lower[0], upper[1], upper[2], channel);
            const double c111 = sample(upper[0], upper[1], upper[2], channel);
            const double bottom0 = c000 + (c100 - c000) * mix[0];
            const double bottom1 = c010 + (c110 - c010) * mix[0];
            const double top0 = c001 + (c101 - c001) * mix[0];
            const double top1 = c011 + (c111 - c011) * mix[0];
            const double transformed = (bottom0 + (bottom1 - bottom0) * mix[1]) +
                ((top0 + (top1 - top0) * mix[1]) - (bottom0 + (bottom1 - bottom0) * mix[1])) * mix[2];
            const double source = static_cast<double>(pixels[offset + channel]);
            const double target = Clamp(transformed, 0.0, 1.0) * 255.0;
            pixels[offset + channel] = static_cast<uint8_t>(Clamp(
                std::floor(source + (target - source) * strength + 0.5), 0.0, 255.0));
        }
    }

    napi_value result;
    napi_get_boolean(env, true, &result);
    return result;
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor descriptors[] = {
        {"applyBasicRgba", nullptr, ApplyBasicRgba, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"applyCubeLutRgba", nullptr, ApplyCubeLutRgba, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"createSpatialRgba", nullptr, CreateSpatialRgba, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"renderSpatialRows", nullptr, RenderSpatialRows, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"disposeSpatialRgba", nullptr, DisposeSpatialRgba, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors);
    return exports;
}

} // namespace

static napi_module lumenAdjustmentModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "lumen_adjustment",
    .nm_priv = nullptr,
    .reserved = {nullptr, nullptr, nullptr, nullptr},
};

extern "C" __attribute__((constructor)) void RegisterLumenAdjustmentModule()
{
    napi_module_register(&lumenAdjustmentModule);
}
