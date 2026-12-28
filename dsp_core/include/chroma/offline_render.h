#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <variant>
#include <vector>

#include "chroma/engine.h"

namespace chroma {

// Partitura: todo lo que hace falta para volver a tocar una pieza sin tiempo real. Son las mismas órdenes que
// recibe el motor en vivo, cada una con su beat. Una foto fija del lienzo es la más simple: todo en el beat 0.
// Es memoria dinámica: SOLO fuera del hilo de audio.

// Los valores de LayerModulation, sin atomics.
struct ModulationValues {
    static constexpr std::array kFields{
        &LayerModulation::filter_cutoff, &LayerModulation::reverb_send, &LayerModulation::tremolo, &LayerModulation::pitch_wobble,
        &LayerModulation::expression, &LayerModulation::pan, &LayerModulation::spread, &LayerModulation::send_water,
        &LayerModulation::send_echo, &LayerModulation::send_breeze};
    std::array<float, kFields.size()> values;

    explicit ModulationValues(const LayerModulation& from = {}) noexcept {
        for (std::size_t i = 0; i < kFields.size(); ++i) values[i] = (from.*kFields[i]).load(std::memory_order_relaxed);
    }
    void write_to(LayerModulation& to) const noexcept {
        for (std::size_t i = 0; i < kFields.size(); ++i) (to.*kFields[i]).store(values[i], std::memory_order_relaxed);
    }
};

struct ScoreEvent {
    struct SetScene { std::size_t scene; };  // Índice en Score::scenes; entra en la siguiente frontera de compás
    struct AddLayer { std::size_t layer, config; ModulationValues modulation; }; // `config`, en Score::layers
    struct RemoveLayer { std::size_t layer; };
    struct TouchLayer { std::size_t layer; };
    struct SetGesture { std::size_t layer; LayerGesture gesture; };
    struct SetMask { std::size_t layer; std::uint32_t mask; };
    struct SetMuted { std::size_t layer; bool muted; };
    struct Modulate { std::size_t layer; ModulationValues modulation; };
    struct SetLevel { Instrument instrument; float level; };
    struct SetCues { int role; bool enabled; }; // Engine::set_cues()
    // Trazos de arco (bow.h). `stroke`, en Score::bows. SetBow lo pone en su beat; DrawBow lo toca antes a mano, desde este
    // instante y con el pulso del gesto, y al acabar lo deja puesto. Valen también para las gotas sueltas (pluck.h).
    struct SetBow { std::size_t slot, layer, stroke; };
    struct DrawBow { std::size_t slot, layer, stroke; };
    struct SetBowMask { std::size_t slot; std::uint32_t mask; };
    struct SetBowMuted { std::size_t slot; bool muted; };
    struct ClearBow { std::size_t slot; };

    double beat = 0.0; // Del reloj maestro, desde el principio de la partitura
    std::variant<SetScene, AddLayer, RemoveLayer, TouchLayer, SetGesture, SetMask, SetMuted, Modulate, SetLevel, SetCues, SetBow, DrawBow, SetBowMask, SetBowMuted, ClearBow> action;
};

struct Score {
    std::uint32_t seed = 1;       // La de la respiración: la misma da siempre la misma música
    double sample_rate = 48000.0;
    double beats = 0.0;           // Lo que dura, sin contar la cola
    // Aparte de los eventos, que así pesan poco: en una grabación hay miles de modulaciones.
    std::vector<Scene> scenes;
    std::vector<LayerConfig> layers;
    std::vector<BowStroke> bows;
    std::vector<ScoreEvent> events; // Los del mismo beat, en el orden en que se aplican
};

// Lo que dura una escena exportada: la pieza entera, repetida si no llega a 16 compases.
double piece_beats(const Scene& scene) noexcept;

// Toca una Score con su propio Engine: no comparte nada con el que suena. Entra con una rampa mínima y, al
// acabar, deja 4 s de cola hasta el silencio exacto. El resultado no depende del tamaño de los bloques.
class OfflineRenderer {
public:
    static constexpr double kTailSeconds = 4.0;

    explicit OfflineRenderer(Score score);
    // Escribe hasta `frames` y devuelve cuántos; menos de los pedidos, o 0, al terminar.
    std::uint32_t render(float* interleaved_stereo, std::uint32_t frames);
    float progress() const noexcept; // [0, 1]
    const EngineFeedback& feedback() const noexcept { return engine_->feedback(); } // Tras el último bloque

private:
    void apply(const ScoreEvent& event);
    std::uint64_t move_hand() noexcept; // Muestras hasta que haya que volver a moverla
    void finish_drawing() noexcept;

    Score score_;
    std::unique_ptr<Engine> engine_;
    std::size_t next_ = 0;
    std::uint64_t position_ = 0;
    std::uint32_t fade_in_, fade_out_, tail_, tail_left_;
    bool ringing_ = false;
    std::optional<ScoreEvent::DrawBow> drawing_; // Lo que se está frotando a mano
    double drawn_from_ = 0.0;                    // Desde qué beat
};

} // namespace chroma
