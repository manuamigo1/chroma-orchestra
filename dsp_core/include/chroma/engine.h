#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <vector>

#include "chroma/body_filter.h"
#include "chroma/bowed_string_voice.h"
#include "chroma/harmony_engine.h"
#include "chroma/master_clock.h"
#include "chroma/midi_pattern.h"
#include "chroma/modulation.h"
#include "chroma/reverb.h"
#include "chroma/smoother.h"
#include "chroma/svf.h"

namespace chroma {

struct LayerConfig {
    MidiPattern pattern;
    BowedStringPreset preset = kViola;
    int register_base = 48;  // La fundamental cae en [register_base, register_base + 11]
    int max_polyphony = 6;   // Vientos: 1, o 2 en divisi
};

// Motor completo e independiente del dispositivo de audio.
//
// Con el audio detenido: prepare(), harmony().
// Hilo de audio:         process() y, entre bloques, set_layer(), clear_layer() y
//                        set_bpm(). También valen con el audio detenido.
// Desde cualquier hilo:  set_playing(), modulation(), feedback().
class Engine {
public:
    static constexpr std::size_t kMaxLayers = 12;
    static constexpr std::size_t kMaxVoices = 24;
    static constexpr double kMinBpm = 20.0, kMaxBpm = 300.0;

    // Reserva toda la memoria y vuelve al beat 0.
    void prepare(double sample_rate = 48000.0, double bpm = 120.0);
    bool set_layer(std::size_t index, const LayerConfig& config) noexcept;
    void clear_layer(std::size_t index) noexcept;
    // Cambia el tempo sin saltar de beat; las notas ya iniciadas conservan su duración.
    bool set_bpm(double bpm) noexcept;
    HarmonyEngine& harmony() noexcept { return harmony_; }

    void set_playing(bool playing) noexcept { playing_.store(playing, std::memory_order_relaxed); }
    LayerModulation& modulation(std::size_t layer) noexcept { return modulation_[layer]; }
    const EngineFeedback& feedback() const noexcept { return feedback_; }

    void process(float* interleaved_stereo, std::uint32_t frames) noexcept;

private:
    // Slots extra para que las voces robadas terminen su fundido de 5 ms.
    static constexpr std::size_t kFadeSlots = 8;
    // Cada cuántas muestras se recalculan los coeficientes del SVF. Se cuenta
    // en muestras absolutas para no depender del tamaño de bloque.
    static constexpr std::uint32_t kControlInterval = 16;
    static_assert(kControlInterval <= BodyFilter::kMaxFrames);

    struct Layer {
        bool active = false;
        LayerConfig config;
        std::size_t next_event = 0;
        std::uint64_t loop = 0;
        std::uint64_t next_sample = 0;
        BodyFilter body;
        Svf filter;
        OnePoleSmoother cutoff, send, expression;
    };
    struct Voice {
        BowedStringVoice synth;
        std::size_t layer = 0;
        std::uint64_t order = 0;
    };

    float master_gain(float left, float right) noexcept;
    void read_modulation(bool snap) noexcept;
    void schedule(Layer& layer) const noexcept;
    void trigger_due_events(std::size_t layer_index) noexcept;
    void start_note(std::size_t layer_index, int midi, float velocity, std::uint64_t gate) noexcept;
    void update_filters() noexcept;
    void render(float* out, std::uint32_t frames) noexcept;

    double sample_rate_ = 48000.0;
    MasterClock clock_;
    HarmonyEngine harmony_;
    Reverb reverb_;
    std::vector<float> body_ir_; // kViolaBodyIR adaptada al sample_rate
    std::array<Layer, kMaxLayers> layers_{};
    std::array<Voice, kMaxVoices + kFadeSlots> voices_{};
    std::uint64_t note_counter_ = 0;
    std::uint32_t control_phase_ = 0;
    bool was_playing_ = false;
    float limiter_level_ = 0.0f, limiter_attack_ = 1.0f, limiter_release_ = 1.0f;
    float limiter_gain_ = 1.0f, limiter_smoothing_ = 1.0f;

    std::atomic<bool> playing_{false};
    std::array<LayerModulation, kMaxLayers> modulation_{};
    EngineFeedback feedback_;
};

} // namespace chroma
