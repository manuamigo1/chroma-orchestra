#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <numbers>

#include "chroma/instrument_voice.h"
#include "chroma/note_envelope.h"
#include "chroma/onset_grain.h"
#include "chroma/svf.h"
#include "chroma/voice_math.h"
#include "instrument_profiles.h"

namespace chroma {

struct ClarinetPreset {
    float vibrato_hz = 4.4f;
    float vibrato_cents = 2.2f; // Casi recto, como en la tradición clásica
    float drift_cents = 1.5f;
    float scoop_cents = 9.0f;   // La nota entra baja mientras la caña se asienta
    float breath = 1.0f;
};
inline constexpr ClarinetPreset kClarinet{};

// Caña y tubo cilíndrico, cerrado por un extremo:
//   impares (onda cuadrada) + pares por un paso alto que depende del registro
//   -> caña (1 polo, se abre con expression) -> corte de agujeros (2 polos) + soplo.
class ClarinetVoice final : public IInstrumentVoice {
public:
    static constexpr int kLowestMidi = 50, kHighestMidi = 91;

    explicit ClarinetVoice(const ClarinetPreset& preset = kClarinet) noexcept : preset_(preset) {}

    void prepare(double sample_rate) noexcept override {
        sample_rate_ = sample_rate;
        envelope_.prepare(sample_rate);
        breath_filter_.set(kClarinetBreathHz, octaves_to_q(kClarinetBreathOctaves), sample_rate);
        // Ruido uniforme: su RMS es 1/sqrt(3).
        breath_level_ = std::numbers::sqrt3_v<float> * std::pow(10.0f, kClarinetBreathDb / 20.0f) *
                        // El filtro deja pasar solo parte del ruido: ancho de banda pi/2 fc/Q.
                        static_cast<float>(std::sqrt(0.5 * sample_rate * octaves_to_q(kClarinetBreathOctaves) /
                                                     (0.5 * std::numbers::pi * kClarinetBreathHz)));
    }

    void start(int midi, float velocity, std::uint64_t gate_samples, std::uint32_t seed) noexcept override {
        rng_ = noise_seed(seed);
        seed_ = seed;
        grain_.kill();
        hz_ = 440.0 * std::exp2((midi - 69) / 12.0);
        increment_ = hz_ / sample_rate_;
        phase_ = 0.0;

        vibrato_phase_ = 0.5f + 0.499f * white_noise(rng_);
        vibrato_increment_ =
            static_cast<float>(preset_.vibrato_hz / sample_rate_) * (1.0f + 0.1f * white_noise(rng_));
        vibrato_rise_ = vibrato_amount_ = 0.0f;
        vibrato_coef_ = smoothing_coef(0.40, sample_rate_);
        drift_phase_ = 0.5f + 0.499f * white_noise(rng_);
        drift_increment_ = static_cast<float>((0.45 + 0.2 * white_noise(rng_)) / sample_rate_);
        scoop_ = -preset_.scoop_cents * (1.0f + 0.25f * white_noise(rng_));
        scoop_coef_ = smoothing_coef(0.014, sample_rate_);

        // Chalumeau hasta Fa4 y clarino desde Si4, con la transición en medio.
        const double clarino = std::clamp((midi - 65) / 6.0, 0.0, 1.0);
        even_corner_hz_ = hz_ * kClarinetEvenCornerLow *
                          std::pow(kClarinetEvenCornerHigh / kClarinetEvenCornerLow, clarino);
        even_filter_.reset();
        tone_holes_.reset();
        breath_filter_.reset();
        reed_state_ = 0.0f;
        control_count_ = 0;
        velocity_ = std::clamp(velocity, 0.0f, 1.0f);

        // La caña atenúa la fundamental de los agudos: se compensa para que todo el
        // registro tenga un volumen parejo.
        const double middle = std::sqrt(static_cast<double>(kClarinetReedSoftHz) * kClarinetReedHardHz);
        gain_ = kLevel * velocity_ * static_cast<float>(std::pow(1.0 + (hz_ * hz_) / (middle * middle), 0.35));

        tone_ = 0.0f;
        tone_coef_ = smoothing_coef(0.016, sample_rate_);
        puff_ = 1.0f;
        puff_coef_ = smoothing_coef(0.030, sample_rate_);
        // El soplo se adelanta al tono: la envolvente abre en 8 ms y la caña tarda más.
        envelope_.start(0.008, 0.045, gate_samples);
    }

    void soften(double attack_s) noexcept override {
        envelope_.set_attack(attack_s);
        puff_ = 0.0f;
    }
    void touch(float amount) noexcept override { grain_.start(kClarinetGrain, amount, seed_, sample_rate_); }
    void release() noexcept override { envelope_.release(); }
    void steal() noexcept override {
        envelope_.steal();
        grain_.fade();
    }
    void kill() noexcept override {
        envelope_.kill();
        grain_.kill();
    }
    bool is_idle() const noexcept override { return envelope_.is_idle() && !grain_.active(); }
    bool is_held() const noexcept override { return envelope_.is_held(); }
    bool is_fading() const noexcept override { return envelope_.is_fading() || (envelope_.is_idle() && grain_.active()); }
    float envelope() const noexcept override { return envelope_.level(); }

    void render_add(float* out, const float* expression, std::uint32_t frames) noexcept override {
        for (std::uint32_t i = 0; i < frames && !is_idle(); ++i) {
            if (!envelope_.is_idle()) out[i] += next_sample(expression[i]);
            if (grain_.active()) out[i] += grain_.next(expression[i]) * velocity_ * kLevel;
        }
    }

private:
    static constexpr std::uint32_t kControlInterval = 16; // Contado desde el inicio de la nota

    void update_control(float expression) noexcept {
        // Presión de aire: más presión abre la caña y acerca los pares a los impares.
        const double pressure = std::clamp(0.85 * expression + 0.15 * velocity_, 0.0, 1.0) * tone_;
        const double reed_hz =
            kClarinetReedSoftHz * std::pow(kClarinetReedHardHz / kClarinetReedSoftHz, pressure);
        reed_coef_ = static_cast<float>(1.0 - std::exp(-2.0 * std::numbers::pi * reed_hz / sample_rate_));
        tone_holes_.set(kToneHoleSoftHz * std::pow(kToneHoleHardHz / kToneHoleSoftHz, pressure),
                        std::numbers::sqrt2 / 2.0, sample_rate_);
        even_filter_.set(even_corner_hz_ * (1.25 - 0.45 * pressure), std::numbers::sqrt2 / 2.0, sample_rate_);

        // El ritmo del vibrato también respira: nunca es un LFO exacto.
        vibrato_pace_ = 1.0f + 0.12f * parabolic_sine(drift_phase_ < 0.7f ? drift_phase_ + 0.3f : drift_phase_ - 0.7f);
        const double detune = preset_.vibrato_cents * vibrato_amount_ * parabolic_sine(vibrato_phase_) +
                              preset_.drift_cents * parabolic_sine(drift_phase_) + scoop_;
        increment_ = hz_ / sample_rate_ * std::exp2(detune / 1200.0);
    }

    float next_sample(float expression) noexcept {
        const float level = envelope_.next();
        tone_ += tone_coef_ * (1.0f - tone_);
        puff_ -= puff_ * puff_coef_;
        // Dos suavizados en serie: la nota empieza recta y el vibrato entra sin prisa.
        vibrato_rise_ += vibrato_coef_ * (1.0f - vibrato_rise_);
        vibrato_amount_ += vibrato_coef_ * (vibrato_rise_ - vibrato_amount_);
        scoop_ -= scoop_ * scoop_coef_;
        vibrato_phase_ += vibrato_increment_ * vibrato_pace_;
        if (vibrato_phase_ >= 1.0f) vibrato_phase_ -= 1.0f;
        drift_phase_ += drift_increment_;
        if (drift_phase_ >= 1.0f) drift_phase_ -= 1.0f;
        if (control_count_ == 0) update_control(expression);
        control_count_ = (control_count_ + 1) % kControlInterval;

        phase_ += increment_;
        if (phase_ >= 1.0) phase_ -= 1.0;
        const auto step = static_cast<float>(increment_);
        const float first = poly_saw(static_cast<float>(phase_), step);
        const float second =
            poly_saw(static_cast<float>(phase_ < 0.5 ? phase_ + 0.5 : phase_ - 0.5), step);
        // La diferencia de dos sierras opuestas deja los impares; la suma, los pares.
        const float source = (first - second) + even_filter_.highpass(first + second);
        reed_state_ += reed_coef_ * (source - reed_state_);
        const float air = breath_filter_.bandpass(white_noise(rng_)) * breath_level_ * preset_.breath *
                          (1.0f + kPuff * puff_) * velocity_ * kLevel;
        // El soplo sale por el mismo tubo que la nota.
        return tone_holes_.lowpass(reed_state_ * tone_ * gain_ + air) * level;
    }

    // Ajustado de oído, en la zona física de un clarinete real. El corte ajustado a las
    // muestras (kClarinetToneHoleHz) sonaba nasal en el agudo.
    static constexpr double kToneHoleSoftHz = 1600.0, kToneHoleHardHz = 2400.0;
    static constexpr float kLevel = 0.1005f;
    static constexpr float kPuff = 7.0f; // El ataque sopla unos 18 dB más que el sostenido

    ClarinetPreset preset_;
    double sample_rate_ = 48000.0;
    double hz_ = 440.0, phase_ = 0.0, increment_ = 0.0;
    float vibrato_phase_ = 0.0f, vibrato_increment_ = 0.0f;
    float vibrato_rise_ = 0.0f, vibrato_amount_ = 0.0f, vibrato_coef_ = 0.0f, vibrato_pace_ = 1.0f;
    float drift_phase_ = 0.0f, drift_increment_ = 0.0f;
    float scoop_ = 0.0f, scoop_coef_ = 0.0f;
    double even_corner_hz_ = 1000.0;
    Svf even_filter_, tone_holes_, breath_filter_;
    float reed_state_ = 0.0f, reed_coef_ = 1.0f;
    float tone_ = 0.0f, tone_coef_ = 0.0f;
    float puff_ = 0.0f, puff_coef_ = 0.0f, breath_level_ = 0.0f;
    std::uint32_t control_count_ = 0;
    std::uint32_t rng_ = 1;
    float velocity_ = 0.0f, gain_ = 0.0f;
    NoteEnvelope envelope_;
    OnsetGrain grain_;
    std::uint32_t seed_ = 1;
};

} // namespace chroma
