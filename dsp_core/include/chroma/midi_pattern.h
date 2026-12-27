#pragma once

#include <array>
#include <cstddef>

#include "chroma/harmony_engine.h"

namespace chroma {

struct PatternEvent {
    double start_beat = 0.0;
    double duration_beat = 1.0;
    RelativeNote note;
    float velocity = 0.8f;
};

// Patrón en bucle, relativo al acorde y de capacidad fija. Los eventos se
// mantienen ordenados por start_beat.
class MidiPattern {
public:
    static constexpr std::size_t kMaxEvents = 256; // Una mano izquierda a dos voces, en corcheas y 16 compases

    MidiPattern() noexcept = default;
    MidiPattern(Mode mode, double length_beats) noexcept
        : mode_(mode), length_beats_(length_beats > 0.0 ? length_beats : 4.0) {}

    // Devuelve false si el patrón está lleno o el evento no cabe en él.
    bool add(const PatternEvent& event) noexcept {
        if (count_ == kMaxEvents || !(event.start_beat >= 0.0) ||
            !(event.start_beat < length_beats_) || !(event.duration_beat > 0.0)) {
            return false;
        }
        std::size_t i = count_++;
        for (; i > 0 && events_[i - 1].start_beat > event.start_beat; --i) {
            events_[i] = events_[i - 1];
        }
        events_[i] = event;
        return true;
    }

    std::size_t size() const noexcept { return count_; }
    const PatternEvent& operator[](std::size_t i) const noexcept { return events_[i]; }
    double length_beats() const noexcept { return length_beats_; }
    Mode mode() const noexcept { return mode_; }

private:
    Mode mode_ = Mode::AMinor;
    double length_beats_ = 4.0;
    std::size_t count_ = 0;
    std::array<PatternEvent, kMaxEvents> events_{};
};

} // namespace chroma
