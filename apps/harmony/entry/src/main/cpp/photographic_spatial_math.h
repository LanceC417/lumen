#ifndef LUMEN_PHOTOGRAPHIC_SPATIAL_MATH_H
#define LUMEN_PHOTOGRAPHIC_SPATIAL_MATH_H

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <stdexcept>
#include <vector>

#include "photographic_tone_math.h"

// PhotographicSpatialMath.ts 的原创等价实现，不引入第三方空间滤镜代码。
// double 累加、Float32 行缓存与 LUT 的舍入位置均与 TS 相同，供主机编译逐像素对照。
namespace lumen::spatial {

constexpr double kEpsilon = 0.0000001;
constexpr std::size_t kEncodeSize = 4096;

struct Input {
    double texture = 0;
    double clarity = 0;
    double sharpening = 0;
    double noiseReduction = 0;
};

inline double Clamp(double value, double minimum, double maximum)
{
    return std::max(minimum, std::min(maximum, value));
}

inline double Control(double value, double minimum = -100)
{
    return std::isfinite(value) ? Clamp(value, minimum, 100) / 100 : 0;
}

inline double Decode(double value)
{
    value = Clamp(value, 0, 1);
    return value <= 0.04045 ? value / 12.92 : std::pow((value + 0.055) / 1.055, 2.4);
}

inline double Encode(double value)
{
    value = std::max(0.0, value);
    return value <= 0.0031308 ? Clamp(value * 12.92, 0, 1) :
        Clamp(1.055 * std::pow(value, 1 / 2.4) - 0.055, 0, 1);
}

/** 离散二阶矩校准，防止缩略预览的小 sigma 退化成只取中心的恒等核。 */
inline std::vector<double> GaussianWeights(double sigma)
{
    if (!std::isfinite(sigma) || sigma <= 0 || sigma > 80) {
        throw std::invalid_argument("空间滤镜的高斯尺度无效");
    }
    const double support = std::max(2.5, sigma * 3);
    const int radius = static_cast<int>(std::ceil(support));
    double low = 0;
    double high = sigma * 4 + 1;
    const double target = sigma * sigma;
    for (int iteration = 0; iteration < 32; ++iteration) {
        const double candidate = (low + high) / 2;
        const double tail = std::exp(-support * support / (2 * candidate * candidate));
        double total = 1 - tail;
        double moment = 0;
        for (int distance = 1; distance <= radius; ++distance) {
            const double weight = std::max(0.0, std::exp(-distance * distance / (2 * candidate * candidate)) - tail);
            total += 2 * weight;
            moment += 2 * weight * distance * distance;
        }
        if (moment / total > target) high = candidate;
        else low = candidate;
    }
    const double effective = (low + high) / 2;
    const double tail = std::exp(-support * support / (2 * effective * effective));
    std::vector<double> weights(static_cast<std::size_t>(radius) + 1);
    for (int distance = 0; distance <= radius; ++distance) {
        weights[distance] = std::max(0.0, std::exp(-distance * distance / (2 * effective * effective)) - tail);
    }
    return weights;
}

/**
 * 有界行缓冲原位处理 straight-alpha sRGB RGBA8；读齐邻域后才允许覆盖输出行。
 * 不按整张图克隆浮点 RGB，不在像素循环分配内存。宿主在行批之间检查取消。
 */
class Processor {
public:
    Processor(uint8_t *pixels, std::size_t byteLength, int width, int height, const Input &input,
        double pixelScale = 1)
        : pixels_(pixels), width_(width), height_(height), pixelScale_(pixelScale),
          texture_(Control(input.texture)), clarity_(Control(input.clarity)),
          sharpening_(Control(input.sharpening, 0)), noise_(Control(input.noiseReduction, 0))
    {
        if (pixels == nullptr || width < 1 || height < 1 || width > 32768 || height > 32768 ||
            static_cast<uint64_t>(width) * height > 100000000 ||
            byteLength != static_cast<std::size_t>(width) * height * 4) {
            throw std::invalid_argument("空间滤镜需要有界、完整的 RGBA8888 栅格");
        }
        if (!std::isfinite(pixelScale) || pixelScale <= 0 || pixelScale > 32) {
            throw std::invalid_argument("空间滤镜的参考像素倍率无效");
        }
        for (std::size_t index = 0; index < decode_.size(); ++index) {
            decode_[index] = static_cast<float>(Decode(static_cast<double>(index) / 255));
        }
        for (std::size_t index = 0; index < encode_.size(); ++index) {
            encode_[index] = static_cast<float>(Encode(static_cast<double>(index) / (encode_.size() - 1)));
        }
        const double sigma = 0.025 + noise_ * 0.12;
        for (std::size_t index = 0; index < rangeWeights_.size(); ++index) {
            rangeWeights_[index] = static_cast<float>(std::exp(-static_cast<double>(index) / 4096 * 3 /
                (2 * sigma * sigma)));
        }
        if (noise_ != 0) {
            // RGBA8 的平方颜色距离只有 3*255²+1 种。提前展开原来的 4097 项插值表，
            // 热循环免除三次除法和一次插值；仍是同一范围核，不截断小权重或近似降采样。
            rangeByDistance_.resize(3 * 255 * 255 + 1);
            for (std::size_t distance = 0; distance < rangeByDistance_.size(); ++distance) {
                const double position = static_cast<double>(distance) / (3 * 255 * 255) * 4096;
                const auto index = static_cast<std::size_t>(std::floor(position));
                rangeByDistance_[distance] = static_cast<double>(rangeWeights_[index]) +
                    (static_cast<double>(rangeWeights_[std::min(index + 1, std::size_t{4096})]) - rangeWeights_[index]) *
                    (position - static_cast<double>(index));
            }
        }
        constexpr std::array<double, 3> sigmas = {0.65, 1.2, 2.4};
        for (std::size_t scale = 0; scale < sigmas.size(); ++scale) {
            weights_[scale] = GaussianWeights(sigmas[scale] * pixelScale);
            radii_[scale] = static_cast<int>(weights_[scale].size()) - 1;
        }
        radius_ = radii_[2];
        // 矮图没有更多源行，不应为不可到达的 halo 预留整圈（超宽一行图尤其明显）。
        ringSize_ = std::min(height_, radius_ * 2 + 1);
        noiseWeights_ = GaussianWeights(0.8 * pixelScale);
        noiseRadius_ = static_cast<int>(noiseWeights_.size()) - 1;
        const std::size_t ringPixels = static_cast<std::size_t>(ringSize_) * width;
        constexpr std::size_t maximumWorkspace = 128 * 1024 * 1024;
        const std::size_t fixedBytes = sizeof(decode_) + sizeof(encode_) + sizeof(rangeWeights_) +
            rangeByDistance_.size() * sizeof(double) +
            (weights_[0].size() + weights_[1].size() + weights_[2].size() + noiseWeights_.size()) * sizeof(double);
        if (fixedBytes >= maximumWorkspace || ringPixels > (maximumWorkspace - fixedBytes) / 32) {
            throw std::invalid_argument("空间滤镜工作缓冲超过 128 MiB 安全预算，请缩小输出尺寸后重试");
        }
        sourceRows_.resize(ringPixels * 4);
        lightRows_.resize(ringPixels);
        blurRows_.resize(ringPixels * 6);
    }

    Processor(const Processor &) = delete;
    Processor &operator=(const Processor &) = delete;

    bool RenderNextRows(int rowCount = 8)
    {
        if (rowCount < 1 || rowCount > 32768) throw std::invalid_argument("空间滤镜的批大小无效");
        if (texture_ == 0 && clarity_ == 0 && sharpening_ == 0 && noise_ == 0) {
            outputY_ = height_;
            return true;
        }
        const int end = std::min(height_, outputY_ + rowCount);
        for (; outputY_ < end; ++outputY_) {
            const int required = std::min(height_ - 1, outputY_ + radius_);
            while (loadedY_ <= required) LoadRow(loadedY_++);
            RenderRow(outputY_);
        }
        return outputY_ >= height_;
    }

    // 仅统计持久工作缓冲；调用方的像素 ArrayBuffer 不属于这里的额外内存。
    std::size_t BufferBytes() const
    {
        return sourceRows_.size() + (lightRows_.size() + blurRows_.size()) * sizeof(float) +
            rangeByDistance_.size() * sizeof(double);
    }

private:
    static double Luminance(double red, double green, double blue)
    {
        return red * 0.2126 + green * 0.7152 + blue * 0.0722;
    }

    static double SoftThreshold(double value, double threshold)
    {
        return value * std::abs(value) / (std::abs(value) + threshold);
    }

    uint8_t *SourceRow(int y) { return sourceRows_.data() + static_cast<std::size_t>(y % ringSize_) * width_ * 4; }
    float *LightRow(int y) { return lightRows_.data() + static_cast<std::size_t>(y % ringSize_) * width_; }
    float *BlurRow(int y) { return blurRows_.data() + static_cast<std::size_t>(y % ringSize_) * width_ * 6; }

    double SampleEncode(double value) const
    {
        return photographic::SampleFloatLut(encode_.data(), encode_.size(), value);
    }

    void LoadRow(int y)
    {
        auto *source = SourceRow(y);
        auto *light = LightRow(y);
        auto *blur = BlurRow(y);
        std::memcpy(source, pixels_ + static_cast<std::size_t>(y) * width_ * 4, static_cast<std::size_t>(width_) * 4);
        for (int x = 0; x < width_; ++x) {
            const int offset = x * 4;
            light[x] = static_cast<float>(SampleEncode(Luminance(
                decode_[source[offset]], decode_[source[offset + 1]], decode_[source[offset + 2]])));
        }
        for (int x = 0; x < width_; ++x) for (std::size_t scale = 0; scale < radii_.size(); ++scale) {
            double total = 0;
            double weight = 0;
            const int radius = radii_[scale];
            for (int dx = -radius; dx <= radius; ++dx) {
                const int sampleX = std::max(0, std::min(width_ - 1, x + dx));
                const double factor = weights_[scale][std::abs(dx)] * source[sampleX * 4 + 3] / 255;
                total += light[sampleX] * factor;
                weight += factor;
            }
            blur[x * 6 + scale * 2] = static_cast<float>(total);
            blur[x * 6 + scale * 2 + 1] = static_cast<float>(weight);
        }
    }

    void FilterBands(int x, int y, double fallback)
    {
        for (std::size_t scale = 0; scale < radii_.size(); ++scale) {
            double total = 0;
            double weight = 0;
            const int radius = radii_[scale];
            for (int dy = -radius; dy <= radius; ++dy) {
                const int sourceY = std::max(0, std::min(height_ - 1, y + dy));
                const auto *blur = BlurRow(sourceY);
                const double factor = weights_[scale][std::abs(dy)];
                total += blur[x * 6 + scale * 2] * factor;
                weight += blur[x * 6 + scale * 2 + 1] * factor;
            }
            filtered_[scale] = weight > kEpsilon ? total / weight : fallback;
        }
    }

    double SampleLight(double x, double y, double fallback)
    {
        const double boundedX = Clamp(x, 0, width_ - 1);
        const double boundedY = Clamp(y, 0, height_ - 1);
        const int left = static_cast<int>(std::floor(boundedX));
        const int top = static_cast<int>(std::floor(boundedY));
        double total = 0;
        double weight = 0;
        for (int iy = 0; iy < 2; ++iy) for (int ix = 0; ix < 2; ++ix) {
            const int sx = std::min(width_ - 1, left + ix);
            const int sy = std::min(height_ - 1, top + iy);
            const double spatial = (ix == 0 ? 1 - boundedX + left : boundedX - left) *
                (iy == 0 ? 1 - boundedY + top : boundedY - top);
            const double factor = spatial * SourceRow(sy)[sx * 4 + 3] / 255;
            total += LightRow(sy)[sx] * factor;
            weight += factor;
        }
        return weight > kEpsilon ? total / weight : fallback;
    }

    double ExtremumSupport(int x, int y, double center)
    {
        double support = 0;
        for (int axis = 0; axis < 2; ++axis) {
            const double dx = axis == 0 ? pixelScale_ : 0;
            const double dy = axis == 1 ? pixelScale_ : 0;
            const double left = SampleLight(x - dx, y - dy, center) - center;
            const double right = SampleLight(x + dx, y + dy, center) - center;
            if (left * right > 0) {
                support = std::max(support, std::min(std::abs(left), std::abs(right)) /
                    std::max(kEpsilon, std::max(std::abs(left), std::abs(right))));
            }
        }
        return support;
    }

    void RenderRow(int y)
    {
        const auto *row = SourceRow(y);
        const auto *light = LightRow(y);
        for (int x = 0; x < width_; ++x) {
            const int offset = x * 4;
            if (row[offset + 3] == 0) continue;
            const double sourceLight = light[x];
            double minimum = sourceLight;
            double maximum = sourceLight;
            for (int dy = -1; dy <= 1; ++dy) for (int dx = -1; dx <= 1; ++dx) {
                const double sample = SampleLight(x + dx * pixelScale_, y + dy * pixelScale_, sourceLight);
                minimum = std::min(minimum, sample);
                maximum = std::max(maximum, sample);
            }
            double totalWeight = 0;
            double redSum = 0;
            double greenSum = 0;
            double blueSum = 0;
            // TS 的 noise=0 邻域循环没有数值副作用，直接跳过，保留完全相同的输出。
            if (noise_ != 0) for (int dy = -noiseRadius_; dy <= noiseRadius_; ++dy) {
                const int sampleY = std::max(0, std::min(height_ - 1, y + dy));
                const auto *neighborRow = SourceRow(sampleY);
                for (int dx = -noiseRadius_; dx <= noiseRadius_; ++dx) {
                    const int sampleX = std::max(0, std::min(width_ - 1, x + dx));
                    const int neighbor = sampleX * 4;
                    const double alpha = static_cast<double>(neighborRow[neighbor + 3]) / 255;
                    if (alpha == 0) continue;
                    const double spatial = noiseWeights_[std::abs(dx)] * noiseWeights_[std::abs(dy)];
                    if (spatial == 0) continue;
                    const int dr = neighborRow[neighbor] - row[offset];
                    const int dg = neighborRow[neighbor + 1] - row[offset + 1];
                    const int db = neighborRow[neighbor + 2] - row[offset + 2];
                    const double range = rangeByDistance_[dr * dr + dg * dg + db * db];
                    const double weight = range * spatial * alpha;
                    totalWeight += weight;
                    redSum += decode_[neighborRow[neighbor]] * weight;
                    greenSum += decode_[neighborRow[neighbor + 1]] * weight;
                    blueSum += decode_[neighborRow[neighbor + 2]] * weight;
                }
            }
            const double mix = noise_ * 0.92;
            std::array<double, 3> rgb = {decode_[row[offset]], decode_[row[offset + 1]], decode_[row[offset + 2]]};
            if (totalWeight > kEpsilon) {
                rgb[0] += (redSum / totalWeight - rgb[0]) * mix;
                rgb[1] += (greenSum / totalWeight - rgb[1]) * mix;
                rgb[2] += (blueSum / totalWeight - rgb[2]) * mix;
            }
            if (texture_ != 0 || clarity_ != 0 || sharpening_ != 0) {
                FilterBands(x, y, sourceLight);
                const double threshold = 0.002 + noise_ * 0.018;
                const double fine = SoftThreshold(sourceLight - filtered_[0], threshold);
                const double texture = SoftThreshold(filtered_[0] - filtered_[1], threshold);
                const double clarity = SoftThreshold(filtered_[1] - filtered_[2], threshold);
                const double midtone = 4 * sourceLight * (1 - sourceLight);
                const double change = (fine * sharpening_ * 0.9 + texture * texture_ * 1.1 +
                    clarity * clarity_ * 1.2 * midtone) * (1 - noise_ * 0.8);
                const double baseY = Luminance(rgb[0], rgb[1], rgb[2]);
                const double baseLight = SampleEncode(baseY);
                const double allowance = (maximum - minimum) * 0.2 * ExtremumSupport(x, y, sourceLight) *
                    (1 - noise_ * 0.8);
                const double targetLight = Clamp(baseLight + change, std::max(0.0, minimum - allowance),
                    std::min(1.0, maximum + allowance));
                if (std::abs(targetLight - baseLight) > kEpsilon) {
                    photographic::RemapLuminance(rgb[0], rgb[1], rgb[2], Decode(targetLight), rgb);
                }
            }
            const std::size_t destination = (static_cast<std::size_t>(y) * width_ + x) * 4;
            for (std::size_t channel = 0; channel < rgb.size(); ++channel) {
                // 结果非负，floor(x + .5) 与 JS Math.round 在码值域一致。
                pixels_[destination + channel] = static_cast<uint8_t>(std::floor(SampleEncode(rgb[channel]) * 255 + 0.5));
            }
        }
    }

    uint8_t *pixels_;
    int width_;
    int height_;
    double pixelScale_;
    double texture_;
    double clarity_;
    double sharpening_;
    double noise_;
    int radius_ = 0;
    int ringSize_ = 0;
    int noiseRadius_ = 0;
    int loadedY_ = 0;
    int outputY_ = 0;
    std::array<int, 3> radii_{};
    std::array<std::vector<double>, 3> weights_;
    std::vector<double> noiseWeights_;
    std::vector<uint8_t> sourceRows_;
    std::vector<float> lightRows_;
    std::vector<float> blurRows_;
    std::array<float, 256> decode_{};
    std::array<float, kEncodeSize> encode_{};
    std::array<float, 4097> rangeWeights_{};
    std::vector<double> rangeByDistance_;
    std::array<double, 3> filtered_{};
};

} // namespace lumen::spatial

#endif
