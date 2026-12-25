#include "chroma/mirror_voice.h"

#include <algorithm>
#include <cstdlib>

#include "chord_colour.h"
#include "harmony_tools.h"

namespace chroma {
namespace {

constexpr double kEpsilon = 1.0e-6;
constexpr int kClosest = 3;           // Semitonos: más cerca de otra nota, roza
constexpr int kFurthest = 7;          // Lo que puede apartarse del reflejo exacto
constexpr float kMirrorVelocity = 0.65f; // Es un reflejo: no compite con la melodía

} // namespace

std::optional<BreathNote> mirror_note(const BreathNote& source, const LayerConfig& part, const HarmonyEngine& harmony,
                                      std::span<const int> sounding) noexcept {
    const Chord& chord = harmony.chord_at(source.start + kEpsilon);
    const Colour colour = colour_of(chord, part.gesture.tone);
    const PitchRange range = gesture_range(part.instrument);
    const int exact = std::clamp(range.low + range.high - source.midi, range.low, range.high);
    const int outwards = exact < source.midi ? -1 : 1; // A igual distancia, la que más se separa
    const auto fits = [&](int midi) {
        return midi >= range.low && midi <= range.high && in_colour(chord, colour, midi) && std::abs(midi - source.midi) >= kClosest &&
               std::none_of(sounding.begin(), sounding.end(), [midi](int other) { return std::abs(midi - other) < kClosest; });
    };
    BreathNote mirrored = source;
    mirrored.velocity *= kMirrorVelocity;
    bool found = false;
    for (int distance = 0; distance <= kFurthest && !found; ++distance) {
        for (const int side : {outwards, -outwards}) {
            mirrored.midi = exact + side * distance;
            if ((found = fits(mirrored.midi))) break;
        }
    }
    if (!found) return std::nullopt;

    double end = source.start;
    while (end < source.end() - kEpsilon && in_chord(harmony.chord_at(end + kEpsilon), mirrored.midi)) {
        end += std::max(harmony.beats_left(end + kEpsilon), kEpsilon);
    }
    mirrored.duration = std::min(end, source.end()) - source.start;
    return mirrored;
}

} // namespace chroma
