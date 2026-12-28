#pragma once

#include "chroma/bow.h"
#include "chroma/stroke_patterns.h"

namespace chroma {

// Los cinco papeles, cada uno con su instrumento: 0 cello, 1 viola, 2 arpa, 3 clarinete y
// 4 celesta. Los patrones son los mismos; el cello suena una octava por debajo (36-47)
// para hacer de bajo sin tapar el colchón.
inline LayerConfig role_layer(int role) noexcept {
    using enum Instrument;
    LayerConfig layer = viola_pattern_layer(role);
    if (role < 0 || role >= kStrokePatternCount) return layer; // Vacía: el motor la rechaza
    constexpr Instrument kByRole[kStrokePatternCount] = {Cello, Viola, Harp, Clarinet, Celesta};
    layer.instrument = kByRole[role];
    layer.role = role;
    if (layer.instrument == Cello) layer.register_base -= 12;
    return layer;
}

// La capa que comparten todos los trazos de arco de un papel; vacía si su instrumento no sabe tocarlos (can_bow).
inline LayerConfig bow_layer(int role) noexcept {
    LayerConfig layer = role_layer(role);
    layer.pattern = MidiPattern();
    layer.max_polyphony = bows_at_once(layer.instrument);
    layer.bowed = role >= 0 && role < kStrokePatternCount && can_bow(layer.instrument);
    return layer;
}

// Igual, la de las gotas sueltas (pluck.h): arpa y celesta.
inline LayerConfig pluck_layer(int role) noexcept {
    LayerConfig layer = role_layer(role);
    layer.pattern = MidiPattern();
    layer.max_polyphony = kMaxPlucksPerLayer;
    layer.bowed = role >= 0 && role < kStrokePatternCount && can_pluck(layer.instrument);
    return layer;
}

} // namespace chroma
