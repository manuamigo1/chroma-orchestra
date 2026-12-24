#pragma once

#include <atomic>
#include <cstdint>

namespace chroma {

// Parámetros continuos de una capa, en [0, 1] salvo `pan`. La UI escribe el último
// valor y el hilo de audio lo lee, lo acota y lo suaviza por muestra.
struct LayerModulation {
    std::atomic<float> filter_cutoff{0.6f}; // 0 = 350 Hz, 1 = 12 kHz (exponencial)
    std::atomic<float> reverb_send{0.25f};
    std::atomic<float> tremolo{0.0f};       // 1 = el volumen cae un 65 % en cada valle
    std::atomic<float> pitch_wobble{0.0f};  // 1 = la afinación oscila unos 45 cents
    std::atomic<float> expression{0.8f};
    std::atomic<float> pan{0.0f}; // [-1, 1]; -1 = izquierda
};

// Canal de vuelta Audio -> UI.
struct EngineFeedback {
    std::atomic<double> beat_position{0.0};
    std::atomic<int> active_voices{0};
    std::atomic<std::uint32_t> scene_tag{0}; // Scene::tag de la escena que suena
};

static_assert(std::atomic<float>::is_always_lock_free);
static_assert(std::atomic<double>::is_always_lock_free);
static_assert(std::atomic<int>::is_always_lock_free);
static_assert(std::atomic<std::uint32_t>::is_always_lock_free);

} // namespace chroma
