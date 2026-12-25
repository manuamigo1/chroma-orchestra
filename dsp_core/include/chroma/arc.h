#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>

#include "chroma/harmony_engine.h"

namespace chroma {

// Arco de una pieza con secciones: empieza recogida, crece con cada una hasta la última B y se
// recoge en los últimos compases para enlazar con el principio. En A A B B: 0, 0.5, 0.8 y 1.
// Sin secciones no hay arco. Solo depende del beat, así que no guarda estado.

inline constexpr double kArcGrowBeats = 8.0; // Crece a los dos lados de un cambio: tantos beats antes y otros tantos después
inline constexpr double kArcFallBeats = 6.0; // Se recoge solo antes: lo nuevo ya entra en calma

// Intensidad de una sección, en [0, 1].
inline float arc_height(const HarmonyEngine& harmony, std::uint64_t index) noexcept {
    const std::uint64_t first = index - index % harmony.order_size();
    const HarmonyEngine::Span now = harmony.span(index);
    int before[HarmonyEngine::kMaxSections]{};
    for (std::uint64_t i = first; i < index; ++i) ++before[harmony.span(i).section];
    if (now.section == 1) return before[1] == 0 ? 0.8f : 1.0f;
    // La A que vuelve tras una B ya no es el principio, pero descansa.
    return before[0] == 0 && before[1] == 0 ? 0.0f : 0.5f;
}

// Intensidad en un beat de la escena, en [0, 1] y sin esquinas. 1, la de siempre, sin secciones.
inline float arc_at(const HarmonyEngine& harmony, double beat) noexcept {
    if (!harmony.has_sections()) return 1.0f;
    const auto ease = [](double from, double to, double t) {
        const double x = std::clamp(t, 0.0, 1.0);
        return from + (to - from) * x * x * (3.0 - 2.0 * x);
    };
    const HarmonyEngine::Span now = harmony.span_at(std::max(0.0, beat));
    const double here = arc_height(harmony, now.index), next = arc_height(harmony, now.index + 1);
    const double in = beat - now.start, left = now.end() - beat;
    const double grow = std::min(kArcGrowBeats, 0.5 * now.length), fall = std::min(kArcFallBeats, 0.5 * now.length);
    double level = here;
    if (now.index > 0) {
        const double last = arc_height(harmony, now.index - 1);
        if (last < here && in < grow) level = ease(last, here, 0.5 + 0.5 * in / grow);
    }
    if (next > here && left < grow) level = ease(here, next, 0.5 - 0.5 * left / grow);
    if (next < here && left < fall) level = ease(here, next, 1.0 - left / fall);
    return static_cast<float>(level);
}

} // namespace chroma
