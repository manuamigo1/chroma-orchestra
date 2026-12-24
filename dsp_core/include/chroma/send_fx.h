#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <vector>

#include "chroma/lfo.h"
#include "chroma/svf.h"

namespace chroma {

// Los tres matices que se pintan sobre un trazo: Agua, Eco y Brisa. Cada uno es un bus global al que
// las capas envían (LayerModulation::send_*), con entrada y salida por muestra. Solo prepare()
// reserva memoria.
//
// Un bus sin entrada se duerme cuando su cola se apaga. Dormido no calcula ni suma nada: con los
// tres envíos a 0, la mezcla es idéntica bit a bit a la de un motor sin ellos.

// Línea de retardo circular. Una muestra recién escrita está a retardo 0.
class DelayTape {
public:
    void prepare(std::size_t samples);
    void write(float in) noexcept { buffer_[++head_ & mask_] = in; }
    float at(std::size_t delay) const noexcept { return buffer_[(head_ - delay) & mask_]; }
    float at(float delay) const noexcept; // Hermite de 4 puntos; desde 1

private:
    std::vector<float> buffer_;
    std::size_t mask_ = 0;
    std::size_t head_ = 0;
};

// Cuenta cuánto lleva un bus en silencio. Va por muestra, así que no depende del tamaño de bloque.
class SleepTimer {
public:
    void prepare(std::size_t samples) noexcept {
        needed_ = samples;
        quiet_ = samples;
    }
    bool asleep() const noexcept { return quiet_ >= needed_; }
    void hear(float level) noexcept { quiet_ = level > kSilence ? 0 : quiet_ + 1; }

private:
    static constexpr float kSilence = 1.0e-6f; // -120 dBFS
    std::size_t needed_ = 1, quiet_ = 1;       // `needed_`, todo lo que el bus aún puede leer
};

// Agua: un lazo difuso que florece y, dentro, un hilo de octava aguda (*shimmer*). No es otra
// reverb: su salida mono entra en la única que hay.
//
// La octava se filtra en cada vuelta, sin graves ni brillo, y la suma de las dos realimentaciones
// queda lejos de 1. Además, un techo lento frena la entrada: varias capas con Agua no la acumulan.
class WaterBus {
public:
    static constexpr float kBodyFeedback = 0.66f;
    static constexpr float kShimmerFeedback = 0.15f;

    void prepare(double sample_rate);
    bool asleep() const noexcept { return timer_.asleep(); }
    float process(float in) noexcept;

private:
    struct Diffuser {
        DelayTape tape;
        std::size_t delay = 1;
        float process(float in) noexcept;
    };
    float octave_up() noexcept;

    std::array<Diffuser, 2> entry_, loop_;
    DelayTape tape_;
    Svf low_cut_, damping_, shimmer_low_cut_, shimmer_high_cut_;
    Lfo drift_;
    float base_delay_ = 1.0f, drift_depth_ = 0.0f;
    std::size_t grain_ = 2, grain_phase_ = 0;
    float level_ = 0.0f, attack_ = 1.0f, release_ = 1.0f;
    SleepTimer timer_;
};

// Eco: tres cuartos de tiempo, de lado a lado, cada repetición más oscura y más delgada. Si cambia
// el tempo, funde entre la lectura antigua y la nueva: ni salto ni cambio de afinación.
class EchoBus {
public:
    static constexpr double kBeats = 0.75;
    static constexpr float kFeedback = 0.40f;

    void prepare(double sample_rate, double slowest_bpm);
    void set_beat(double samples_per_beat) noexcept;
    bool asleep() const noexcept { return timer_.asleep(); }
    void process_add(float in_left, float in_right, float& left, float& right) noexcept;

private:
    struct Side {
        DelayTape tape;
        Svf low_cut, high_cut;
    };
    std::array<Side, 2> sides_;
    std::size_t delay_ = 1, next_delay_ = 1, wanted_delay_ = 1; // Si llega otro a mitad de un fundido, espera
    std::uint32_t fade_left_ = 0, fade_length_ = 1;
    SleepTimer timer_;
};

// Brisa: un coro estéreo lento con un temblor leve y algo de calidez. Los graves no se mueven.
class BreezeBus {
public:
    void prepare(double sample_rate);
    bool asleep() const noexcept { return timer_.asleep(); }
    void process_add(float in_left, float in_right, float& left, float& right) noexcept;

private:
    struct Side {
        DelayTape tape;
        Svf low_cut, high_cut;
    };
    std::array<Side, 2> sides_;
    Lfo slow_, slower_, flutter_;
    float near_ = 1.0f, far_ = 1.0f, near_depth_ = 0.0f, far_depth_ = 0.0f, flutter_depth_ = 0.0f;
    SleepTimer timer_;
};

} // namespace chroma
