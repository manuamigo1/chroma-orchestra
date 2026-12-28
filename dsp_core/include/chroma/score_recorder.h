#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

#include "chroma/offline_render.h"

namespace chroma {

// Escribe una Score a partir de las órdenes que recibiría el motor en vivo, sin tocar nada: quien la usa avanza el
// tiempo a pasos y pide lo que toque en cada uno. Lleva la misma cuenta que el reloj del motor, también cuando una
// escena espera a su compás y cambia el tempo. Es memoria dinámica: SOLO fuera del hilo de audio.
class ScoreRecorder {
public:
    explicit ScoreRecorder(std::uint32_t seed = 1);

    // Las órdenes entran en el instante actual. Son false si la capa no existe, o si ya está ocupada en add_layer().
    bool set_scene(const Scene& scene); // En la siguiente frontera de compás; antes del primer advance(), en el acto
    bool add_layer(std::size_t layer, const LayerConfig& config, float pan);
    bool remove_layer(std::size_t layer);
    bool touch_layer(std::size_t layer);
    bool set_gesture(std::size_t layer, const LayerGesture& gesture);
    bool set_mask(std::size_t layer, std::uint32_t mask); // Con 0, como remove_layer()
    bool set_muted(std::size_t layer, bool muted);
    LayerModulation* modulation(std::size_t layer) noexcept; // null si la capa no existe
    void set_level(Instrument instrument, float level);
    void set_cues(int role, bool enabled);
    // Trazos de arco, como en el motor. Lo que se frota a mano se escribe cuando llega su gesto con set_bow(): entra en el
    // instante en el que se apoyó el arco y con el pulso del gesto, no con el de estos pasos. Si no llega, no se oye. Las gotas
    // sueltas (pluck.h), igual, en una capa de pluck_layer().
    bool lower_bow(std::size_t slot, std::size_t layer);
    bool set_bow(std::size_t slot, std::size_t layer, const BowStroke& stroke);
    bool set_bow_mask(std::size_t slot, std::uint32_t mask); // Con 0, como clear_bow()
    bool set_bow_muted(std::size_t slot, bool muted);
    bool clear_bow(std::size_t slot);

    void advance(double seconds); // Antes anota las modulaciones que hayan cambiado
    void finish(double beats);    // La pieza dura esto, sin contar la cola

    const Score& score() const noexcept { return score_; }
    double duration() const noexcept { return seconds_at(score_.beats) + OfflineRenderer::kTailSeconds; } // Segundos, con la cola

    // El mapa de la pieza. En la cola la cuenta sigue, pero la sección es la del final.
    double seconds() const noexcept { return now_; }
    double beat() const noexcept { return beat_at(now_); }
    double beat_at(double seconds) const noexcept;
    double seconds_at(double beat) const noexcept;
    int section_at(double seconds) const noexcept;
    double scene_beat_at(double seconds) const noexcept; // Los beats que lleva la escena
    std::uint32_t scene_tag_at(double seconds) const noexcept; // Scene::tag

private:
    // Un trozo sin cambios de tempo ni de escena. La escena cuenta sus beats desde `origin`, que solo es anterior a `beat`
    // si empezó por su primera nota escrita (opening_beat).
    struct Stretch {
        double seconds, beat, bpm, origin;
        std::size_t scene;
    };
    static constexpr std::size_t kNone = static_cast<std::size_t>(-1);
    static constexpr std::size_t kNoLayer = Engine::kMaxLayers;

    const Stretch& stretch_at(double seconds) const noexcept;
    void enter(double seconds, double beat, double origin, std::size_t scene);
    // La sección que suena y lo que lleva la escena; sin escena, nada.
    std::optional<HarmonyEngine::Span> span_at(double seconds, double& scene_beat) const noexcept;
    void forget_bows(std::size_t layer) noexcept;
    void write_modulations();
    template <typename Action>
    void write(Action action) { score_.events.push_back({beat(), action}); }

    Score score_;
    std::vector<Stretch> stretches_;
    std::size_t waiting_ = kNone; // Escena que espera a su compás
    double now_ = 0.0;
    bool started_ = false;
    std::array<bool, Engine::kMaxLayers> used_{}, bowed_{}, plucked_{};
    std::array<std::size_t, kMaxBowStrokes> bow_layers_; // La capa de cada trazo de arco puesto, o kNoLayer
    struct Hand {
        std::size_t slot, layer;
        double beat;
    };
    std::optional<Hand> hand_; // Dónde y cuándo se apoyó el arco
    std::array<LayerModulation, Engine::kMaxLayers> modulation_{};
    std::vector<ModulationValues> written_ = std::vector<ModulationValues>(Engine::kMaxLayers);
};

} // namespace chroma
