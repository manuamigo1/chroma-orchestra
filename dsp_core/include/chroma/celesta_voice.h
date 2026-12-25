#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <iterator>
#include <numbers>

#include "chroma/instrument_voice.h"
#include "chroma/note_envelope.h"
#include "chroma/onset_grain.h"
#include "chroma/svf.h"
#include "chroma/voice_math.h"
#include "instrument_profiles.h"

namespace chroma {

// Barra de acero golpeada por un macillo de fieltro: seis modos amortiguados, con las
// razones y amplitudes medidas, más el golpe. `expression` endurece el fieltro.
class CelestaVoice final : public IInstrumentVoice {
public:
    static constexpr int kLowestMidi = 60, kHighestMidi = 108;

    // Lo medido es un glockenspiel, que suena 6.8 s. La celesta se apaga antes, y más
    // cuanto más agudo es el parcial. Ajustado de oído; nunca dura más que lo medido.
    static double mode_t60(std::size_t mode) noexcept {
        return std::min<double>(kCelestaModes[mode].t60_s, 2.6 * std::pow(kCelestaModes[mode].ratio, -1.35));
    }

    void prepare(double sample_rate) noexcept override {
        sample_rate_ = sample_rate;
        envelope_.prepare(sample_rate);
        strike_filter_.set(kCelestaStrikeHz, octaves_to_q(kCelestaStrikeOctaves), sample_rate);
    }

    void start(int midi, float velocity, std::uint64_t gate_samples, std::uint32_t seed) noexcept override {
        hz_ = 440.0 * std::exp2((midi - 69) / 12.0);
        rng_ = noise_seed(seed);
        seed_ = seed;
        grain_.kill();
        velocity_ = std::clamp(velocity, 0.0f, 1.0f);
        strike_filter_.reset();
        struck_ = false;
        ring_ = 1.0f;
        // Los apagadores de fieltro caen al soltar la tecla, pero la barra sigue sonando un
        // momento: nunca se corta en seco.
        envelope_.start(0.0015, 0.16, gate_samples);
    }

    void touch(float amount) noexcept override { grain_.start(kCelestaGrain, amount, seed_, sample_rate_); }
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
    float envelope() const noexcept override { return envelope_.level() * ring_; }

    void render_add(float* out, const float* expression, std::uint32_t frames) noexcept override {
        for (std::uint32_t i = 0; i < frames && !is_idle(); ++i) {
            if (!struck_) strike(expression[i]);
            if (!envelope_.is_idle()) out[i] += next_sample();
            if (grain_.active()) out[i] += grain_.next(expression[i]) * velocity_ * kLevel;
        }
    }

private:
    static constexpr std::size_t kModes = std::size(kCelestaModes);

    // Modo: vector que gira y se encoge en cada muestra. Empieza en 0 y sin escalón.
    struct Mode {
        double x = 0.0, y = 0.0; // Coseno y seno
        double turn_x = 0.0, turn_y = 0.0;
    };

    void strike(float expression) noexcept {
        struck_ = true;
        // El fieltro filtra los modos más rápidos que su tiempo de contacto.
        const double hardness = 0.7 * expression + 0.3 * velocity_;
        const double felt_hz = 1000.0 * std::pow(4.5, hardness);
        const auto felt = [felt_hz](double hz) { return 1.0 / (1.0 + (hz / felt_hz) * (hz / felt_hz)); };
        for (std::size_t i = 0; i < kModes; ++i) {
            const double hz = hz_ * kCelestaModes[i].ratio;
            const double angle = 2.0 * std::numbers::pi * hz / sample_rate_;
            const double shrink = std::exp(-kLn1000 / (mode_t60(i) * sample_rate_));
            // Lo que no cabe en la banda audible (o en la de Nyquist) no se genera.
            const bool fits = hz < std::min(18000.0, 0.45 * sample_rate_);
            modes_[i] = {fits ? kCelestaModes[i].amplitude * felt(hz) / felt(hz_) : 0.0, 0.0,
                         shrink * std::cos(angle), shrink * std::sin(angle)};
            if (i == 0) ring_coef_ = static_cast<float>(shrink);
        }
        burst_ = kCelestaStrikeLevel * expression * 2.0f;
        burst_coef_ = static_cast<float>(std::exp(-std::numbers::ln10 / (kCelestaStrikeSeconds * sample_rate_)));
    }

    float next_sample() noexcept {
        double bar = 0.0;
        for (Mode& mode : modes_) {
            const double x = mode.x * mode.turn_x - mode.y * mode.turn_y;
            mode.y = mode.x * mode.turn_y + mode.y * mode.turn_x;
            mode.x = x;
            bar += mode.y;
        }
        ring_ *= ring_coef_;
        const float felt = strike_filter_.bandpass(white_noise(rng_)) * burst_;
        burst_ *= burst_coef_;
        return (static_cast<float>(bar) + felt) * envelope_.next(ring_) * velocity_ * kLevel;
    }

    static constexpr double kLn1000 = 6.907755278982137;
    static constexpr float kLevel = 0.090f;

    double sample_rate_ = 48000.0;
    double hz_ = 440.0;
    std::array<Mode, kModes> modes_{};
    bool struck_ = false;
    float ring_ = 0.0f, ring_coef_ = 1.0f;
    Svf strike_filter_;
    float burst_ = 0.0f, burst_coef_ = 0.0f;
    std::uint32_t rng_ = 1;
    float velocity_ = 0.0f;
    NoteEnvelope envelope_;
    OnsetGrain grain_;
    std::uint32_t seed_ = 1;
};

} // namespace chroma
