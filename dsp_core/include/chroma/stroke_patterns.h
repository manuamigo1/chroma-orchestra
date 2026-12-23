#pragma once

#include "chroma/engine.h"

namespace chroma {

// Patrones propios, uno por papel. Cada uno ocupa su franja del registro para que
// sonando juntos no se tapen:
//   0 Bajo       48-59   pedal con una segunda arcada
//   1 Colchón    59-69   dos voces que se mueven por grados conjuntos
//   2 Arpegio    57-77   corcheas
//   3 Canto      67-81   contramelodía que respira en el primer tiempo
//   4 Ostinato   80-86   pulsación 3+3+2
// El colchón usa solo dos voces: así 12 capas caben en las 24 voces globales.
//
// Son relativos al acorde. Lo que cambia por compás es la inversión, elegida para que
// las voces se muevan poco con la progresión i - VI - iv - V.
inline constexpr int kStrokePatternCount = 5;

inline LayerConfig viola_pattern_layer(int id) noexcept {
    using enum NoteRef;
    LayerConfig layer;
    layer.pattern = MidiPattern(Mode::AMinor, 16.0);
    const auto add = [&layer](double beat, double beats, NoteRef ref, int degree, int octave,
                              float velocity) {
        layer.pattern.add({beat, beats, {ref, degree, octave, 0}, velocity});
    };

    switch (id) {
        case 0:
            layer.register_base = 48;
            layer.max_polyphony = 1;
            for (int bar = 0; bar < 4; ++bar) {
                add(4.0 * bar, 2.95, ChordTone, 0, 0, 0.85f);
                add(4.0 * bar + 3.0, 0.97, ChordTone, 0, 0, 0.60f);
            }
            break;
        case 1: {
            layer.register_base = 55;
            layer.max_polyphony = 2;
            // Do-Mi, Do-Fa, Re-Fa, Mi-Sol#
            constexpr RelativeNote kLow[] = {
                {ChordTone, 1}, {ChordTone, 2, -1}, {ChordTone, 0}, {ChordTone, 0}};
            constexpr RelativeNote kHigh[] = {
                {ChordTone, 2}, {ChordTone, 0}, {ChordTone, 1}, {ChordTone, 1}};
            for (int bar = 0; bar < 4; ++bar) {
                layer.pattern.add({4.0 * bar, 3.98, kLow[bar], 0.50f});
                layer.pattern.add({4.0 * bar + 0.03, 3.95, kHigh[bar], 0.46f});
            }
            break;
        }
        case 2: {
            layer.register_base = 60;
            layer.max_polyphony = 1;
            constexpr int kInversion[] = {-3, -1, 0, 0};
            constexpr int kShape[] = {0, 2, 1, 2, 3, 2, 1, 2};
            for (int bar = 0; bar < 4; ++bar) {
                for (int i = 0; i < 8; ++i) {
                    add(4.0 * bar + 0.5 * i, 0.44, ChordTone, kInversion[bar] + kShape[i], 0,
                        i % 4 == 0 ? 0.62f : 0.48f);
                }
            }
            break;
        }
        case 3:
            layer.register_base = 69;
            layer.max_polyphony = 1;
            add(0.5, 1.5, ScaleStep, 4, 0, 0.68f); // Mi
            add(2.0, 0.5, ScaleStep, 3, 0, 0.55f); // Re
            add(2.5, 1.9, ScaleStep, 2, 0, 0.62f); // Do
            add(4.5, 1.5, ScaleStep, 0, 0, 0.72f); // Fa
            add(6.0, 1.0, ScaleStep, -1, 0, 0.58f); // Mi
            add(7.0, 1.4, ScaleStep, -3, 0, 0.60f); // Do
            add(8.5, 1.0, ScaleStep, 0, 0, 0.62f);  // Re
            add(9.5, 0.5, ScaleStep, 1, 0, 0.56f);  // Mi
            add(10.0, 2.4, ScaleStep, 2, 0, 0.74f); // Fa
            add(12.5, 1.5, ScaleStep, 2, 0, 0.78f); // Sol#
            add(14.0, 1.0, ScaleStep, 1, 0, 0.60f); // Fa
            add(15.0, 1.4, ScaleStep, 0, 0, 0.62f); // Mi
            break;
        case 4: {
            layer.register_base = 74;
            layer.max_polyphony = 1;
            // La-Do, La-Do, La-Re, Sol#-Si: casi quieto, solo el V lo mueve.
            constexpr RelativeNote kMain[] = {
                {ChordTone, 0}, {ChordTone, 1}, {ChordTone, 2}, {ChordTone, 1}};
            constexpr RelativeNote kUpper[] = {
                {ChordTone, 1}, {ChordTone, 2}, {ChordTone, 3}, {ChordTone, 2}};
            constexpr double kStarts[] = {0.0, 0.75, 1.5, 2.0, 2.75, 3.5};
            for (int bar = 0; bar < 4; ++bar) {
                for (int i = 0; i < 6; ++i) {
                    layer.pattern.add({4.0 * bar + kStarts[i], 0.38,
                                       i % 3 == 1 ? kUpper[bar] : kMain[bar],
                                       i % 3 == 0 ? 0.64f : 0.48f});
                }
            }
            break;
        }
        default: return {}; // Sin eventos: el motor la rechaza
    }
    return layer;
}

} // namespace chroma
