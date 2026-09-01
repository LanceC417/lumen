#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace lumen::video {

// 编码器 VUI 声明 BT.709：必须把 ImageKit 的 sRGB 编码值先解码，再按 BT.709 OETF 编码。
// 查表只在进程首次编码时生成；像素循环不 pow、不分配，透明混合也在线性光域进行。
struct ColorKernel {
    std::array<double, 256> linear{};
    std::array<double, 256> opaque709{};
    std::array<double, 4097> encode709{};

    static double Encode709(double value)
    {
        return value < 0.018 ? 4.5 * value : 1.099 * std::pow(value, 0.45) - 0.099;
    }

    ColorKernel()
    {
        for (size_t index = 0; index < linear.size(); ++index) {
            const double value = static_cast<double>(index) / 255.0;
            linear[index] = value <= 0.04045 ? value / 12.92 : std::pow((value + 0.055) / 1.055, 2.4);
            opaque709[index] = Encode709(linear[index]);
        }
        for (size_t index = 0; index < encode709.size(); ++index) {
            encode709[index] = Encode709(static_cast<double>(index) / 4096.0);
        }
    }

    double Composite(uint8_t foreground, uint8_t background, uint8_t alpha) const
    {
        if (alpha == 255) return opaque709[foreground];
        if (alpha == 0) return opaque709[background];
        const double amount = static_cast<double>(alpha) / 255.0;
        const double index = (linear[foreground] * amount + linear[background] * (1.0 - amount)) * 4096.0;
        const size_t lower = std::min<size_t>(4095, static_cast<size_t>(index));
        return encode709[lower] + (encode709[lower + 1] - encode709[lower]) * (index - lower);
    }
};

inline uint8_t LegalCode(double value, int minimum, int maximum)
{
    return static_cast<uint8_t>(std::clamp(static_cast<int>(std::round(value)), minimum, maximum));
}

/** 输入尺寸/stride 必须已由编码会话验证为正偶数；填充行列统一为有限范围黑场。 */
inline void ConvertSrgbRgbaToNv12(const uint8_t *rgba, uint8_t *nv12, int width, int height,
                                int stride, int sliceHeight, uint8_t backgroundRed,
                                uint8_t backgroundGreen, uint8_t backgroundBlue)
{
    static const ColorKernel kernel;
    const size_t planeBytes = static_cast<size_t>(stride) * sliceHeight;
    uint8_t *uv = nv12 + planeBytes;
    std::memset(nv12, 16, planeBytes);
    std::memset(uv, 128, planeBytes / 2);
    // 以一个 4:2:0 色度块为单位：RGB 转换只做一次，色度先平均浮点值再量化。
    for (int y = 0; y < height; y += 2) {
        for (int x = 0; x < width; x += 2) {
            double u = 0;
            double v = 0;
            for (int dy = 0; dy < 2; ++dy) {
                for (int dx = 0; dx < 2; ++dx) {
                    const size_t offset = (static_cast<size_t>(y + dy) * width + x + dx) * 4;
                    const uint8_t alpha = rgba[offset + 3];
                    const double red = kernel.Composite(rgba[offset], backgroundRed, alpha);
                    const double green = kernel.Composite(rgba[offset + 1], backgroundGreen, alpha);
                    const double blue = kernel.Composite(rgba[offset + 2], backgroundBlue, alpha);
                    const double luma = 0.2126 * red + 0.7152 * green + 0.0722 * blue;
                    nv12[static_cast<size_t>(y + dy) * stride + x + dx] = LegalCode(16 + 219 * luma, 16, 235);
                    u += 128 + 112 * (blue - luma) / (1 - 0.0722);
                    v += 128 + 112 * (red - luma) / (1 - 0.2126);
                }
            }
            const size_t offset = static_cast<size_t>(y / 2) * stride + x;
            uv[offset] = LegalCode(u * 0.25, 16, 240);
            uv[offset + 1] = LegalCode(v * 0.25, 16, 240);
        }
    }
}

} // namespace lumen::video
