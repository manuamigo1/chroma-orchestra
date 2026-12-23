#pragma once

#include <cmath>
#include <cstdint>

namespace chroma {

// Reloj maestro: la única fuente de tiempo es un contador entero de muestras,
// así que los beats se derivan de él y no acumulan deriva.
class MasterClock {
public:
    void prepare(double sample_rate, double bpm) noexcept {
        samples_per_beat_ = sample_rate * 60.0 / bpm;
        position_ = 0;
    }
    void advance(std::uint32_t frames) noexcept { position_ += frames; }

    std::uint64_t position() const noexcept { return position_; }
    double beats() const noexcept { return static_cast<double>(position_) / samples_per_beat_; }
    std::uint64_t sample_at(double beat) const noexcept {
        return static_cast<std::uint64_t>(std::llround(beat * samples_per_beat_));
    }

private:
    double samples_per_beat_ = 24000.0;
    std::uint64_t position_ = 0;
};

} // namespace chroma
