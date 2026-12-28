#pragma once

#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

#include "chroma/bow.h"
#include "chroma/gesture.h"
#include "chroma/modulation.h"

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

inline godot::Dictionary make_place(int section, double beat) {
    godot::Dictionary place;
    place["section"] = section;
    place["beat"] = beat;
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
