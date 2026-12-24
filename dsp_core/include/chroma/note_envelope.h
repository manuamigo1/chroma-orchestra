#pragma once

#include <algorithm>
#include <cstdint>

#include "chroma/voice_math.h"

namespace chroma {

// Vida de una nota: ataque lineal, sostenido hasta que vence la puerta, caída
// exponencial y fundido de 5 ms si la voz se roba.
class NoteEnvelope {
public:
    void prepare(double sample_rate) noexcept {
        sample_rate_ = sample_rate;
        fade_step_ = static_cast<float>(1.0 / (0.005 * sample_rate));
        kill();
    }

    void start(double attack_s, double release_s, std::uint64_t gate_samples) noexcept {
        attack_step_ = static_cast<float>(1.0 / (attack_s * sample_rate_));
        release_coef_ = smoothing_coef(release_s, sample_rate_);
        gate_ = std::max<std::uint64_t>(gate_samples, 1);
        level_ = 0.0f;
        stage_ = Stage::Attack;
    }

    void set_attack(double attack_s) noexcept { attack_step_ = static_cast<float>(1.0 / (attack_s * sample_rate_)); }

    void release() noexcept {
        if (is_held()) stage_ = Stage::Release;
    }
    void steal() noexcept {
        if (!is_idle()) stage_ = Stage::Fade;
    }
    void kill() noexcept {
        stage_ = Stage::Idle;
        level_ = 0.0f;
    }

    bool is_idle() const noexcept { return stage_ == Stage::Idle; }
    bool is_held() const noexcept { return stage_ == Stage::Attack || stage_ == Stage::Sustain; }
    bool is_fading() const noexcept { return stage_ == Stage::Fade; }
    float level() const noexcept { return level_; }

    // Avanza una muestra. `natural` es lo que queda del sonido por sí solo, en [0, 1]: la
    // nota acaba cuando el producto de ambos baja de -60 dB: en la mezcla ya no se oye, y
    // la voz queda libre antes.
    float next(float natural = 1.0f) noexcept {
        constexpr float kSilence = 1.0e-3f;
        switch (stage_) {
            case Stage::Attack:
                level_ = std::min(level_ + attack_step_, 1.0f);
                if (level_ == 1.0f) stage_ = Stage::Sustain;
                break;
            case Stage::Sustain:
                if (natural < kSilence) kill();
                break;
            case Stage::Release:
                level_ -= level_ * release_coef_;
                if (level_ * natural < kSilence) kill();
                break;
            case Stage::Fade:
                level_ -= fade_step_;
                if (level_ <= 0.0f) kill();
                break;
            case Stage::Idle:
                break;
        }
        if (is_held() && --gate_ == 0) stage_ = Stage::Release;
        return level_;
    }

private:
    enum class Stage : std::uint8_t { Idle, Attack, Sustain, Release, Fade };

    double sample_rate_ = 48000.0;
    float level_ = 0.0f, attack_step_ = 0.0f, release_coef_ = 0.0f, fade_step_ = 0.0f;
    std::uint64_t gate_ = 0;
    Stage stage_ = Stage::Idle;
};

} // namespace chroma
