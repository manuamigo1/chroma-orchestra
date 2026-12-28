#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

#include "chroma/bowed_string_voice.h"
#include "chroma/instrument_voice.h"
#include "chroma/svf.h"
#include "chroma/voice_math.h"

namespace chroma {

// Una cuerda frotada a mano. No tiene ataque, sostenido ni caída escritos: todo sale de la presión, muestra a muestra. Es la
// cuerda del cello (tres sierras, paso bajo del arco y resina; la caja la pone la capa) con otra forma de excitarla:
//   - Más presión no es solo más volumen: abre los armónicos altos mucho más deprisa que la fundamental.
//   - Apenas apoyado, el arco sopla: poca cuerda y resina suelta, como aire. A fondo, la resina se agarra a la cuerda y raspa
//     una vez por vuelta, y el periodo tiembla.
//   - La cuerda tarda en arrancar tanto más cuanto más flojo se la toca. Apretar de golpe muerde, también a mitad de nota.
//   - Al cambiar de nota, el dedo cae: la cuerda cede un instante, el arco no se levanta y el vibrato vuelve a empezar.
class BowVoice final : public IInstrumentVoice {
public:
    void prepare(double sample_rate) noexcept override {
        sample_rate_ = sample_rate;
        fade_step_ = static_cast<float>(1.0 / (0.005 * sample_rate));
        press_coef_ = smoothing_coef(0.009, sample_rate);
        settle_coef_ = smoothing_coef(0.070, sample_rate);
        rise_coef_ = smoothing_coef(0.008, sample_rate);
        fall_coef_ = smoothing_coef(0.045, sample_rate);
        ring_coef_ = smoothing_coef(0.085, sample_rate);
        lift_coef_ = smoothing_coef(0.012, sample_rate);
        finger_coef_ = smoothing_coef(0.006, sample_rate);
        yield_in_coef_ = smoothing_coef(0.004, sample_rate);
        yield_out_coef_ = smoothing_coef(0.022, sample_rate);
        vibrato_coef_ = smoothing_coef(0.20, sample_rate);
        kill();
    }

    // El arco se posa en la cuerda, todavía sin apretar: el sonido lo traerá follow(). `velocity` no cuenta.
    void start(int midi, float /*velocity*/, std::uint64_t gate_samples, std::uint32_t seed) noexcept override {
        rng_ = noise_seed(seed);
        for (std::size_t i = 0; i < players_.size(); ++i) {
            Player& player = players_[i];
            player.phase = 0.5 + 0.499 * noise();
            player.drift_phase = 0.5f + 0.499f * noise();
            player.drift_increment = static_cast<float>((0.30 + 0.15 * noise()) * kControlInterval / sample_rate_);
            player.sway_phase = 0.5f + 0.499f * noise();
            player.sway_increment = static_cast<float>((0.9 + 0.5 * noise()) * kControlInterval / sample_rate_);
            player.jitter = 0.0f;
        }
        midi_ = target_midi_ = static_cast<float>(midi);
        note_ = midi;
        vibrato_phase_ = 0.5f + 0.499f * noise();
        vibrato_pace_ = 1.0f + 0.07f * noise();
        vibrato_rise_ = vibrato_ = 0.0f;
        target_ = pressure_ = settled_ = level_ = lock_ = 0.0f;
        yield_ = yielding_ = 0.0f;
        friction_ = 0.0f;
        contact_ = 1.0f;
        envelope_ = 1.0f;
        attack_step_ = 0.0f;
        control_count_ = 0;
        string_filter_.reset();
        rosin_filter_.reset();
        tilt_state_ = 0.0f;
        gate_ = std::max<std::uint64_t>(gate_samples, 1);
        stage_ = Stage::Bowed;
    }

    // La mano: dónde está el dedo y cuánto aprieta el arco. Con presión 0 el arco se separa de la cuerda, sin soltar la nota.
    void follow(float pressure, int midi) noexcept {
        if (stage_ != Stage::Bowed) return;
        target_ = weight(pressure);
        if (midi == note_) return;
        const float leap = std::abs(static_cast<float>(midi - note_));
        note_ = midi;
        target_midi_ = static_cast<float>(midi);
        yield_ = std::min(1.0f, 0.55f + 0.05f * leap); // Un salto cambia de cuerda
        vibrato_rise_ *= 0.15f;
        vibrato_ *= 0.35f;
    }

    // Justo tras start() y follow(): el arco ya venía apretando, y entra sin mordida.
    void soften(double attack_s) noexcept override {
        pressure_ = settled_ = target_;
        level_ = loudness(target_);
        lock_ = 1.0f;
        vibrato_rise_ = vibrato_ = 1.0f;
        envelope_ = 0.0f;
        attack_step_ = static_cast<float>(1.0 / (attack_s * sample_rate_));
    }
    void touch(float) noexcept override {} // El roce ya sale de cómo se aprieta
    void release() noexcept override { // El arco se va y la cuerda se queda sonando un momento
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
    bool is_held() const noexcept override { return stage_ == Stage::Bowed; }
    bool is_fading() const noexcept override { return stage_ == Stage::Fading; }
    float envelope() const noexcept override { return envelope_ * level_; }
    int note() const noexcept { return note_; }

    // `expression` no cambia nada aquí: el timbre es de la presión del trazo.
    void render_add(float* out, const float* /*expression*/, std::uint32_t frames) noexcept override {
        for (std::uint32_t i = 0; i < frames && stage_ != Stage::Idle; ++i) out[i] += next_sample();
    }

private:
    enum class Stage : std::uint8_t { Idle, Bowed, Ringing, Fading };
    static constexpr std::uint32_t kControlInterval = 16; // Contado desde el inicio de la nota

    struct Player {
        double phase = 0.0;
        double current = 1.0;     // Desafinación con su deriva
        float gain = 0.0f;        // Con su balanceo
        float jitter = 0.0f;      // Lo que se aparta esta vuelta de la cuerda
        float drift_phase = 0.0f, drift_increment = 0.0f;
        float sway_phase = 0.0f, sway_increment = 0.0f;
    };

    // Los laterales, muy por debajo de los de la sección: baten con el central y moverían el nivel, que aquí es de la mano.
    static constexpr std::array<float, 3> kCents{0.0f, -4.5f, 5.1f};
    static constexpr std::array<float, 3> kGains{1.0f, 0.16f, 0.16f};
    static constexpr float kLevel = 0.29f;    // Con 0,83 de presión, casi como el cello que toca solo
    static constexpr float kEasy = 0.4f;      // Lo que pesa la mano al rozar; con 1, lo mismo que el lápiz
    static constexpr float kFloor = 0.05f;    // Un roce ya suena, 26 dB por debajo de apretar a fondo
    static constexpr float kRosin = 0.10f;    // Como en kCello
    static constexpr float kBite = 15.0f;     // Resina de más mientras se aprieta de golpe
    static constexpr float kBreath = 0.045f;  // La que se oye con el arco casi en el aire
    static constexpr double kOpenSoft = 1.9, kOpenHard = 26.0; // Corte del arco, en múltiplos de la fundamental
    static constexpr double kTiltSoft = 1.3, kTiltHard = 40.0; // El polo que lo oscurece del todo con poca presión
    // Una cuerda grave y floja se oye por sus armónicos: por debajo de aquí no se cierra más.
    static constexpr double kLeastOpenHz = 340.0, kLeastTiltHz = 230.0;
    static constexpr double kMostHz = 2600.0; // Como en kCello: por encima, la presencia la pone la resina

    // La caja realza unas notas más que otras, hasta 8 dB. En un patrón es carácter; en una frase a mano el nivel lo pone la
    // presión, así que se le quita casi todo. {nota, dB}, medido con la caja puesta.
    static constexpr std::array<std::array<float, 2>, 9> kEven{{{36, 0}, {49, 0}, {51, -2.5f}, {53, -3.5f}, {55, -2.5f}, {58, -2.0f}, {60, -1.5f}, {62, -5.5f}, {64, -6.5f}}};
    static float evenness(float midi) noexcept {
        std::size_t i = 1;
        while (i + 1 < kEven.size() && midi > kEven[i][0]) ++i;
        const auto& [low, from] = kEven[i - 1];
        const auto& [high, to] = kEven[i];
        const float t = std::clamp((midi - low) / (high - low), 0.0f, 1.0f);
        return std::pow(10.0f, (from + t * (to - from)) / 20.0f);
    }

    float noise() noexcept { return white_noise(rng_); }
    static double cents(double value) noexcept { return std::exp2(value / 1200.0); }
    // Del lápiz al arco. El lápiz llega arriba con poca fuerza: así el fuerte se guarda para el final, y volumen, timbre y
    // mordida van juntos. Abajo es casi una recta, para que un roce siga sonando. 0 y 1 no se mueven.
    static float weight(float pen) noexcept { return pen * (kEasy + (1.0f - kEasy) * pen); }
    static float loudness(float pressure) noexcept {
        return pressure > 0.0f ? kFloor + (1.0f - kFloor) * std::pow(pressure, 0.95f) : 0.0f;
    }

    void update_control() noexcept {
        // Lo que se acaba de apretar: sube en unos milisegundos y se olvida en menos de una décima.
        bite_ = std::max(0.0f, pressure_ - settled_);
        goal_ = loudness(target_);
        lock_coef_ = smoothing_coef(0.016 + 0.13 * (1.0 - pressure_) * (1.0 - pressure_), sample_rate_);

        const double hz = 440.0 * std::exp2((midi_ - 69.0) / 12.0);
        vibrato_phase_ += static_cast<float>((4.7 + 0.7 * pressure_) * vibrato_pace_ * kControlInterval / sample_rate_);
        if (vibrato_phase_ >= 1.0f) vibrato_phase_ -= 1.0f;
        const double bend = vibrato_ * (4.0 + 8.0 * pressure_) * parabolic_sine(vibrato_phase_) // Más intensidad, más vibrato
                            - 10.0 * bite_ - 2.5 * pressure_ * pressure_;                       // El arco pesado tira de la cuerda
        increment_ = hz / sample_rate_ * cents(bend);
        for (std::size_t i = 0; i < players_.size(); ++i) {
            Player& player = players_[i];
            player.drift_phase += player.drift_increment;
            if (player.drift_phase >= 1.0f) player.drift_phase -= 1.0f;
            player.sway_phase += player.sway_increment;
            if (player.sway_phase >= 1.0f) player.sway_phase -= 1.0f;
            player.current = cents(kCents[i] + 1.3 * parabolic_sine(player.drift_phase));
            player.gain = kGains[i] * (1.0f + (0.10f - 0.05f * pressure_) * parabolic_sine(player.sway_phase));
        }
        even_ = kLevel * evenness(midi_);
        // Una cuerda que arranca o que se aprieta de más no da dos vueltas iguales.
        jitter_ = static_cast<float>(cents(1.2 + 14.0 * bite_ + 6.0 * (1.0 - lock_) + 7.0 * std::max(0.0f, pressure_ - 0.75f)) - 1.0);

        const double open = std::min(1.0, std::pow(static_cast<double>(pressure_), 0.9) + 0.30 * bite_) * (0.45 + 0.55 * contact_);
        const double most = std::max(kMostHz, 9.0 * hz);
        const double soft = std::max(kOpenSoft * hz, kLeastOpenHz), hard = std::max(kOpenHard * hz, 2400.0);
        string_filter_.set(std::min(soft * std::pow(hard / soft, open), most), 0.6, sample_rate_);
        const double dull = std::max(kTiltSoft * hz, kLeastTiltHz), clear = std::max(kTiltHard * hz, 4500.0);
        const double tilt = std::min(dull * std::pow(clear / dull, open), 0.4 * sample_rate_);
        tilt_coef_ = static_cast<float>(1.0 - std::exp(-2.0 * std::numbers::pi * tilt / sample_rate_));
        rosin_filter_.set(1750.0 + 700.0 * pressure_, 1.3, sample_rate_);
        friction_coef_ = static_cast<float>(1.0 - std::exp(-2.0 * std::numbers::pi * std::min(3.0 * hz / sample_rate_, 0.25)));
    }

    void advance_stage() noexcept {
        switch (stage_) {
            case Stage::Bowed:
                if (attack_step_ > 0.0f) {
                    envelope_ = std::min(1.0f, envelope_ + attack_step_);
                    if (envelope_ == 1.0f) attack_step_ = 0.0f;
                }
                if (--gate_ == 0) stage_ = Stage::Ringing;
                break;
            case Stage::Ringing:
                contact_ -= contact_ * lift_coef_;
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
        if (stage_ == Stage::Bowed) pressure_ += press_coef_ * (target_ - pressure_);
        settled_ += settle_coef_ * (pressure_ - settled_);
        midi_ += finger_coef_ * (target_midi_ - midi_);
        yield_ -= yield_out_coef_ * yield_;
        yielding_ += yield_in_coef_ * (yield_ - yielding_);
        vibrato_rise_ += vibrato_coef_ * (1.0f - vibrato_rise_);
        vibrato_ += vibrato_coef_ * (vibrato_rise_ - vibrato_);
        if (control_count_ == 0) update_control();
        control_count_ = (control_count_ + 1) % kControlInterval;
        if (stage_ == Stage::Bowed) level_ += (goal_ > level_ ? rise_coef_ : fall_coef_) * (goal_ - level_);
        // Sin arco, la cuerda deja de estar agarrada y tiene que volver a arrancar.
        lock_ += (goal_ > 0.0f ? lock_coef_ : fall_coef_) * ((goal_ > 0.0f ? 1.0f : 0.0f) - lock_);

        float string = 0.0f;
        for (auto& player : players_) {
            const double step = increment_ * player.current * (1.0 + player.jitter);
            player.phase += step;
            if (player.phase >= 1.0) {
                player.phase -= 1.0;
                player.jitter = jitter_ * noise();
            }
            string += player.gain * poly_saw(static_cast<float>(player.phase), static_cast<float>(step));
        }
        friction_ += friction_coef_ * (std::abs(string) - friction_);
        tilt_state_ += tilt_coef_ * (string_filter_.lowpass(string) - tilt_state_);
        const float sounding = level_ * lock_ * (1.0f - 0.38f * yielding_);

        // Suelta, la resina sopla; agarrada, raspa justo cuando la cuerda se escapa.
        const float slip = 1.0f - static_cast<float>(players_[0].phase);
        const float grip = std::min(1.0f, pressure_ + bite_);
        const float scrape = 1.0f - grip + grip * (0.30f + 1.75f * slip * slip);
        const float touching = goal_ > 0.0f || level_ > 1.0e-3f ? contact_ : 0.0f;
        const float amount = level_ * (0.65f + 1.4f * pressure_ * pressure_ + kBite * bite_ + 1.6f * yielding_) + kBreath * std::min(1.0f, 20.0f * level_) * (1.0f - pressure_);
        const float rosin = rosin_filter_.bandpass(noise()) * kRosin * amount * touching * scrape * (0.15f + 1.4f * friction_);

        return (tilt_state_ * sounding + rosin) * envelope_ * even_;
    }

    double sample_rate_ = 48000.0;
    std::array<Player, 3> players_{};
    double increment_ = 0.0;
    float midi_ = 57.0f, target_midi_ = 57.0f; // El dedo, en semitonos
    int note_ = 57;
    float target_ = 0.0f, pressure_ = 0.0f, settled_ = 0.0f, bite_ = 0.0f;
    float goal_ = 0.0f, level_ = 0.0f; // Volumen que pide la presión y el que ya tiene la cuerda
    float lock_ = 0.0f;                // Cuánto ha agarrado el arco a la cuerda
    float yield_ = 0.0f, yielding_ = 0.0f;
    float vibrato_phase_ = 0.0f, vibrato_pace_ = 1.0f, vibrato_rise_ = 0.0f, vibrato_ = 0.0f;
    float even_ = kLevel;              // Nivel de la nota
    float jitter_ = 0.0f, friction_ = 0.0f, friction_coef_ = 0.0f;
    float contact_ = 0.0f, envelope_ = 0.0f, attack_step_ = 0.0f;
    float press_coef_ = 1.0f, settle_coef_ = 1.0f, rise_coef_ = 1.0f, fall_coef_ = 1.0f, lock_coef_ = 1.0f, ring_coef_ = 1.0f;
    float lift_coef_ = 1.0f, finger_coef_ = 1.0f, yield_in_coef_ = 1.0f, yield_out_coef_ = 1.0f, vibrato_coef_ = 1.0f, fade_step_ = 1.0f;
    Svf string_filter_, rosin_filter_;
    float tilt_state_ = 0.0f, tilt_coef_ = 1.0f;
    std::uint32_t control_count_ = 0, rng_ = 1;
    std::uint64_t gate_ = 1;
    Stage stage_ = Stage::Idle;
};

} // namespace chroma
