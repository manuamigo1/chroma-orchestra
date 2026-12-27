#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <numbers>

#include "chroma/instrument_voice.h"
#include "chroma/onset_grain.h"
#include "chroma/svf.h"
#include "chroma/voice_math.h"

namespace chroma {

// Un intérprete de la sección: desafinación fija y nivel de su sierra.
struct Player {
    float cents;
    float gain;
};

struct BowedStringPreset {
    std::array<Player, 3> section;
    float drift_cents; // Micro-deriva lenta e independiente de cada intérprete

    // Corte del paso bajo del arco, en múltiplos de la fundamental: arco sin
    // apoyo y arco a fondo. Nunca supera bow_max_hz.
    float bow_track_soft;
    float bow_track_hard;
    float bow_max_hz;

    float rosin_level; // Fricción sostenida respecto a la cuerda
    float rosin_bite;  // Refuerzo de la fricción en el ataque
    float rosin_hz;

    float attack_s;
    float release_s;
    float grab_cents; // Desafinación inicial al agarrar la cuerda
    float vibrato_hz;
    float vibrato_cents;
    int lowest_midi;
    int highest_midi;
    float level = 0.22f;
    GrainShape grain = kViolaGrain;
};

// Viola: Do3 a Mi6. Aquí solo está el arco; la caja es kViolaBodyIR y la aplica
// la capa, una vez para todas sus voces.
//
// Los laterales suman menos que el centro (0.9 < 1) a propósito: así el batido
// nunca anula la fundamental y la afinación media es exactamente la del centro.
inline constexpr BowedStringPreset kViola{
    .section = {{{0.0f, 1.0f}, {-5.5f, 0.45f}, {6.2f, 0.45f}}},
    .drift_cents = 1.5f,
    // La caída de agudos de la caja ya está en la IR. Con el arco a fondo el filtro
    // casi no actúa; más cerrado la aplicaría dos veces.
    .bow_track_soft = 4.0f,
    .bow_track_hard = 25.0f,
    .bow_max_hz = 16000.0f,
    .rosin_level = 0.05f,
    .rosin_bite = 14.0f,
    .rosin_hz = 2500.0f,
    .attack_s = 0.070f,
    .release_s = 0.060f,
    .grab_cents = 10.0f,
    .vibrato_hz = 5.4f,
    .vibrato_cents = 11.0f,
    .lowest_midi = 48,
    .highest_midi = 88,
};

// Cello: Do2 a Mi5, con el mismo arco que la viola. La caja (dos modos
// graves y kCelloBodyIR) la aplica la capa. Cuerdas más largas y pesadas: arranca más despacio,
// vibra más lento y la resina se oye más que en la viola.
inline constexpr BowedStringPreset kCello{
    .section = {{{0.0f, 1.0f}, {-4.5f, 0.45f}, {5.1f, 0.45f}}},
    .drift_cents = 1.3f,
    // Ajustado de oído: igualar los 2-4 kHz de las muestras a base de sierra suena a
    // zumbido de sinte. La cuerda se queda más oscura y la presencia la pone la resina.
    .bow_track_soft = 5.0f,
    .bow_track_hard = 26.0f,
    .bow_max_hz = 2600.0f,
    .rosin_level = 0.10f,
    .rosin_bite = 19.0f,
    .rosin_hz = 2300.0f,
    .attack_s = 0.085f,
    .release_s = 0.080f,
    .grab_cents = 9.0f,
    .vibrato_hz = 5.0f,
    .vibrato_cents = 9.0f,
    .lowest_midi = 35, // Si1: la cuarta cuerda, medio tono más baja
    .highest_midi = 76,
    .grain = kCelloGrain,
};

// Pequeña sección de cuerda frotada:
//   3 sierras PolyBLEP desafinadas -> paso bajo del arco (2 polos, sigue la nota)
//   + resina modulada por la cuerda -> envolvente.
class BowedStringVoice : public IInstrumentVoice {
public:
    explicit BowedStringVoice(const BowedStringPreset& preset = kViola) noexcept : preset_(preset) {}

    // Preset de las notas que se inicien con start(midi, ...).
    void set_preset(const BowedStringPreset& preset) noexcept { preset_ = preset; }

    void prepare(double sample_rate) noexcept override {
        sample_rate_ = sample_rate;
        stage_ = Stage::Idle;
        grain_.kill();
        fade_step_ = static_cast<float>(1.0 / (0.005 * sample_rate));
    }

    void start(int midi, float velocity, std::uint64_t gate_samples, std::uint32_t seed) noexcept override {
        start(preset_, midi, velocity, gate_samples, seed);
    }

    // `seed` fija el ruido y las pequeñas diferencias de vibrato y agarre entre
    // voces, de modo que el render es reproducible.
    void start(const BowedStringPreset& preset, int midi, float velocity, std::uint64_t gate_samples,
               std::uint32_t seed) noexcept {
        rng_ = (seed * 2654435761u) | 1u; // xorshift no admite estado 0

        const double hz = 440.0 * std::exp2((midi - 69) / 12.0);
        base_increment_ = hz / sample_rate_;
        for (std::size_t i = 0; i < players_.size(); ++i) {
            Oscillator& player = players_[i];
            player.gain = preset.section[i].gain;
            player.ratio = std::exp2(preset.section[i].cents / 1200.0);
            player.phase = 0.5 + 0.499 * noise();
            player.drift_phase = 0.5f + 0.499f * noise();
            // De 0.15 a 0.45 Hz: cada intérprete deriva a su propio ritmo.
            player.drift_increment =
                static_cast<float>((0.30 + 0.15 * noise()) * kControlInterval / sample_rate_);
        }
        drift_depth_ = cents_to_ratio(preset.drift_cents);
        vibrato_phase_ = 0.5f + 0.499f * noise();
        vibrato_increment_ =
            static_cast<float>(preset.vibrato_hz / sample_rate_) * (1.0f + 0.07f * noise());
        vibrato_depth_ = cents_to_ratio(preset.vibrato_cents) * (1.0f + 0.15f * noise());
        vibrato_amount_ = 0.0f;
        vibrato_coef_ = smoothing(0.25);
        // Con tau = 12 ms, a los 35 ms queda ~5 % del agarre (medio cent).
        grab_ = -cents_to_ratio(preset.grab_cents) * (1.0f + 0.2f * noise());
        grab_coef_ = smoothing(0.012);

        bow_filter_.reset();
        bow_soft_hz_ = preset.bow_track_soft * hz;
        bow_range_hz_ = (preset.bow_track_hard - preset.bow_track_soft) * hz;
        bow_max_hz_ = preset.bow_max_hz;
        control_count_ = 0;

        rosin_filter_.set(preset.rosin_hz, 1.5, sample_rate_); // Banda de ~1.8 a 3.5 kHz
        rosin_filter_.reset();
        rosin_level_ = preset.rosin_level;
        // Junto con la rampa del ataque, la fricción alcanza su pico hacia los 40 ms.
        bite_ = preset.rosin_bite;
        bite_coef_ = smoothing(0.030);
        friction_ = 0.0f;
        friction_coef_ = static_cast<float>(
            1.0 - std::exp(-2.0 * std::numbers::pi * std::min(3.0 * base_increment_, 0.25)));

        grain_.kill();
        grain_shape_ = preset.grain;
        seed_ = seed;

        gain_ = preset.level * std::clamp(velocity, 0.0f, 1.0f);
        attack_step_ = static_cast<float>(1.0 / (preset.attack_s * sample_rate_));
        release_coef_ = smoothing(preset.release_s);
        gate_ = std::max<std::uint64_t>(gate_samples, 1);
        envelope_ = 0.0f;
        stage_ = Stage::Attack;
    }

    void soften(double attack_s) noexcept override { // El arco ya venía en la cuerda: sin mordida
        attack_step_ = static_cast<float>(1.0 / (attack_s * sample_rate_));
        bite_ = 0.0f;
        grab_ = 0.0f;
    }
    void touch(float amount) noexcept override { grain_.start(grain_shape_, amount, seed_, sample_rate_); }
    void release() noexcept override {
        if (is_held()) stage_ = Stage::Release;
    }
    // Apagado rápido (5 ms) para el robo de voces.
    void steal() noexcept override {
        if (stage_ != Stage::Idle) stage_ = Stage::Fade;
        grain_.fade();
    }

    // Corte inmediato: solo si ya no se oye, p. ej. al terminar el fundido de su capa.
    void kill() noexcept override {
        stage_ = Stage::Idle;
        envelope_ = 0.0f;
        grain_.kill();
    }

    // El roce no sigue a la envolvente: en una nota robada al nacer puede durar unos milisegundos más.
    bool is_idle() const noexcept override { return stage_ == Stage::Idle && !grain_.active(); }
    bool is_held() const noexcept override { return stage_ == Stage::Attack || stage_ == Stage::Sustain; }
    bool is_fading() const noexcept override { return stage_ == Stage::Fade || (stage_ == Stage::Idle && grain_.active()); }
    float envelope() const noexcept override { return envelope_; }

    // `expression` en [0, 1], ya suavizada y con un valor por muestra: aquí solo
    // cambia el timbre (presión del arco); el volumen lo aplica la capa.
    void render_add(float* out, const float* expression, std::uint32_t frames) noexcept override {
        for (std::uint32_t i = 0; i < frames && !is_idle(); ++i) {
            if (stage_ != Stage::Idle) out[i] += next_sample(expression[i]);
            if (!grain_.active()) continue;
            // El arco agarra y suelta la cuerda una vez por vuelta: el roce late con la nota, no es un soplo.
            const float slip = 1.0f - static_cast<float>(players_[0].phase);
            out[i] += grain_.next(expression[i]) * (0.35f + 1.6f * slip * slip) * gain_;
        }
    }

private:
    enum class Stage : std::uint8_t { Idle, Attack, Sustain, Release, Fade };

    // Cada cuántas muestras se actualizan la deriva y el paso bajo del arco. Se
    // cuenta desde el inicio de la nota: no depende del tamaño de bloque.
    static constexpr std::uint32_t kControlInterval = 16;

    struct Oscillator {
        double phase = 0.0;
        double ratio = 1.0;   // Desafinación fija
        double current = 1.0; // Desafinación con la deriva incluida
        float gain = 0.0f;
        float drift_phase = 0.0f, drift_increment = 0.0f;
    };

    float smoothing(double seconds) const noexcept {
        return static_cast<float>(1.0 - std::exp(-1.0 / (seconds * sample_rate_)));
    }

    static float cents_to_ratio(float cents) noexcept {
        return static_cast<float>(std::exp2(cents / 1200.0) - 1.0);
    }

    float noise() noexcept { return white_noise(rng_); }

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

    double next_increment() noexcept {
        // El vibrato entra poco a poco, como al asentar la nota.
        vibrato_amount_ += vibrato_coef_ * (1.0f - vibrato_amount_);
        vibrato_phase_ += vibrato_increment_;
        if (vibrato_phase_ >= 1.0f) vibrato_phase_ -= 1.0f;
        grab_ -= grab_ * grab_coef_;
        return base_increment_ *
               (1.0 + vibrato_depth_ * vibrato_amount_ * parabolic_sine(vibrato_phase_) + grab_);
    }

    void update_control(float expression) noexcept {
        for (auto& player : players_) {
            player.drift_phase += player.drift_increment;
            if (player.drift_phase >= 1.0f) player.drift_phase -= 1.0f;
            player.current =
                player.ratio * (1.0 + drift_depth_ * parabolic_sine(player.drift_phase));
        }
        const double cutoff = bow_soft_hz_ + bow_range_hz_ * (envelope_ * expression);
        bow_filter_.set(std::min(cutoff, bow_max_hz_), 0.6, sample_rate_);
    }

    float next_sample(float expression) noexcept {
        advance_envelope();
        if (control_count_ == 0) update_control(expression);
        control_count_ = (control_count_ + 1) % kControlInterval;

        const double increment = next_increment();
        float string = 0.0f;
        for (auto& player : players_) {
            const double step = increment * player.current;
            player.phase += step;
            if (player.phase >= 1.0) player.phase -= 1.0;
            string += player.gain *
                      poly_saw(static_cast<float>(player.phase), static_cast<float>(step));
        }

        // La resina se oye cuando la cuerda desliza: su amplitud sigue, suavizada,
        // a la propia oscilación.
        friction_ += friction_coef_ * (std::abs(string) - friction_);
        bite_ -= bite_ * bite_coef_;
        const float rosin = rosin_filter_.bandpass(noise()) * rosin_level_ * (1.0f + bite_) *
                            (0.15f + 1.4f * friction_);

        return (bow_filter_.lowpass(string) + rosin) * envelope_ * gain_;
    }

    BowedStringPreset preset_;
    double sample_rate_ = 48000.0;
    double base_increment_ = 0.0;
    std::array<Oscillator, 3> players_{};
    float drift_depth_ = 0.0f;
    float vibrato_phase_ = 0.0f, vibrato_increment_ = 0.0f, vibrato_depth_ = 0.0f;
    float vibrato_amount_ = 0.0f, vibrato_coef_ = 0.0f;
    float grab_ = 0.0f, grab_coef_ = 0.0f;
    Svf bow_filter_;
    double bow_soft_hz_ = 0.0, bow_range_hz_ = 0.0, bow_max_hz_ = 0.0;
    std::uint32_t control_count_ = 0;
    Svf rosin_filter_;
    float rosin_level_ = 0.0f;
    float bite_ = 0.0f, bite_coef_ = 0.0f;
    float friction_ = 0.0f, friction_coef_ = 0.0f;
    std::uint32_t rng_ = 1;
    float gain_ = 0.0f;
    float envelope_ = 0.0f, attack_step_ = 0.0f, release_coef_ = 0.0f, fade_step_ = 0.0f;
    std::uint64_t gate_ = 0;
    Stage stage_ = Stage::Idle;
    OnsetGrain grain_;
    GrainShape grain_shape_ = kViolaGrain;
    std::uint32_t seed_ = 1;
};

class CelloVoice final : public BowedStringVoice {
public:
    CelloVoice() noexcept : BowedStringVoice(kCello) {}
};

} // namespace chroma
