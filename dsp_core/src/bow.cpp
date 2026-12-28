#include "chroma/bow.h"

#include <algorithm>
#include <cmath>
#include <limits>

#include "chord_colour.h"

namespace chroma {
namespace {

float unit(float value, float fallback) noexcept { return std::isnan(value) ? fallback : std::clamp(value, 0.0f, 1.0f); }

BowPoint between(const BowPoint& a, const BowPoint& b, double beat) noexcept {
    const float span = b.beat - a.beat;
    const float t = span > 0.0f ? std::clamp((static_cast<float>(beat) - a.beat) / span, 0.0f, 1.0f) : 1.0f;
    return {static_cast<float>(beat), a.height + t * (b.height - a.height), a.pressure + t * (b.pressure - a.pressure), a.pan + t * (b.pan - a.pan)};
}

// Lo que se perdería sin el punto de en medio: cuánto se aparta de la recta, por lo que dura.
float worth(const BowPoint& before, const BowPoint& point, const BowPoint& after) noexcept {
    const BowPoint line = between(before, after, point.beat);
    // La altura cambia de nota; el paneo apenas se nota.
    const float away = 4.0f * std::abs(point.height - line.height) + std::abs(point.pressure - line.pressure) + 0.2f * std::abs(point.pan - line.pan);
    return away * (after.beat - before.beat);
}

} // namespace

std::size_t BowStroke::add(const BowPoint& point) noexcept {
    std::size_t least = kMaxPoints;
    if (count > 0 && !(point.beat > points[count - 1].beat)) return least;
    if (count == kMaxPoints) {
        least = 1;
        float lowest = std::numeric_limits<float>::max();
        for (std::size_t i = 1; i + 1 < kMaxPoints; ++i) {
            const float value = worth(points[i - 1], points[i], points[i + 1]);
            if (value >= lowest) continue;
            lowest = value;
            least = i;
        }
        std::copy(points.begin() + static_cast<std::ptrdiff_t>(least) + 1, points.end(), points.begin() + static_cast<std::ptrdiff_t>(least));
        --count;
    }
    points[count++] = point;
    return least;
}

BowPoint BowStroke::at(double beat) const noexcept {
    if (count == 0) return {};
    const auto end = points.begin() + count;
    const auto after = std::upper_bound(points.begin(), end, beat, [](double value, const BowPoint& point) { return value < point.beat; });
    if (after == points.begin()) return points[0];
    if (after == end) return points[count - 1];
    return between(*(after - 1), *after, beat);
}

bool BowStroke::is_open(double beat) const noexcept {
    const double whole = length();
    const auto bit = whole > 0.0 ? static_cast<int>(std::clamp(32.0 * beat / whole, 0.0, 31.0)) : 0;
    return (phase_mask >> bit) & 1u;
}

BowCycle::BowCycle(const BowStroke& stroke, const HarmonyEngine& harmony, bool plucked) noexcept {
    constexpr double kRounding = 1.0e-9;
    if (plucked) cycle = kPluckCycle;
    while (plucked ? stroke.length() >= cycle : stroke.length() > cycle + kBowOverrun) cycle *= 2.0;
    block = harmony.length_beats() * std::ceil(cycle / harmony.length_beats() - kRounding);
    phase = std::fmod(std::fmod(harmony.first_start(stroke.section) + stroke.start_beat, block), cycle);
    if (cycle - phase < 1.0e-6) phase = 0.0; // Justo en la barra, por muy poco antes: si no, faltaría una vuelta
    passes = std::max<std::int64_t>(1, static_cast<std::int64_t>(std::ceil((block - phase) / cycle - kRounding)));
}

std::int64_t BowCycle::last_at(double beat) const noexcept {
    const double blocks = std::floor(beat / block);
    const auto within = static_cast<std::int64_t>(std::floor((beat - blocks * block - phase) / cycle));
    return static_cast<std::int64_t>(blocks) * passes + std::min(within, passes - 1); // -1: la última del bloque anterior
}

bool limit_bow(BowStroke& stroke, bool tap) noexcept {
    if (!(stroke.start_beat >= 0.0) || !std::isfinite(stroke.start_beat)) return false;
    const std::size_t given = std::min<std::size_t>(stroke.count, BowStroke::kMaxPoints);
    std::uint32_t kept = 0;
    for (std::size_t i = 0; i < given; ++i) {
        BowPoint point = stroke.points[i];
        if (!std::isfinite(point.beat) || point.beat < 0.0f || (kept > 0 && point.beat <= stroke.points[kept - 1].beat)) continue;
        point.height = unit(point.height, 0.5f);
        point.pressure = unit(point.pressure, 0.0f);
        point.pan = std::isnan(point.pan) ? 0.0f : std::clamp(point.pan, -1.0f, 1.0f);
        stroke.points[kept++] = point;
    }
    stroke.count = kept;
    stroke.section = std::clamp(stroke.section, 0, static_cast<int>(HarmonyEngine::kMaxSections) - 1);
    return (tap ? kept > 0 : stroke.length() > 0.0) && stroke.phase_mask != 0;
}

bool bow_allows(const Chord& chord, Tone tone, Instrument instrument, int midi) noexcept {
    const PitchRange range = gesture_range(instrument);
    return midi >= range.low && midi <= range.high && in_colour(chord, bow_colour(chord, tone, instrument), midi);
}

int bow_note(const Chord& chord, Tone tone, Instrument instrument, float height, int current) noexcept {
    const PitchRange range = gesture_range(instrument);
    const float asked = static_cast<float>(range.low) + unit(height, 0.5f) * static_cast<float>(range.high - range.low);
    const Colour colour = bow_colour(chord, tone, instrument);
    int best = -1;
    float nearest = std::numeric_limits<float>::max();
    for (int midi = range.low; midi <= range.high; ++midi) {
        if (!in_colour(chord, colour, midi)) continue;
        const float away = std::abs(static_cast<float>(midi) - asked);
        if (away >= nearest) continue;
        nearest = away;
        best = midi;
    }
    if (current < range.low || current > range.high || !in_colour(chord, colour, current)) return best;
    // Pasar x semitonos de la mitad acerca x a una nota y aleja x de la otra.
    return std::abs(static_cast<float>(current) - asked) - nearest <= 2.0f * kBowStickiness ? current : best;
}

} // namespace chroma
