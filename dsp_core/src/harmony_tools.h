#pragma once

#include <algorithm>
#include <cstddef>

#include "chroma/harmony_engine.h"

// Criterios armónicos que comparten el arreglador y la respiración de las capas. No
// reservan memoria: valen también en el hilo de audio.
namespace chroma {

inline int mod12(int x) { return ((x % 12) + 12) % 12; }

inline int tone_interval(const Chord& chord, int index) {
    return chord.scale[static_cast<std::size_t>(chord.tones[static_cast<std::size_t>(index)])];
}
inline int bass_pc(const Chord& chord) {
    return mod12(chord.root_pc + chord.scale[static_cast<std::size_t>(chord.bass)]);
}
inline bool has_interval(const Chord& chord, int interval) {
    for (int i = 0; i < chord.tone_count; ++i) {
        if (tone_interval(chord, i) == interval) return true;
    }
    return false;
}
inline bool in_chord(const Chord& chord, int midi) { return has_interval(chord, mod12(midi - chord.root_pc)); }

// Cuánto se echa de menos una nota del acorde: la tercera (o el sus que la sustituye) y
// la séptima lo definen; la quinta y la fundamental casi se dan por oídas.
inline double guide_weight(const Chord& chord, int interval) {
    const bool third = has_interval(chord, 3) || has_interval(chord, 4);
    const bool seventh = has_interval(chord, 10) || has_interval(chord, 11);
    switch (interval) {
        case 0: return 0.5;
        case 3: return has_interval(chord, 4) ? 2.5 : 8.0; // Junto a la mayor es una #9
        case 4: return 8.0;
        case 5: return third ? 2.0 : 8.0;
        case 2: return third || has_interval(chord, 5) ? 2.5 : 8.0;
        case 7: return 1.0;
        case 10:
        case 11: return 5.0;
        case 9: return seventh ? 2.5 : 4.0;
        default: return 2.5; // Novenas y quintas alteradas
    }
}

// Lo que da color arriba: séptimas, novenas y sextas antes que la tríada.
inline double colour_weight(const Chord& chord, int interval) {
    switch (interval) {
        case 0: return 0.5;
        case 7: return 1.0;
        case 3:
        case 4: return 3.0;
        default: return std::max(4.0, guide_weight(chord, interval));
    }
}

// Lo que cuesta cantar un salto de `leap` semitonos: por grados fluye; el tritono y las
// séptimas, no.
inline double leap_cost(int leap) {
    constexpr double kLeap[] = {2.5, 0.0, 0.0, 0.5, 0.5, 1.0, 4.0, 1.5, 3.0, 3.0, 6.0, 6.0, 3.0};
    return leap <= 12 ? kLeap[leap] : 8.0;
}

} // namespace chroma
