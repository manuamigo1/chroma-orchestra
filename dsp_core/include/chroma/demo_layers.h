#pragma once

#include "chroma/engine.h"

namespace chroma {

// Capa de viola de prueba: cuatro compases con una humanización mínima. En cada
// acorde la nota superior entra entre 6 y 13 ms (a 120 BPM) después del pedal.
inline LayerConfig viola_demo_layer() noexcept {
    using enum NoteRef;
    constexpr double kBeatsPerMs = 120.0 / 60000.0;
    constexpr double kChordDelayMs[] = {10.0, 6.0, 13.0, 8.0};
    LayerConfig layer;
    layer.pattern = MidiPattern(Mode::AMinor, 16.0);
    for (int bar = 0; bar < 4; ++bar) {
        const double beat = 4.0 * bar, delay = kChordDelayMs[bar] * kBeatsPerMs;
        layer.pattern.add({beat, 3.9, {ChordTone, 0, 0, 0}, 0.55f}); // Doble cuerda: pedal grave
        layer.pattern.add({beat + delay, 1.5 - delay, {ChordTone, 1, 1, 0}, 0.85f});
        layer.pattern.add({beat + 1.5, 0.5, {ScaleStep, 1, 1, 0}, 0.65f});
        layer.pattern.add({beat + 2.0, 1.0, {ChordTone, 0, 1, 0}, 0.80f});
        layer.pattern.add({beat + 3.0, 0.5, {ChordTone, 2, 0, 0}, 0.70f});
        layer.pattern.add({beat + 3.5, 0.5, {ScaleStep, 5, 0, 0}, 0.65f});
    }
    return layer;
}

} // namespace chroma
