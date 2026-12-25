#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>

namespace chroma {

inline constexpr std::size_t kLayerCount = 12;

// Parámetros continuos de una capa, en [0, 1] salvo `pan`. La UI escribe el último
// valor y el hilo de audio lo lee, lo acota y lo suaviza por muestra.
struct LayerModulation {
    std::atomic<float> filter_cutoff{0.6f}; // 0 = 350 Hz, 1 = 12 kHz (exponencial)
    std::atomic<float> reverb_send{0.25f};
    std::atomic<float> tremolo{0.0f};       // 1 = el volumen cae un 65 % en cada valle
    std::atomic<float> pitch_wobble{0.0f};  // 1 = la afinación oscila unos 45 cents
    std::atomic<float> expression{0.8f};
    std::atomic<float> pan{0.0f}; // [-1, 1]; -1 = izquierda
    // Apertura: reparte las notas a un lado y a otro de `pan`, una a cada uno. Un trazo simétrico es
    // una sola capa, y así suena en sus dos mitades. Cello y nota pedal, el suelo, no se abren.
    std::atomic<float> spread{0.0f};
    // Los matices pintados sobre el trazo (send_fx.h). A 0, sus buses no existen para la capa.
    std::atomic<float> send_water{0.0f};
    std::atomic<float> send_echo{0.0f};
    std::atomic<float> send_breeze{0.0f};
};

// Nivel de cada instrumento, en [0, kMaxLevel]; 1 = el equilibrio de siempre. Se aplica antes de los envíos:
// a 0 no queda nada suyo en la sala ni en los matices.
inline constexpr float kMaxLevel = 1.35f; // +2,6 dB

// Canal de vuelta Audio -> UI.
struct EngineFeedback {
    std::atomic<double> beat_position{0.0};
    std::atomic<int> active_voices{0};
    // Scene::tag de la escena que suena. Se publica después de `scene_beat`: quien lea la etiqueta (acquire) y
    // luego el beat nunca verá la escena nueva con el beat de la anterior.
    std::atomic<std::uint32_t> scene_tag{0};
    std::atomic<double> scene_beat{0.0}; // Beats desde que entró: con él, HarmonyEngine::span_at() da su sección
    // Pico reciente de cada capa, en [0, 1], antes de la reverb: 0 si calla. Solo se mide.
    std::array<std::atomic<float>, kLayerCount> layer_level{};
};

static_assert(std::atomic<float>::is_always_lock_free);
static_assert(std::atomic<double>::is_always_lock_free);
static_assert(std::atomic<int>::is_always_lock_free);
static_assert(std::atomic<std::uint32_t>::is_always_lock_free);

} // namespace chroma
