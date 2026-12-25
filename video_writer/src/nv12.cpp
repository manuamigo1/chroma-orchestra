#include "nv12.h"

#include <cstddef>

namespace chroma {
namespace {

// Coeficientes de BT.709 en coma fija de 16 bits, ya con el rango limitado. Cada fila de color suma 0: un gris no tiñe.
constexpr int kShift = 16;
constexpr int kYr = 11966, kYg = 40254, kYb = 4064;
constexpr int kUr = -6596, kUg = -22189, kUb = 28785;
constexpr int kVr = 28785, kVg = -26145, kVb = -2640;
constexpr int kHalf = 1 << (kShift - 1);

} // namespace

void rgba_to_nv12(const std::uint8_t* rgba, std::uint32_t width, std::uint32_t height, std::uint8_t* nv12) noexcept {
    const std::size_t stride = static_cast<std::size_t>(width) * 4;
    std::uint8_t* luma = nv12;
    for (std::size_t i = 0, count = static_cast<std::size_t>(width) * height; i < count; ++i) {
        const std::uint8_t* p = rgba + 4 * i;
        luma[i] = static_cast<std::uint8_t>(16 + ((kYr * p[0] + kYg * p[1] + kYb * p[2] + kHalf) >> kShift));
    }
    std::uint8_t* chroma = nv12 + static_cast<std::size_t>(width) * height;
    for (std::uint32_t y = 0; y < height; y += 2) {
        const std::uint8_t* above = rgba + y * stride;
        const std::uint8_t* below = above + stride;
        for (std::uint32_t x = 0; x < width; x += 2, above += 8, below += 8, chroma += 2) {
            const int r = above[0] + above[4] + below[0] + below[4]; // La suma de cuatro: dos bits más
            const int g = above[1] + above[5] + below[1] + below[5];
            const int b = above[2] + above[6] + below[2] + below[6];
            chroma[0] = static_cast<std::uint8_t>(128 + ((kUr * r + kUg * g + kUb * b + 4 * kHalf) >> (kShift + 2)));
            chroma[1] = static_cast<std::uint8_t>(128 + ((kVr * r + kVg * g + kVb * b + 4 * kHalf) >> (kShift + 2)));
        }
    }
}

} // namespace chroma
