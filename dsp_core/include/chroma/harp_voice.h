#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <numbers>
#include <vector>

#include "chroma/instrument_voice.h"
#include "chroma/note_envelope.h"
#include "chroma/onset_grain.h"
#include "chroma/svf.h"
#include "chroma/voice_math.h"
#include "instrument_profiles.h"

namespace chroma {

// Cuerda pulsada (Karplus-Strong):
//   pulsación -> [ retardo entero -> paso bajo de un polo -> pasa-todo fraccionario ] en lazo
// La salida es la fuerza sobre el puente; la tabla armónica la aplica la capa.
class HarpVoice final : public IInstrumentVoice {
public:
    static constexpr int kLowestMidi = 36, kHighestMidi = 96;

    // Ajustado de oído: los graves duran hasta un 43 % más que lo medido, y desde Do5 nada.
    static double decay_scale(double hz) noexcept {
        return 0.7 + 0.3 * std::clamp(std::log2(hz / 130.8) / 2.0, 0.0, 1.0);
    }

    void prepare(double sample_rate) override {
        sample_rate_ = sample_rate;
        const double longest = sample_rate / midi_hz(kLowestMidi) + 4.0;
        std::size_t size = 64;
        while (static_cast<double>(size) < longest) size *= 2;
        line_.assign(size, 0.0f);
        envelope_.prepare(sample_rate);
        follower_coef_ = smoothing_coef(0.030, sample_rate);
        touch_filter_.set(380.0, 0.6, sample_rate);
        touch_coef_ = smoothing_coef(0.007, sample_rate);
    }

    void start(int midi, float velocity, std::uint64_t gate_samples, std::uint32_t seed) noexcept override {
        const double hz = midi_hz(std::clamp(midi, kLowestMidi, kHighestMidi));
        const double omega = 2.0 * std::numbers::pi * hz / sample_rate_;
        period_ = sample_rate_ / hz;

        // Amortiguamiento medido: la parte uniforme va en la ganancia del lazo. La que crece
        // con la frecuencia es la pérdida de un polo, 1/2 ln(1 + c sin^2(w/2)); de c sale p.
        const double slower = decay_scale(hz);
        loop_gain_ = static_cast<float>(std::exp(-slower * (kHarpDecayBase + kHarpDecayPerHz * hz) / hz));
        const double c = slower * kHarpDecayLoss * sample_rate_ * sample_rate_ /
                         (std::numbers::pi * std::numbers::pi * hz);
        const double b = 1.0 + 2.0 / c;
        const double pole = b - std::sqrt(b * b - 1.0);
        pole_ = static_cast<float>(pole);

        // El lazo completo debe durar un periodo exacto en la fundamental.
        const double filter_delay = std::atan2(pole * std::sin(omega), 1.0 - pole * std::cos(omega)) / omega;
        const double wanted = period_ - filter_delay;
        delay_ = static_cast<std::size_t>(wanted - 0.5);
        const double fraction = wanted - static_cast<double>(delay_); // En [0.5, 1.5)
        allpass_ = static_cast<float>(std::sin(0.5 * (1.0 - fraction) * omega) /
                                      std::sin(0.5 * (1.0 + fraction) * omega));

        std::fill(line_.begin(), line_.end(), 0.0f);
        write_ = 0;
        low_ = allpass_in_ = allpass_out_ = 0.0f;
        age_ = 0;
        follower_ = 1.0f;
        rng_ = noise_seed(seed);
        seed_ = seed;
        grain_.kill();
        touch_ = 0.0f;
        touch_filter_.reset();
        velocity_ = std::clamp(velocity, 0.0f, 1.0f);
        envelope_.start(0.0002, kDampSeconds / slower, gate_samples);
    }

    void touch(float amount) noexcept override { grain_.start(kHarpGrain, amount, seed_, sample_rate_); }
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
    float envelope() const noexcept override { return envelope_.level() * std::min(follower_, 1.0f); }

    void render_add(float* out, const float* expression, std::uint32_t frames) noexcept override {
        for (std::uint32_t i = 0; i < frames && !is_idle(); ++i) {
            // La posición del dedo queda decidida en el instante de pulsar.
            if (age_ == 0) pluck(expression[i]);
            if (!envelope_.is_idle()) out[i] += next_sample();
            if (grain_.active()) out[i] += grain_.next(expression[i]) * velocity_;
        }
    }

private:
    // Al soltar, la mano apaga la cuerda sin cortarla en seco.
    static constexpr double kDampSeconds = 0.16;
    static constexpr float kTouchLevel = 0.25f;

    static double midi_hz(int midi) noexcept { return 440.0 * std::exp2((midi - 69) / 12.0); }

    void pluck(float expression) noexcept {
        // De la posición medida (centro, redondo) hacia la tabla (nasal y brillante).
        const double near_table = expression * expression;
        const double position = std::clamp(
            kHarpPluckPosition + (0.20 - kHarpPluckPosition) * near_table + 0.012 * white_noise(rng_), 0.1, 0.5);
        position_ = static_cast<float>(position);
        finger_ = position * period_;
        // Yema blanda o tensa: redondea las esquinas del pulso. La caída media de agudos ya
        // está en la IR; aquí va la yema del dedo, más blanda cuanto más suave se toca.
        const double seconds = 0.0008 * std::pow(0.12, 0.6 * expression + 0.4 * velocity_);
        touch_ = kTouchLevel * (0.6f + 0.6f * expression);
        edge_ = std::max(2.0, std::min(seconds * sample_rate_, 0.8 * finger_));
        excited_samples_ = static_cast<std::uint32_t>(period_ + edge_) + 1;
    }

    // Escalón suavizado de 0 a 1 que empieza en t = 0.
    float step(double t) const noexcept {
        if (t <= 0.0) return 0.0f;
        if (t >= edge_) return 1.0f;
        return 0.5f - 0.5f * std::cos(std::numbers::pi_v<float> * static_cast<float>(t / edge_));
    }

    // Una vuelta de la onda de una cuerda pulsada: rectangular, de media cero y ciclo de
    // trabajo igual a la posición. Sus armónicos son sin(pi k posición) / k.
    float excitation() const noexcept {
        if (age_ >= excited_samples_) return 0.0f;
        const double t = age_;
        return (1.0f - position_) * step(t) - step(t - finger_) + position_ * step(t - period_);
    }

    float next_sample() noexcept {
        const std::size_t mask = line_.size() - 1;
        const float delayed = line_[(write_ - delay_) & mask];
        low_ = delayed + pole_ * (low_ - delayed);
        const float in = low_ * loop_gain_;
        allpass_out_ = allpass_ * (in - allpass_out_) + allpass_in_;
        allpass_in_ = in;
        const float string = allpass_out_ + excitation();
        line_[write_ & mask] = string;
        ++write_;
        ++age_;

        const float magnitude = std::abs(string);
        follower_ = std::max(magnitude * 1.5f, follower_ - follower_ * follower_coef_);
        // Roce del dedo: no entra en el lazo, solo golpea la tabla.
        const float touch = touch_filter_.bandpass(white_noise(rng_)) * touch_;
        touch_ -= touch_ * touch_coef_;
        return (string + touch) * envelope_.next(follower_) * velocity_;
    }

    double sample_rate_ = 48000.0;
    std::vector<float> line_;
    std::size_t write_ = 0, delay_ = 1;
    double period_ = 100.0, finger_ = 40.0, edge_ = 2.0;
    float position_ = 0.5f;
    float loop_gain_ = 0.0f, pole_ = 0.0f, low_ = 0.0f;
    float allpass_ = 0.0f, allpass_in_ = 0.0f, allpass_out_ = 0.0f;
    std::uint32_t age_ = 0, excited_samples_ = 0;
    float follower_ = 0.0f, follower_coef_ = 0.0f;
    Svf touch_filter_;
    float touch_ = 0.0f, touch_coef_ = 0.0f;
    std::uint32_t rng_ = 1;
    float velocity_ = 0.0f;
    NoteEnvelope envelope_;
    OnsetGrain grain_;
    std::uint32_t seed_ = 1;
};

} // namespace chroma
