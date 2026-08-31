#ifndef LUMEN_PHOTOGRAPHIC_TONE_MATH_H
#define LUMEN_PHOTOGRAPHIC_TONE_MATH_H

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <limits>

// Native port of PhotographicToneMath.ts. Host regression compiles THIS header
// and compares it against the production TypeScript kernel, not a test replica.
namespace lumen::photographic {

constexpr std::size_t kLutSize = 8193;
constexpr double kLogTwo = 0.6931471805599453;

struct Input {
    double exposure = 0;
    double brightness = 0;
    double contrast = 0;
    double highlights = 0;
    double shadows = 0;
    double whites = 0;
    double blacks = 0;
    double temperature = 0;
    double tint = 0;
    double vibrance = 0;
    double saturation = 0;
    double dehaze = 0;
};

struct Kernel {
    double redBalance = 1;
    double greenBalance = 1;
    double blueBalance = 1;
    double exposureGain = 1;
    double contrastSlope = 1;
    double brightnessShift = 0;
    double shadowShift = 0;
    double highlightShift = 0;
    double blackShift = 0;
    double whiteShift = 0;
    double shoulderKnee = 1;
    double saturationGain = 1;
    double vibrance = 0;
    double inputMaximum = 1;
    bool toneIdentity = true;
    bool neutral = true;
    std::array<double, kLutSize> luminanceLut{};
};

inline double Clamp(double value, double minimum, double maximum)
{
    return std::max(minimum, std::min(maximum, value));
}

inline double Control(double value, double limit = 100)
{
    return std::isfinite(value) ? Clamp(value, -limit, limit) : 0;
}

inline double Luminance(double red, double green, double blue)
{
    return red * 0.2126 + green * 0.7152 + blue * 0.0722;
}

inline double Sigmoid(double value)
{
    if (value < 0) {
        const double exponential = std::exp(value);
        return exponential / (1 + exponential);
    }
    return 1 / (1 + std::exp(-value));
}

inline double MapLuminance(double value, const Kernel &kernel)
{
    if (value <= 0) return 0;
    if (kernel.toneIdentity) return value;
    double exposed = value * kernel.exposureGain;
    if (exposed > kernel.shoulderKnee) {
        const double width = 1 - kernel.shoulderKnee;
        exposed = width > 0 ? kernel.shoulderKnee +
            width * (1 - std::exp(-(exposed - kernel.shoulderKnee) / width)) : std::min(exposed, 1.0);
    }
    if (exposed >= 1) return 1;
    const double pivot = std::log(0.18 / 0.82);
    double position = std::log(exposed / (1 - exposed));
    position = pivot + (position - pivot) * kernel.contrastSlope;
    position += kernel.brightnessShift;
    position += kernel.shadowShift * (1 - Sigmoid((position - pivot) / 1.25));
    position += kernel.highlightShift * Sigmoid((position - std::log(0.45 / 0.55)) / 1.25);
    position += kernel.blackShift * (1 - Sigmoid((position - std::log(0.035 / 0.965)) / 0.85));
    position += kernel.whiteShift * Sigmoid((position - std::log(0.8 / 0.2)) / 0.85);
    return Sigmoid(position);
}

inline Kernel CreateKernel(const Input &input)
{
    const double temperature = Control(input.temperature) / 100;
    const double tint = Control(input.tint) / 100;
    const double red = std::pow(2, temperature * 0.3 + tint * 0.08);
    const double green = std::pow(2, -tint * 0.16);
    const double blue = std::pow(2, -temperature * 0.3 + tint * 0.08);
    const double balanceY = Luminance(red, green, blue);
    const double contrast = Control(input.contrast);
    const double dehaze = Control(input.dehaze);
    const double brightness = Control(input.brightness);
    const double shadows = Control(input.shadows);
    const double highlights = Control(input.highlights);
    const double blacks = Control(input.blacks);
    const double whites = Control(input.whites);
    const double saturation = Control(input.saturation);
    const double vibrance = Control(input.vibrance);
    Kernel kernel;
    kernel.redBalance = red / balanceY;
    kernel.greenBalance = green / balanceY;
    kernel.blueBalance = blue / balanceY;
    kernel.exposureGain = std::pow(2, Control(input.exposure, 5));
    kernel.contrastSlope = std::pow(2, contrast / 100 + dehaze / 200);
    kernel.brightnessShift = brightness / 100 * kLogTwo;
    kernel.shadowShift = shadows / 100 * 2 * kLogTwo;
    kernel.highlightShift = highlights / 100 * 2 * kLogTwo;
    kernel.blackShift = blacks / 100 * 2 * kLogTwo;
    kernel.whiteShift = whites / 100 * 2 * kLogTwo;
    // White balance is normalized to neutral luminance; its channel peaks are
    // handled by chroma compression, not a discontinuously activated Y shoulder.
    const double peakGain = std::max(1.0, kernel.exposureGain);
    kernel.shoulderKnee = 1 - 0.2 * (1 - 1 / peakGain);
    kernel.saturationGain = 1 + saturation / 100;
    kernel.vibrance = vibrance / 100;
    // The normalized balance maps source RGB in [0,1] to Y in [0,1]. A final
    // node at EXACTLY 1 avoids interpolating across the fixed-white endpoint.
    kernel.inputMaximum = 1;
    kernel.toneIdentity = kernel.exposureGain == 1 && contrast == 0 && dehaze == 0 && brightness == 0 &&
        shadows == 0 && highlights == 0 && blacks == 0 && whites == 0;
    kernel.neutral = kernel.toneIdentity && temperature == 0 && tint == 0 && saturation == 0 && vibrance == 0;
    for (std::size_t index = 0; index < kLutSize; ++index) {
        const double unit = static_cast<double>(index) / (kLutSize - 1);
        kernel.luminanceLut[index] = MapLuminance(unit * unit * kernel.inputMaximum, kernel);
    }
    return kernel;
}

inline double SampleLuminance(double value, const Kernel &kernel)
{
    if (kernel.toneIdentity) return value;
    if (value <= 0) return 0;
    if (value >= kernel.inputMaximum) return MapLuminance(value, kernel);
    const double coordinate = std::sqrt(value / kernel.inputMaximum) * (kLutSize - 1);
    const auto left = static_cast<std::size_t>(std::floor(coordinate));
    const auto right = left + 1;
    const double leftUnit = static_cast<double>(left) / (kLutSize - 1);
    const double rightUnit = static_cast<double>(right) / (kLutSize - 1);
    const double leftY = leftUnit * leftUnit * kernel.inputMaximum;
    const double rightY = rightUnit * rightUnit * kernel.inputMaximum;
    const double mix = (value - leftY) / (rightY - leftY);
    return kernel.luminanceLut[left] + (kernel.luminanceLut[right] - kernel.luminanceLut[left]) * mix;
}

inline void CompressChroma(double red, double green, double blue, double target, double softness,
    std::array<double, 3> &result)
{
    const double redDifference = red - target;
    const double greenDifference = green - target;
    const double blueDifference = blue - target;
    const double maximum = std::max(redDifference, std::max(greenDifference, blueDifference));
    const double minimum = std::min(redDifference, std::min(greenDifference, blueDifference));
    double limit = std::numeric_limits<double>::infinity();
    if (maximum > 0) limit = (1 - target) / maximum;
    if (minimum < 0) limit = std::min(limit, -target / minimum);
    double scale = 1;
    if (limit <= 0) scale = 0;
    else if (std::isfinite(limit)) {
        const double knee = limit * (1 - softness);
        if (scale > knee) {
            const double width = limit - knee;
            scale = width > 1e-15 ? knee + width * (1 - std::exp(-(scale - knee) / width)) :
                std::min(scale, limit);
        }
    }
    result[0] = target + redDifference * scale;
    result[1] = target + greenDifference * scale;
    result[2] = target + blueDifference * scale;
}

inline void RemapLuminance(double red, double green, double blue, double targetY, std::array<double, 3> &result)
{
    const double sourceY = Luminance(red, green, blue);
    const double target = std::isfinite(targetY) ? Clamp(targetY, 0, 1) : 0;
    if (!(sourceY > 0)) {
        result.fill(target);
        return;
    }
    const double gain = target / sourceY;
    const double softness = 0.18 * std::abs(target - sourceY) / (std::max(target, sourceY) + 0.02);
    CompressChroma(red * gain, green * gain, blue * gain, target, softness, result);
}

inline bool ValidateMasterCurve(const float *curve, std::size_t size)
{
    if (curve == nullptr || size < 2 || size > 65536 || curve[0] != 0 || curve[size - 1] != 1) return false;
    for (std::size_t index = 0; index < size; ++index) {
        if (!std::isfinite(curve[index]) || curve[index] < 0 || curve[index] > 1 ||
            (index > 0 && curve[index] < curve[index - 1])) return false;
    }
    return true;
}

inline double SampleFloatLut(const float *lut, std::size_t size, double value)
{
    const double position = Clamp(value, 0, 1) * static_cast<double>(size - 1);
    const auto left = static_cast<std::size_t>(position);
    const auto right = std::min(size - 1, left + 1);
    const double mix = position - static_cast<double>(left);
    return static_cast<double>(lut[left]) + (static_cast<double>(lut[right]) - lut[left]) * mix;
}

// PCHIP is built ONCE by the shared TypeScript implementation. Native consumes
// its validated Float32 table; it never implements a second curve interpolator.
inline void ApplyMasterCurve(std::array<double, 3> &rgb, const float *encodeLut, std::size_t encodeSize,
    const float *curve, std::size_t curveSize)
{
    const double encodedY = SampleFloatLut(encodeLut, encodeSize, Luminance(rgb[0], rgb[1], rgb[2]));
    const double mappedY = SampleFloatLut(curve, curveSize, encodedY);
    const double targetY = mappedY <= 0.04045 ? mappedY / 12.92 : std::pow((mappedY + 0.055) / 1.055, 2.4);
    RemapLuminance(rgb[0], rgb[1], rgb[2], targetY, rgb);
}

// Per-pixel path has no allocation. Its output remains linear sRGB until the
// caller's shared sRGB encoding LUT and one final RGBA8888 quantization.
inline void Apply(double red, double green, double blue, const Kernel &kernel, std::array<double, 3> &result)
{
    if (kernel.neutral) {
        result = {red, green, blue};
        return;
    }
    red *= kernel.redBalance;
    green *= kernel.greenBalance;
    blue *= kernel.blueBalance;
    const double sourceY = Luminance(red, green, blue);
    const double target = SampleLuminance(sourceY, kernel);
    RemapLuminance(red, green, blue, target, result);
    if (kernel.saturationGain == 1 && kernel.vibrance == 0) return;
    const double maximum = std::max(result[0], std::max(result[1], result[2]));
    const double minimum = std::min(result[0], std::min(result[1], result[2]));
    const double saturation = maximum > 0 ? Clamp((maximum - minimum) / maximum, 0, 1) : 0;
    const double vibranceGain = std::max(0.0, 1 + kernel.vibrance * (1 - saturation) * 0.75);
    const double colorGain = kernel.saturationGain * vibranceGain;
    const double finalY = Clamp(target, 0, 1);
    const double softness = 0.18 * std::min(1.0, std::abs(colorGain - 1));
    CompressChroma(finalY + (result[0] - finalY) * colorGain, finalY + (result[1] - finalY) * colorGain,
        finalY + (result[2] - finalY) * colorGain, finalY, softness, result);
}

} // namespace lumen::photographic

#endif
