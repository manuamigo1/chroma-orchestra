#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>

#include "chroma/svf.h"

namespace chroma {

struct Formant {
    float hz;
    float q;
    float gain;
};

struct BowedStringPreset {
    std::array<Formant, 4> formants; // Resonancias del cuerpo
    float body_dry;                  // Señal de cuerda que no pasa por el cuerpo
    float rosin_level;               // Ruido de resina respecto a la cuerda
    float rosin_hz;
    float attack_s;
    float release_s;
    float vibrato_hz;
    float vibrato_cents;
    int lowest_midi;
    int highest_midi;
};

// Viola: Do3 a Mi6. Formantes aproximados (aire, madera, nasal y puente),
// pendientes de ajuste fino de oído; no proceden de un instrumento medido.
inline constexpr BowedStringPreset kViola{
    .formants = {{{230.0f, 4.0f, 0.90f},
                  {420.0f, 5.0f, 0.80f},
                  {1000.0f, 3.0f, 0.70f},
                  {2100.0f, 2.5f, 0.55f}}},
    .body_dry = 0.28f,
    .rosin_level = 0.10f,
    .rosin_hz = 3200.0f,
    .attack_s = 0.070f,
    .release_s = 0.060f,
    .vibrato_hz = 5.4f,
    .vibrato_cents = 11.0f,
    .lowest_midi = 48,
    .highest_midi = 88,
};

// Cuerda frotada: sierra PolyBLEP + ruido de resina -> 4 formantes -> envolvente.
// La envolvente va al final para que apagar la voz nunca corte las resonancias.
class BowedStringVoice {
public:
    void prepare(double sample_rate) noexcept {
        sample_rate_ = sample_rate;
        stage_ = Stage::Idle;
        fade_step_ = static_cast<float>(1.0 / (0.005 * sample_rate));
    }

    void start(const BowedStringPreset& preset, int midi, float velocity, std::uint64_t gate_samples,
               std::uint32_t seed) noexcept {
        const double hz = 440.0 * std::exp2((midi - 69) / 12.0);
        base_increment_ = hz / sample_rate_;
        phase_ = 0.5; // La sierra vale 0 aquí
        vibrato_phase_ = 0.0f;
        vibrato_increment_ = static_cast<float>(preset.vibrato_hz / sample_rate_);
        vibrato_depth_ = static_cast<float>(std::exp2(preset.vibrato_cents / 1200.0) - 1.0);
        vibrato_amount_ = 0.0f;
        vibrato_coef_ = smoothing(0.25);

        for (std::size_t i = 0; i < formants_.size(); ++i) {
            formants_[i].set(preset.formants[i].hz, preset.formants[i].q, sample_rate_);
            formants_[i].reset();
            formant_gains_[i] = preset.formants[i].gain;
        }
        body_dry_ = preset.body_dry;

        rosin_filter_.set(preset.rosin_hz, 0.8, sample_rate_);
        rosin_filter_.reset();
        rosin_level_ = preset.rosin_level;
        bite_ = 1.0f;
        bite_coef_ = smoothing(0.040);
        rng_ = (seed * 2654435761u) | 1u; // xorshift no admite estado 0

        gain_ = 0.22f * std::clamp(velocity, 0.0f, 1.0f);
        attack_step_ = static_cast<float>(1.0 / (preset.attack_s * sample_rate_));
        release_coef_ = smoothing(preset.release_s);
        gate_ = std::max<std::uint64_t>(gate_samples, 1);
        envelope_ = 0.0f;
        stage_ = Stage::Attack;
    }

    void release() noexcept {
        if (is_held()) stage_ = Stage::Release;
    }
    // Apagado rápido (5 ms) para el robo de voces.
    void steal() noexcept {
        if (stage_ != Stage::Idle) stage_ = Stage::Fade;
    }

    bool is_idle() const noexcept { return stage_ == Stage::Idle; }
    bool is_held() const noexcept { return stage_ == Stage::Attack || stage_ == Stage::Sustain; }
    bool is_fading() const noexcept { return stage_ == Stage::Fade; }
    float envelope() const noexcept { return envelope_; }

    void render_add(float* out, std::uint32_t frames) noexcept {
        for (std::uint32_t i = 0; i < frames && stage_ != Stage::Idle; ++i) {
            out[i] += next_sample();
        }
    }

private:
    enum class Stage : std::uint8_t { Idle, Attack, Sustain, Release, Fade };

    float smoothing(double seconds) const noexcept {
        return static_cast<float>(1.0 - std::exp(-1.0 / (seconds * sample_rate_)));
    }

    static float poly_blep(float phase, float increment) noexcept {
        if (phase < increment) {
            const float t = phase / increment;
            return t + t - t * t - 1.0f;
        }
        if (phase > 1.0f - increment) {
            const float t = (phase - 1.0f) / increment;
            return t * t + t + t + 1.0f;
        }
        return 0.0f;
    }

    float noise() noexcept {
        rng_ ^= rng_ << 13;
        rng_ ^= rng_ >> 17;
        rng_ ^= rng_ << 5;
        return static_cast<float>(static_cast<std::int32_t>(rng_)) * (1.0f / 2147483648.0f);
    }

    // Seno aproximado (parábola) de una fase en [0, 1); suficiente para vibrato.
    static float parabolic_sine(float phase) noexcept {
        const float x = 2.0f * phase - 1.0f;
        return -4.0f * x * (1.0f - std::abs(x));
    }

    void advance_envelope() noexcept {
        switch (stage_) {
            case Stage::Attack:
                envelope_ += attack_step_;
                if (envelope_ >= 1.0f) {
                    envelope_ = 1.0f;
                    stage_ = Stage::Sustain;
                }
                break;
            case Stage::Release:
                envelope_ -= envelope_ * release_coef_;
                if (envelope_ < 1.0e-4f) stage_ = Stage::Idle;
                break;
            case Stage::Fade:
                envelope_ -= fade_step_;
                if (envelope_ <= 0.0f) stage_ = Stage::Idle;
                break;
            case Stage::Sustain:
            case Stage::Idle:
                break;
        }
        if (stage_ == Stage::Idle) envelope_ = 0.0f;
        if (is_held() && --gate_ == 0) stage_ = Stage::Release;
    }

    float next_sample() noexcept {
        advance_envelope();

        // El vibrato entra poco a poco, como al asentar la nota.
        vibrato_amount_ += vibrato_coef_ * (1.0f - vibrato_amount_);
        vibrato_phase_ += vibrato_increment_;
        if (vibrato_phase_ >= 1.0f) vibrato_phase_ -= 1.0f;
        const double increment =
            base_increment_ *
            (1.0 + vibrato_depth_ * vibrato_amount_ * parabolic_sine(vibrato_phase_));

        phase_ += increment;
        if (phase_ >= 1.0) phase_ -= 1.0;
        const float phase = static_cast<float>(phase_);
        const float saw = 2.0f * phase - 1.0f - poly_blep(phase, static_cast<float>(increment));

        // La resina suena más tras cada deslizamiento de la cuerda y en el ataque.
        bite_ -= bite_ * bite_coef_;
        const float slip = (1.0f - phase) * (1.0f - phase);
        const float rosin = rosin_filter_.bandpass(noise()) * rosin_level_ *
                            (0.4f + 1.2f * slip) * (1.0f + 2.5f * bite_);

        const float string = saw + rosin;
        float body = body_dry_ * string;
        for (std::size_t i = 0; i < formants_.size(); ++i) {
            body += formant_gains_[i] * formants_[i].bandpass(string);
        }
        return body * envelope_ * gain_;
    }

    double sample_rate_ = 48000.0;
    double base_increment_ = 0.0;
    double phase_ = 0.0;
    float vibrato_phase_ = 0.0f, vibrato_increment_ = 0.0f, vibrato_depth_ = 0.0f;
    float vibrato_amount_ = 0.0f, vibrato_coef_ = 0.0f;
    std::array<Svf, 4> formants_{};
    std::array<float, 4> formant_gains_{};
    float body_dry_ = 0.0f;
    Svf rosin_filter_;
    float rosin_level_ = 0.0f;
    float bite_ = 0.0f, bite_coef_ = 0.0f;
    std::uint32_t rng_ = 1;
    float gain_ = 0.0f;
    float envelope_ = 0.0f, attack_step_ = 0.0f, release_coef_ = 0.0f, fade_step_ = 0.0f;
    std::uint64_t gate_ = 0;
    Stage stage_ = Stage::Idle;
};

} // namespace chroma
