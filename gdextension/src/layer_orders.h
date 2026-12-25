#pragma once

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
