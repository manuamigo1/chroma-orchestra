#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <numbers>

#include "chroma/svf.h"
#include "chroma/voice_math.h"

namespace chroma {

// Lo que se oye del gesto justo al empezar una nota: el arco que agarra, la yema, el macillo o la lengua.
struct GrainShape {
    double hz, q;     // Dónde se oye
    double ceiling_hz; // Por encima, nada: un roce no sisea
    double rise_s, length_s;
    float level;      // RMS en su punto más alto, respecto a la nota
};
inline constexpr GrainShape kCelloGrain{620.0, 0.8, 1700.0, 0.006, 0.075, 0.14f};
inline constexpr GrainShape kViolaGrain{1050.0, 0.8, 2600.0, 0.005, 0.060, 0.20f};
inline constexpr GrainShape kHarpGrain{1200.0, 0.9, 2900.0, 0.0010, 0.020, 0.30f};
inline constexpr GrainShape kClarinetGrain{1250.0, 0.9, 2300.0, 0.003, 0.034, 0.27f};
inline constexpr GrainShape kCelestaGrain{560.0, 1.1, 1700.0, 0.0012, 0.026, 0.22f};

// Un grano de ruido filtrado, con principio y final exactos: pasado `length_s`, la nota sigue bit a bit
// como si no lo hubiera tenido. Lleva su propio azar, así que tampoco mueve el de la voz.
class OnsetGrain {
public:
    void start(const GrainShape& shape, float amount, std::uint32_t seed, double sample_rate) noexcept {
        kill();
        if (!(amount > 0.0f)) return;
        rng_ = noise_seed(seed ^ 0xa511e9b3u);
        shape_ = shape;
        sample_rate_ = sample_rate;
        // Ruido uniforme (RMS 1 / raíz de 3) por un paso banda de ancho pi/2 fc/Q: así `level` es lo que se oye.
        const double through = std::sqrt(std::numbers::pi * shape.hz / (shape.q * sample_rate));
        amount_ = amount * shape.level * std::numbers::sqrt3_v<float> / static_cast<float>(through);
        length_ = static_cast<std::uint32_t>(std::max(2.0, shape.length_s * sample_rate));
        rise_ = std::clamp(static_cast<std::uint32_t>(shape.rise_s * sample_rate), 1u, length_ - 1);
        // Ni dos ataques iguales: algo más grave o más agudo, y con otra fuerza.
        shape_.hz *= 1.0 + 0.12 * white_noise(rng_);
        amount_ *= 1.0f + 0.20f * white_noise(rng_);
        fresh_ = true;
        active_ = true;
    }
    bool active() const noexcept { return active_; }
    void fade() noexcept { // La voz se roba: 5 ms, como ella
        if (fade_step_ == 0.0f) fade_step_ = static_cast<float>(1.0 / (0.005 * sample_rate_));
    }
    void kill() noexcept {
        active_ = false;
        age_ = 0;
        fade_ = 1.0f;
        fade_step_ = 0.0f;
    }

    // Solo mientras active(). La presión se decide en la primera muestra: más fuerza, más roce y más claro.
    float next(float expression) noexcept {
        if (fresh_) {
            fresh_ = false;
            amount_ *= 0.30f + 0.75f * expression;
            band_.set(shape_.hz * (0.85 + 0.30 * expression), shape_.q, sample_rate_);
            top_.set(shape_.ceiling_hz * (0.75 + 0.40 * expression), 0.6, sample_rate_);
            band_.reset();
            top_.reset();
        }
        const float grain = top_.lowpass(band_.bandpass(white_noise(rng_))) * window() * amount_ * fade_;
        fade_ -= fade_step_;
        if (++age_ >= length_ || fade_ <= 0.0f) kill();
        return grain;
    }

private:
    float window() const noexcept {
        if (age_ < rise_) {
            const float t = static_cast<float>(age_) / static_cast<float>(rise_);
            return t * t * (3.0f - 2.0f * t);
        }
        const float left = 1.0f - static_cast<float>(age_ - rise_) / static_cast<float>(length_ - rise_);
        return left * left * left;
    }

    GrainShape shape_ = kViolaGrain;
    double sample_rate_ = 48000.0;
    Svf band_, top_;
    std::uint32_t rng_ = 1, age_ = 0, length_ = 2, rise_ = 1;
    float amount_ = 0.0f, fade_ = 1.0f, fade_step_ = 0.0f;
    bool fresh_ = false, active_ = false;
};

// Lo seguidas que van las notas: sube una por nota y se olvida en un cuarto de segundo.
class OnsetCrowd {
public:
    void add(std::uint64_t now, double sample_rate) noexcept {
        level_ = before(now, sample_rate) + 1.0f;
        at_ = now;
    }
    float before(std::uint64_t now, double sample_rate) const noexcept {
        return now < at_ ? 0.0f : level_ * static_cast<float>(std::exp(-static_cast<double>(now - at_) / (0.25 * sample_rate)));
    }

private:
    float level_ = 0.0f;
    std::uint64_t at_ = 0;
};

// Cuánto se oye el roce de una nota que empieza, según lo que acaba de sonar en su capa y en todas. En un
// arpegio rápido o en un acorde se reparte: da definición, pero nunca se junta en un soplo continuo.
inline float shared_touch(float own, float all) noexcept { return 1.0f / (1.0f + 0.65f * own + 0.12f * all); }

} // namespace chroma
