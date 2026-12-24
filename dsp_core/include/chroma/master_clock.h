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
        anchor_sample_ = 0;
        anchor_beat_ = 0.0;
    }
    // Cambia el tempo sin mover el beat actual: los beats se cuentan desde aquí.
    void set_bpm(double sample_rate, double bpm) noexcept {
        anchor_beat_ = beats();
        anchor_sample_ = position_;
        samples_per_beat_ = sample_rate * 60.0 / bpm;
    }
    // Igual, cuando se sabe que esta muestra es la de `beat`: evita arrastrar el redondeo.
    void set_bpm_at(double sample_rate, double bpm, double beat) noexcept {
        set_bpm(sample_rate, bpm);
        anchor_beat_ = beat;
    }
    void advance(std::uint32_t frames) noexcept { position_ += frames; }

    double samples_per_beat() const noexcept { return samples_per_beat_; }
    std::uint64_t position() const noexcept { return position_; }
    double beats() const noexcept {
        return anchor_beat_ + static_cast<double>(position_ - anchor_sample_) / samples_per_beat_;
    }
    std::uint64_t sample_at(double beat) const noexcept {
        // El desfase puede ser negativo si el beat es anterior al último cambio de tempo.
        const auto offset = std::llround((beat - anchor_beat_) * samples_per_beat_);
        return static_cast<std::uint64_t>(static_cast<std::int64_t>(anchor_sample_) + offset);
    }

private:
    double samples_per_beat_ = 24000.0;
    std::uint64_t position_ = 0;
    std::uint64_t anchor_sample_ = 0; // Punto del último cambio de tempo
    double anchor_beat_ = 0.0;
};

} // namespace chroma
