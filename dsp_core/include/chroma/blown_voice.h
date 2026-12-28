#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <numbers>

#include "chroma/hand_voice.h"
#include "chroma/svf.h"
#include "chroma/voice_math.h"
#include "instrument_profiles.h"

namespace chroma {

// El clarinete soplado a mano. Es la caña y el tubo de ClarinetVoice (impares, pares según el registro, caña, agujeros
// y soplo), pero sin ataque, sostenido ni caída escritos: la presión del lápiz es el aire, muestra a muestra.
//   - Flojo, la caña apenas se mueve: un hilo casi puro, con aire alrededor. El aire va siempre con la nota, nunca solo.
//   - Fuerte, la caña se abre y crecen los armónicos. El tono baja apenas, como en uno real (kSagCents).
//   - Apretar de golpe desde el silencio es un golpe de lengua; a mitad de nota, un acento de aire. Despacio, nada.
//   - Al cambiar de nota solo se mueven los dedos: el aire sigue, sin glissando.
class BlownVoice final : public IHandVoice {
public:
    void prepare(double sample_rate) noexcept override {
        sample_rate_ = sample_rate;
        fade_step_ = static_cast<float>(1.0 / (0.005 * sample_rate));
        press_coef_ = smoothing_coef(0.009, sample_rate);
        settle_coef_ = smoothing_coef(0.070, sample_rate);
        rise_coef_ = smoothing_coef(0.008, sample_rate);
        fall_coef_ = smoothing_coef(0.032, sample_rate);
        ring_coef_ = smoothing_coef(0.036, sample_rate);
        close_coef_ = smoothing_coef(0.050, sample_rate);
        unlock_coef_ = smoothing_coef(0.090, sample_rate);
        fresh_coef_ = smoothing_coef(0.060, sample_rate);
        finger_coef_ = smoothing_coef(0.0025, sample_rate);
        yield_in_coef_ = smoothing_coef(0.003, sample_rate);
        yield_out_coef_ = smoothing_coef(0.016, sample_rate);
        vibrato_coef_ = smoothing_coef(0.45, sample_rate);
        // Un ruido lento, de desviación 1: el aire de unos pulmones nunca es una recta.
        wander_coef_ = smoothing_coef(0.080 / kControlInterval, sample_rate);
        wander_gain_ = std::numbers::sqrt3_v<float> * std::sqrt((2.0f - wander_coef_) / wander_coef_);
        kill();
    }

    // Los labios en la boquilla, todavía sin aire: el sonido lo traerá follow(). `velocity` no cuenta.
    void start(int midi, float /*velocity*/, std::uint64_t gate_samples, std::uint32_t seed) noexcept override {
        rng_ = noise_seed(seed);
        phase_ = 0.0;
        jitter_now_ = 0.0f;
        drift_phase_ = 0.5f + 0.499f * white_noise(rng_);
        drift_increment_ = static_cast<float>((0.40 + 0.15 * white_noise(rng_)) * kControlInterval / sample_rate_);
        vibrato_phase_ = 0.5f + 0.499f * white_noise(rng_);
        vibrato_increment_ = static_cast<float>(4.4 * (1.0 + 0.1 * white_noise(rng_)) * kControlInterval / sample_rate_);
        vibrato_rise_ = vibrato_ = 0.0f;
        wander_ = 0.0f;
        midi_ = target_midi_ = static_cast<float>(midi);
        note_ = midi;
        target_ = pressure_ = settled_ = level_ = lock_ = 0.0f;
        fresh_ = 1.0f;
        yield_ = yielding_ = 0.0f;
        envelope_ = 1.0f;
        attack_step_ = 0.0f;
        reed_state_ = 0.0f;
        even_filter_.reset();
        tone_holes_.reset();
        breath_filter_.reset();
        breath_top_.reset();
        control_count_ = 0;
        gain_ = -1.0f; // Aún sin calcular
        gate_ = std::max<std::uint64_t>(gate_samples, 1);
        stage_ = Stage::Blown;
    }

    void follow(float pressure, int midi) noexcept override {
        if (stage_ != Stage::Blown) return;
        target_ = hand_weight(pressure);
        if (midi == note_) return;
        const float leap = std::abs(static_cast<float>(midi - note_));
        note_ = midi;
        target_midi_ = static_cast<float>(midi);
        yield_ = std::min(1.0f, 0.45f + 0.04f * leap); // Más dedos y, en un salto grande, el portavoz
        vibrato_rise_ *= 0.3f;
        vibrato_ *= 0.5f;
    }

    // Justo tras start() y follow(): el aire ya venía, y la nota entra sin lengua.
    void soften(double attack_s) noexcept override {
        pressure_ = settled_ = target_;
        level_ = loudness(target_);
        lock_ = 1.0f;
        fresh_ = 0.0f;
        vibrato_rise_ = vibrato_ = 1.0f;
        envelope_ = 0.0f;
        attack_step_ = static_cast<float>(1.0 / (attack_s * sample_rate_));
    }
    void touch(float) noexcept override {} // La lengua ya sale de cómo se aprieta
    void release() noexcept override {     // Se acaba el aire
        if (is_held()) stage_ = Stage::Ringing;
    }
    void steal() noexcept override {
        if (stage_ != Stage::Idle) stage_ = Stage::Fading;
    }
    void kill() noexcept override {
        stage_ = Stage::Idle;
        envelope_ = 0.0f;
    }

    bool is_idle() const noexcept override { return stage_ == Stage::Idle; }
    bool is_held() const noexcept override { return stage_ == Stage::Blown; }
    bool is_fading() const noexcept override { return stage_ == Stage::Fading; }
    float envelope() const noexcept override { return envelope_ * level_; }

    // `expression` no cambia nada aquí: el timbre es de la presión del trazo.
    void render_add(float* out, const float* /*expression*/, std::uint32_t frames) noexcept override {
        for (std::uint32_t i = 0; i < frames && stage_ != Stage::Idle; ++i) out[i] += next_sample();
    }

private:
    enum class Stage : std::uint8_t { Idle, Blown, Ringing, Fading };
    static constexpr std::uint32_t kControlInterval = 16; // Contado desde el inicio de la nota

    static constexpr float kLevel = 0.30f;       // Con la misma mano, tan fuerte como el cello y la viola
    static constexpr float kFloor = 0.035f;      // Un roce ya suena
    static constexpr double kSagCents = 3.5;     // Lo que baja el tono a fondo. Más, y rozaría con el resto de la orquesta
    static constexpr float kThreadAir = 0.105f;  // El soplo alrededor del hilo, respecto a la nota
    static constexpr float kFullAir = 0.020f;    // Y a fondo, donde lo tapan los armónicos
    static constexpr float kTongue = 2.6f, kGust = 0.75f; // El de un golpe de lengua y el de un acento
    // Con la misma mano, un agudo se oye mucho más que un grave: se iguala, dejando 2 dB de cuesta hacia arriba. {nota, dB(A)}
    static constexpr std::array<std::array<float, 2>, 9> kEven{{{55, -1.0f}, {58, -1.95f}, {62, -2.85f}, {66, -4.2f}, {70, -5.7f}, {74, -6.6f}, {78, -7.35f}, {82, -7.95f}, {89, -8.5f}}};

    static double cents(double value) noexcept { return std::exp2(value / 1200.0); }
    static float loudness(float air) noexcept { return air > 0.0f ? kFloor + (1.0f - kFloor) * std::pow(air, 0.95f) : 0.0f; }

    void update_control() noexcept {
        const float bite = std::max(0.0f, pressure_ - settled_); // Lo que se acaba de apretar
        tongue_ = bite * bite * fresh_;
        gust_ = bite * (1.0f - fresh_);
        wander_ += wander_coef_ * (white_noise(rng_) - wander_);
        const float sway = wander_ * wander_gain_;
        goal_ = loudness(target_) * (1.0f + (0.030f - 0.015f * pressure_) * sway);
        lock_coef_ = smoothing_coef(0.012 + 0.13 * (1.0 - pressure_) * (1.0 - pressure_), sample_rate_);

        drift_phase_ += drift_increment_;
        if (drift_phase_ >= 1.0f) drift_phase_ -= 1.0f;
        vibrato_phase_ += vibrato_increment_;
        if (vibrato_phase_ >= 1.0f) vibrato_phase_ -= 1.0f;
        const double hz = 440.0 * std::exp2((midi_ - 69.0) / 12.0);
        const double bend = 1.2 * parabolic_sine(drift_phase_) + 1.6 * vibrato_ * parabolic_sine(vibrato_phase_) - kSagCents * pressure_ * pressure_
                            - 5.0 * (1.0 - lock_) - 4.0 * gust_; // La caña que se asienta entra algo baja
        increment_ = hz / sample_rate_ * cents(bend);
        jitter_ = static_cast<float>(cents(0.5 + 5.0 * (1.0 - lock_) + 5.0 * bite) - 1.0);

        // Cuánto se abre la caña. Lo mismo mueve los agujeros: con poco aire no pasa casi nada por encima de la fundamental.
        const double open = std::clamp(std::pow(static_cast<double>(pressure_), 0.85) + 0.35 * bite + 0.015 * sway, 0.0, 1.0);
        const auto between = [open](double soft, double hard) { return soft * std::pow(hard / soft, open); };
        const double reed_hz = between(std::max<double>(kClarinetReedSoftHz, 0.8 * hz), std::max(1.6 * kClarinetReedHardHz, 2.0 * hz));
        const double holes_hz = between(std::max(440.0, 1.35 * hz), std::max(3300.0, 3.0 * hz));
        reed_coef_ = static_cast<float>(1.0 - std::exp(-2.0 * std::numbers::pi * reed_hz / sample_rate_));
        tone_holes_.set(holes_hz, std::numbers::sqrt2 / 2.0, sample_rate_);
        // Chalumeau hasta Fa4 y clarino desde Si4, como en ClarinetVoice: arriba el tubo deja pasar los pares.
        const double clarino = std::clamp((midi_ - 65.0) / 6.0, 0.0, 1.0);
        even_filter_.set(hz * kClarinetEvenCornerLow * std::pow(kClarinetEvenCornerHigh / kClarinetEvenCornerLow, clarino) * (1.25 - 0.45 * open),
                         std::numbers::sqrt2 / 2.0, sample_rate_);
        breath_filter_.set(1150.0 + 500.0 * open, octaves_to_q(kClarinetBreathOctaves), sample_rate_);
        breath_top_.set(2300.0 + 1500.0 * open, 0.6, sample_rate_);

        even_mix_ = static_cast<float>(0.35 + 0.65 * open);

        // Lo que la caña y los agujeros le quitan a la fundamental se le devuelve: el volumen lo decide el aire, no la nota.
        const double reed = hz / reed_hz, holes = hz / holes_hz;
        const double through = 4.0 / std::numbers::pi / std::sqrt((1.0 + reed * reed) * (1.0 + holes * holes * holes * holes));
        const float gain = static_cast<float>(1.0 / through);
        if (gain_ < 0.0f) gain_ = gain;
        gain_step_ = (gain - gain_) / static_cast<float>(kControlInterval);
        even_ = kLevel * even_gain(kEven, midi_);
        const float thin = (1.0f - pressure_) * (1.0f - pressure_);
        air_ = kFullAir + (kThreadAir - kFullAir) * thin * thin;
    }

    void advance_stage() noexcept {
        switch (stage_) {
            case Stage::Blown:
                if (attack_step_ > 0.0f) {
                    envelope_ = std::min(1.0f, envelope_ + attack_step_);
                    if (envelope_ == 1.0f) attack_step_ = 0.0f;
                }
                if (--gate_ == 0) stage_ = Stage::Ringing;
                break;
            case Stage::Ringing: // La caña se cierra mientras se va: lo último es otra vez un hilo
                pressure_ -= pressure_ * close_coef_;
                envelope_ -= envelope_ * ring_coef_;
                if (envelope_ * level_ < 1.0e-4f) kill();
                break;
            case Stage::Fading:
                envelope_ -= fade_step_;
                if (envelope_ <= 0.0f) kill();
                break;
            case Stage::Idle:
                break;
        }
    }

    float next_sample() noexcept {
        advance_stage();
        if (stage_ == Stage::Idle) return 0.0f;
        if (stage_ == Stage::Blown) pressure_ += press_coef_ * (target_ - pressure_);
        settled_ += settle_coef_ * (pressure_ - settled_);
        midi_ += finger_coef_ * (target_midi_ - midi_);
        yield_ -= yield_out_coef_ * yield_;
        yielding_ += yield_in_coef_ * (yield_ - yielding_);
        vibrato_rise_ += vibrato_coef_ * (1.0f - vibrato_rise_);
        vibrato_ += vibrato_coef_ * (vibrato_rise_ - vibrato_);
        if (control_count_ == 0) update_control();
        control_count_ = (control_count_ + 1) % kControlInterval;
        gain_ += gain_step_;
        if (stage_ == Stage::Blown) level_ += (goal_ > level_ ? rise_coef_ : fall_coef_) * (goal_ - level_);
        // Sin aire la caña deja de vibrar y hay que volver a arrancarla; la lengua solo cuenta desde ahí.
        const bool blowing = target_ > 0.0f;
        lock_ += blowing ? lock_coef_ * (1.0f - lock_) : -unlock_coef_ * lock_;
        fresh_ += fresh_coef_ * ((blowing ? 0.0f : 1.0f) - fresh_);

        const double step = increment_ * (1.0 + jitter_now_);
        phase_ += step;
        if (phase_ >= 1.0) {
            phase_ -= 1.0;
            jitter_now_ = jitter_ * white_noise(rng_);
        }
        const auto width = static_cast<float>(step), at = static_cast<float>(phase_);
        const float first = poly_saw(at, width), second = poly_saw(at < 0.5f ? at + 0.5f : at - 0.5f, width);
        // La diferencia de dos sierras opuestas deja los impares; la suma, los pares.
        const float source = (first - second) + even_mix_ * even_filter_.highpass(first + second);
        reed_state_ += reed_coef_ * (source - reed_state_);
        const float tone = tone_holes_.lowpass(reed_state_) * gain_ * lock_ * (1.0f - 0.26f * yielding_);

        // El aire pasa cuando la caña se abre, una vez por vuelta: así suena dentro de la nota y no encima.
        const float slit = 1.0f - 0.75f * pressure_ * (0.5f + 0.5f * parabolic_sine(at));
        const float hiss = breath_top_.lowpass(breath_filter_.bandpass(white_noise(rng_))) * kHiss;
        const float air = hiss * slit * (air_ * (0.10f + 0.90f * lock_) + kTongue * tongue_ + kGust * gust_ * gust_ + 0.03f * yielding_ * pressure_);
        return (tone + air) * level_ * envelope_ * even_;
    }

    static constexpr float kHiss = 4.0f; // Lleva el soplo filtrado a un RMS cercano al de la nota

    double sample_rate_ = 48000.0;
    double phase_ = 0.0, increment_ = 0.0;
    float midi_ = 69.0f, target_midi_ = 69.0f; // Los dedos, en semitonos
    int note_ = 69;
    float target_ = 0.0f, pressure_ = 0.0f, settled_ = 0.0f; // El aire
    float goal_ = 0.0f, level_ = 0.0f;  // Volumen que pide y el que ya tiene
    float lock_ = 0.0f;                 // Cuánto vibra ya la caña
    float fresh_ = 1.0f;                // Cerca de 1, la nota está empezando
    float tongue_ = 0.0f, gust_ = 0.0f;
    float yield_ = 0.0f, yielding_ = 0.0f;
    float wander_ = 0.0f, wander_coef_ = 1.0f, wander_gain_ = 1.0f;
    float drift_phase_ = 0.0f, drift_increment_ = 0.0f;
    float vibrato_phase_ = 0.0f, vibrato_increment_ = 0.0f, vibrato_rise_ = 0.0f, vibrato_ = 0.0f;
    float jitter_ = 0.0f, jitter_now_ = 0.0f;
    float gain_ = 1.0f, gain_step_ = 0.0f, even_ = 0.0f, even_mix_ = 0.0f, air_ = 0.0f;
    float envelope_ = 0.0f, attack_step_ = 0.0f;
    float press_coef_ = 1.0f, settle_coef_ = 1.0f, rise_coef_ = 1.0f, fall_coef_ = 1.0f, ring_coef_ = 1.0f, close_coef_ = 1.0f;
    float lock_coef_ = 1.0f, unlock_coef_ = 1.0f, fresh_coef_ = 1.0f, finger_coef_ = 1.0f, yield_in_coef_ = 1.0f, yield_out_coef_ = 1.0f;
    float vibrato_coef_ = 1.0f, fade_step_ = 1.0f;
    Svf even_filter_, tone_holes_, breath_filter_, breath_top_;
    float reed_state_ = 0.0f, reed_coef_ = 1.0f;
    std::uint32_t control_count_ = 0, rng_ = 1;
    std::uint64_t gate_ = 1;
    Stage stage_ = Stage::Idle;
};

} // namespace chroma
