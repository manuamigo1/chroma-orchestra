#pragma once

#include <atomic>

namespace chroma {

// Parámetros continuos de una capa, todos en [0, 1]. La UI escribe el último
// valor y el hilo de audio lo lee, lo acota y lo suaviza por muestra.
struct LayerModulation {
    std::atomic<float> filter_cutoff{0.6f}; // 0 = 350 Hz, 1 = 12 kHz (exponencial)
    std::atomic<float> reverb_send{0.25f};
    std::atomic<float> tremolo{0.0f};      // Reservado: aún sin efecto en el Slice 1a
    std::atomic<float> pitch_wobble{0.0f}; // Reservado: aún sin efecto en el Slice 1a
    std::atomic<float> expression{0.8f};
};

// Canal de vuelta Audio -> UI.
struct EngineFeedback {
    std::atomic<double> beat_position{0.0};
    std::atomic<int> active_voices{0};
};

static_assert(std::atomic<float>::is_always_lock_free);
static_assert(std::atomic<double>::is_always_lock_free);
static_assert(std::atomic<int>::is_always_lock_free);

} // namespace chroma
