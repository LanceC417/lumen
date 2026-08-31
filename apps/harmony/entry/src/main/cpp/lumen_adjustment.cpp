#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <string>

#include "napi/native_api.h"
#include "photographic_tone_math.h"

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

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor descriptors[] = {
        {"applyBasicRgba", nullptr, ApplyBasicRgba, nullptr, nullptr, nullptr, napi_default, nullptr},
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
