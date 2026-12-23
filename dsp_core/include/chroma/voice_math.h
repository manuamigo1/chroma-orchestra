#pragma once

#include <cmath>
#include <cstdint>

namespace chroma {

// Sierra PolyBLEP evaluada en una fase cualquiera de [0, 1).
inline float poly_saw(float phase, float increment) noexcept {
    float value = 2.0f * phase - 1.0f;
    if (phase < increment) {
        const float t = phase / increment;
        value -= t + t - t * t - 1.0f;
    } else if (phase > 1.0f - increment) {
        const float t = (phase - 1.0f) / increment;
        value -= t * t + t + t + 1.0f;
    }
    return value;
}

// Seno aproximado (parábola) de una fase en [0, 1); suficiente para vibrato.
inline float parabolic_sine(float phase) noexcept {
    const float x = 2.0f * phase - 1.0f;
    return -4.0f * x * (1.0f - std::abs(x));
}

// Ruido blanco en [-1, 1) por xorshift. El estado nunca puede ser 0.
inline float white_noise(std::uint32_t& state) noexcept {
    state ^= state << 13;
    state ^= state >> 17;
    state ^= state << 5;
    return static_cast<float>(static_cast<std::int32_t>(state)) * (1.0f / 2147483648.0f);
}

inline std::uint32_t noise_seed(std::uint32_t seed) noexcept { return (seed * 2654435761u) | 1u; }

// Coeficiente de un suavizado exponencial de un polo.
inline float smoothing_coef(double seconds, double sample_rate) noexcept {
    return static_cast<float>(1.0 - std::exp(-1.0 / (seconds * sample_rate)));
}

// Q de un paso banda con el ancho dado en octavas.
inline double octaves_to_q(double octaves) noexcept {
    return std::sqrt(std::exp2(octaves)) / (std::exp2(octaves) - 1.0);
}

} // namespace chroma
