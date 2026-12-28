#include "chroma/bow_take.h"

#include <algorithm>

namespace chroma {

void BowTake::begin(double bpm, double seconds, const Sample& sample) noexcept {
    stroke_.count = 0;
    beats_per_second_ = bpm / 60.0;
    from_ = seconds;
    last_at_ = 0.0;
    next_ = 1;
    last_ = sample;
    open_ = true;
    put(0.0, sample);
}

void BowTake::add(double seconds, const Sample& sample) noexcept {
    const double at = seconds - from_;
    if (!open_ || !(at >= last_at_)) return;
    for (; static_cast<double>(next_) / kPointsPerSecond <= at; ++next_) {
        const double due = static_cast<double>(next_) / kPointsPerSecond;
        const auto t = static_cast<float>(at > last_at_ ? (due - last_at_) / (at - last_at_) : 1.0);
        const auto mix = [t](float a, float b) { return a + t * (b - a); };
        put(due, {mix(last_.height, sample.height), mix(last_.pressure, sample.pressure), mix(last_.pan, sample.pan), mix(last_.place, sample.place)});
    }
    last_at_ = at;
    last_ = sample;
}

void BowTake::finish() noexcept {
    if (open_) put(last_at_, last_); // Si ha caído justo en la rejilla, ya está
    open_ = false;
}

void BowTake::put(double seconds, const Sample& sample) noexcept {
    const std::uint32_t before = stroke_.count;
    const std::size_t dropped = stroke_.add({static_cast<float>(seconds * beats_per_second_), sample.height, sample.pressure, sample.pan});
    if (dropped < BowStroke::kMaxPoints) {
        std::copy(places_.begin() + static_cast<std::ptrdiff_t>(dropped) + 1, places_.end(), places_.begin() + static_cast<std::ptrdiff_t>(dropped));
    } else if (stroke_.count == before) {
        return;
    }
    places_[stroke_.count - 1] = sample.place;
}

} // namespace chroma
