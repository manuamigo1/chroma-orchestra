#pragma once

#include <algorithm>
#include <vector>

#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>

#include "chroma/bow.h"
#include "chroma/gesture.h"
#include "chroma/harmony_engine.h"
#include "chroma/modulation.h"
#include "chroma/pluck.h"
#include "chroma/role_layers.h"
#include "chroma/scene.h"

// Lo que comparten el puente en vivo (audio_bridge.h) y el que escribe la partitura (score_bridge.h): cómo se
// traduce lo que pide el lienzo. Así los dos entienden lo mismo.

inline chroma::LayerGesture make_gesture(int register_shift, float density, bool held, float cycle_beats, int tone, int voicing, bool mirror_voice) {
    chroma::LayerGesture gesture;
    gesture.register_shift = register_shift;
    gesture.density = density;
    gesture.held = held;
    gesture.cycle_beats = cycle_beats;
    gesture.tone = static_cast<chroma::Tone>(tone);
    gesture.voicing = static_cast<chroma::Voicing>(voicing);
    gesture.mirror_voice = mirror_voice;
    return gesture;
}

// Los puntos de un trazo de arco viajan seguidos: beat, altura, presión, paneo y sitio en la pincelada, que es solo del dibujo.
inline constexpr std::size_t kBowNumbers = 5;

// Vacío, y el motor lo rechaza, si los puntos no vienen enteros o son demasiados.
inline chroma::BowStroke make_bow(int section, double beat, int tone, const godot::PackedFloat32Array& points, std::int64_t mask) {
    chroma::BowStroke stroke;
    const auto numbers = static_cast<std::size_t>(points.size());
    if (numbers % kBowNumbers != 0 || numbers > kBowNumbers * chroma::BowStroke::kMaxPoints) return stroke;
    const float* const from = points.ptr();
    stroke.count = static_cast<std::uint32_t>(numbers / kBowNumbers);
    for (std::size_t i = 0; i < stroke.count; ++i) {
        const float* const at = from + kBowNumbers * i;
        stroke.points[i] = {at[0], at[1], at[2], at[3]};
    }
    stroke.section = section;
    stroke.start_beat = beat;
    stroke.tone = static_cast<chroma::Tone>(tone);
    stroke.phase_mask = static_cast<std::uint32_t>(mask);
    return stroke;
}

// Las notas de un gesto de gotas sueltas puesto en ese beat de su sección, en orden (chroma::list_plucks). Con las cuatro cosas
// que hacen falta para dibujar cada una: cuándo suena, en beats desde que se apoyó el lápiz; el sitio de la pincelada en el que
// cruzó su cuerda; su fuerza, en [0, 1], y la nota.
inline constexpr std::size_t kPluckNumbers = 4;

inline godot::PackedFloat32Array make_plucks(const chroma::Scene& scene, int role, const chroma::BowStroke& stroke, const godot::PackedFloat32Array& points, const chroma::PluckFeel& feel) {
    godot::PackedFloat32Array list;
    if (stroke.count == 0) return list;
    const chroma::HarmonyEngine& harmony = scene.harmony;
    double start = 0.0; // Donde empieza su sección por primera vez
    for (std::size_t i = harmony.order_size(); i-- > 0;) {
        if (harmony.span(i).section == stroke.section) start = harmony.span(i).start;
    }
    const float* const from = points.ptr();
    std::size_t next = 1; // El primer punto que queda por delante: los cruces casi siempre avanzan
    const double rate = scene.bpm / 60.0;
    for (const chroma::Pluck& pluck : chroma::list_plucks(stroke, chroma::role_layer(role).instrument, harmony, start + stroke.start_beat, scene.bpm, feel)) {
        const auto crossed = static_cast<float>(pluck.crossed * rate);
        while (next > 1 && stroke.points[next - 1].beat > crossed) --next;
        while (next < stroke.count && stroke.points[next].beat < crossed) ++next;
        const auto place_at = [&](std::size_t i) { return from[kBowNumbers * i + 4]; };
        float place = place_at(stroke.count - 1);
        if (next < stroke.count) {
            const float before = stroke.points[next - 1].beat, wide = stroke.points[next].beat - before;
            const float part = wide > 0.0f ? std::clamp((crossed - before) / wide, 0.0f, 1.0f) : 0.0f;
            place = place_at(next - 1) + part * (place_at(next) - place_at(next - 1));
        }
        for (const float number : {static_cast<float>(pluck.at * rate), place, pluck.strength, static_cast<float>(pluck.midi)}) list.push_back(number);
    }
    return list;
}

// Una vuelta de una sección: cuál es, los beats que hace que empezó y lo que dura.
struct SectionPass {
    int section;
    double since, length;
};

// Dónde se está: la sección y lo que lleva. `passes` dice además cuándo han empezado las últimas vueltas, para saber por dónde
// va un trazo de arco: para los de la A y para los de la B, [beats que hace, duración] de cada una, de la más reciente a la
// más antigua. Los de una sección que la escena no tiene suenan en la primera, como en Engine::follow_bows().
inline godot::Dictionary make_place(int section, double beat, const chroma::HarmonyEngine* harmony, const std::vector<SectionPass>& recent) {
    godot::Dictionary place;
    place["section"] = section;
    place["beat"] = beat;
    godot::Array passes;
    for (int own = 0; own < static_cast<int>(chroma::HarmonyEngine::kMaxSections); ++own) {
        bool known = false;
        for (std::size_t i = 0; harmony && i < harmony->order_size(); ++i) known |= harmony->span(i).section == own;
        const int home = known || !harmony ? own : harmony->span(0).section;
        godot::PackedFloat64Array numbers;
        for (const SectionPass& pass : recent) {
            if (pass.section != home) continue;
            numbers.push_back(pass.since);
            numbers.push_back(pass.length);
        }
        passes.push_back(numbers);
    }
    place["passes"] = passes;
    return place;
}

inline void write_modulation(chroma::LayerModulation& to, float cutoff, float reverb_send, float expression, float tremolo, float pitch_wobble) {
    to.filter_cutoff.store(cutoff, std::memory_order_relaxed);
    to.reverb_send.store(reverb_send, std::memory_order_relaxed);
    to.expression.store(expression, std::memory_order_relaxed);
    to.tremolo.store(tremolo, std::memory_order_relaxed);
    to.pitch_wobble.store(pitch_wobble, std::memory_order_relaxed);
}

inline void write_sends(chroma::LayerModulation& to, float water, float echo, float breeze) {
    to.send_water.store(water, std::memory_order_relaxed);
    to.send_echo.store(echo, std::memory_order_relaxed);
    to.send_breeze.store(breeze, std::memory_order_relaxed);
}

inline void write_pan(chroma::LayerModulation& to, float pan, float spread) {
    to.pan.store(pan, std::memory_order_relaxed);
    to.spread.store(spread, std::memory_order_relaxed);
}
