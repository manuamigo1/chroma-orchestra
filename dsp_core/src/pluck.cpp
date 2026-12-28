#include "chroma/pluck.h"

#include <algorithm>
#include <cmath>
#include <limits>

#include "chord_colour.h"

namespace chroma {
namespace {

constexpr double kSixteenth = 0.25;   // Beats
constexpr double kRounding = 1.0e-9;  // Segundos
constexpr float kEdgeShare = 0.35f;   // Entre dos cuerdas a un semitono, los 0,6 de siempre pedirían pasarse de la otra
constexpr double kNever = -std::numeric_limits<double>::infinity();

} // namespace

float PluckFeel::strength(float pressure) const noexcept { return pressure > 0.0f ? std::pow(std::min(pressure, 1.0f), curve) : 0.0f; }

PluckFeel limit_feel(const PluckFeel& feel) noexcept {
    const PluckFeel usual;
    const auto within = [](auto value, auto low, auto high, auto otherwise) { return std::isnan(value) ? otherwise : std::clamp(value, low, high); };
    return {within(feel.wait_s, 0.0, 0.1, usual.wait_s), within(feel.gap_s, 0.004, 0.1, usual.gap_s), within(feel.late_s, 0.0, 1.0, usual.late_s),
            within(feel.rebound_s, 0.0, 1.0, usual.rebound_s), within(feel.curve, 0.2f, 3.0f, usual.curve), within(feel.pulse, 0.0f, 1.0f, usual.pulse)};
}

double settle_pluck(double beat, float pulse) noexcept { return beat + static_cast<double>(pulse) * (kSixteenth * std::round(beat / kSixteenth) - beat); }

bool PluckHand::has(int midi) const noexcept { return (notes_ >> mod12(midi - root_)) & 1u; }

int PluckHand::next(int midi, int way) const noexcept {
    for (int at = midi + way; at >= range_.low && at <= range_.high; at += way) {
        if (has(at)) return at;
    }
    return midi;
}

int PluckHand::nearest(float pitch) const noexcept {
    int best = range_.low;
    float least = std::numeric_limits<float>::max();
    for (int midi = range_.low; midi <= range_.high; ++midi) {
        const float away = std::abs(static_cast<float>(midi) - pitch);
        if (away >= least || !has(midi)) continue;
        least = away;
        best = midi;
    }
    return best;
}

void PluckHand::begin(Instrument instrument, Tone tone, const PluckFeel& feel, const BowPoint& at, const Chord& chord) noexcept {
    feel_ = feel;
    instrument_ = instrument;
    tone_ = tone;
    range_ = gesture_range(instrument);
    notes_ = bow_colour(chord, tone, instrument).notes;
    root_ = chord.root_pc;
    aim_ = place_ = nearest(static_cast<float>(range_.low) + at.height * static_cast<float>(range_.high - range_.low));
    crossings_.fill({});
    struck_.fill(kNever);
    crossing(aim_) = {0.0, at.pressure, at.pan};
    moved_ = last_ = 0.0;
    owed_ = 0;
}

Pluck PluckHand::strike(double t, float pressure) noexcept {
    struck_[static_cast<std::size_t>(place_ - range_.low)] = t;
    last_ = std::max(t, feel_.wait_s); // Lo grabado suena sin espera, pero su abanico sale igual que en directo
    return {place_, feel_.strength(pressure), crossing(place_).pan, t, 0.0};
}

// El lápiz pasa por las cuerdas que hay desde `from`, sin contarla, hasta `to`.
void PluckHand::cross(int from, int to, double t, const BowPoint& at) noexcept {
    const int way = to > from ? 1 : -1;
    for (int midi = from; midi != to;) {
        midi = next(midi, way);
        crossing(midi) = {t, at.pressure, at.pan};
    }
    if (from != to) moved_ = t;
}

std::optional<Pluck> PluckHand::step(double t, const BowPoint& at, const Chord& chord) noexcept {
    if (t < feel_.wait_s) return std::nullopt;
    const float pitch = static_cast<float>(range_.low) + at.height * static_cast<float>(range_.high - range_.low);

    // Un acorde nuevo cambia las cuerdas bajo la mano, y eso no las pulsa.
    const std::uint32_t notes = bow_colour(chord, tone_, instrument_).notes;
    if (notes != notes_ || chord.root_pc != root_) {
        const bool still = !has_pending();
        notes_ = notes;
        root_ = chord.root_pc;
        if (!has(aim_)) aim_ = nearest(pitch);
        place_ = still ? aim_ : nearest(static_cast<float>(place_));
        cross(place_, aim_, t, at);
        owed_ = still ? (static_cast<float>(aim_) > pitch ? 1 : -1) : 0;
    }
    if (owed_ != 0 && static_cast<float>(owed_) * (pitch - static_cast<float>(aim_)) >= kBowStickiness) {
        place_ = next(aim_, -owed_);
        cross(place_, aim_, t, at);
        owed_ = 0;
    }

    // De una cuerda a la de al lado solo se pasa de verdad, más allá de la mitad: el pulso de la mano no la pulsa dos veces.
    const int before = aim_;
    for (const int way : {1, -1}) {
        for (int other = next(aim_, way); other != aim_; other = next(aim_, way)) {
            const float apart = static_cast<float>(std::abs(other - aim_));
            const float past = static_cast<float>(way) * (pitch - 0.5f * static_cast<float>(aim_ + other));
            if (past <= std::min(kBowStickiness, kEdgeShare * apart)) break;
            aim_ = other;
        }
    }
    cross(before, aim_, t, at);
    if (aim_ != before) owed_ = 0;

    if (!has_pending() || t < last_ + feel_.gap_s - kRounding) return std::nullopt;
    const int way = aim_ > place_ ? 1 : -1;
    int left = 0;
    for (int midi = place_; midi != aim_; midi = next(midi, way)) ++left;
    // Las que da tiempo a tocar antes de ir demasiado tarde; si no caben todas, de dos en dos, de tres en tres…
    const int fit = 1 + std::max(0, static_cast<int>((moved_ + feel_.late_s - t) / feel_.gap_s));
    for (int skip = (left + fit - 1) / fit; skip > 0; --skip) place_ = next(place_, way);

    double& struck = struck_[static_cast<std::size_t>(place_ - range_.low)];
    if (t < struck + feel_.rebound_s) return std::nullopt;
    struck = last_ = t;
    const Crossing& crossed = crossing(place_);
    return Pluck{place_, feel_.strength(crossed.pressure), crossed.pan, t, crossed.at};
}

std::optional<Pluck> PluckRun::begin(const Score& score) noexcept {
    const BowPoint first = score.stroke.at(0.0);
    hand_.begin(score.instrument, score.stroke.tone, score.feel, first, score.chord_at(0.0));
    steps_ = 0;
    running_ = true;
    const Pluck pluck = hand_.strike(0.0, first.pressure);
    return score.stroke.is_open(0.0) ? std::optional(pluck) : std::nullopt;
}

void PluckRun::join(const Score& score, double t) noexcept {
    const double beat = t * score.rate;
    hand_.begin(score.instrument, score.stroke.tone, score.feel, score.stroke.at(beat), score.chord_at(beat));
    steps_ = static_cast<std::uint32_t>(t / kPluckStep);
    running_ = true;
}

bool PluckRun::advance(const Score& score, double t, std::optional<Pluck>& pluck) noexcept {
    pluck.reset();
    const double at = (steps_ + 1) * kPluckStep, beat = at * score.rate;
    if (!running_ || at > t) return false;
    ++steps_;
    // Levantado el lápiz, solo queda acabar el abanico; de un toque más corto que la espera, nada.
    if (beat > score.stroke.length() + kPluckStep * score.rate && (at < score.feel.wait_s || !hand_.has_pending())) {
        running_ = false;
        return false;
    }
    pluck = hand_.step(at, score.stroke.at(beat), score.chord_at(beat));
    if (pluck && !score.stroke.is_open(pluck->crossed * score.rate)) pluck.reset();
    return true;
}

std::vector<Pluck> list_plucks(const BowStroke& stroke, Instrument instrument, const HarmonyEngine& harmony, double scene_beat, double bpm, const PluckFeel& feel) {
    std::vector<Pluck> list;
    if (stroke.count == 0 || !can_pluck(instrument) || !(bpm > 0.0)) return list;
    const PluckRun::Score score{stroke, harmony, instrument, feel, scene_beat, bpm / 60.0};
    PluckRun run;
    std::optional<Pluck> pluck = run.begin(score);
    do {
        if (pluck) list.push_back(*pluck);
    } while (run.advance(score, std::numeric_limits<double>::infinity(), pluck));
    return list;
}

bool rings_on(const Chord& chord, Tone tone, Instrument instrument, int midi) noexcept {
    return in_colour(chord, colour_of(chord, Tone::Natural), midi) || in_colour(chord, bow_colour(chord, tone, instrument), midi);
}

} // namespace chroma
