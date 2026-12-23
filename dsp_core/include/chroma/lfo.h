#pragma once

#include <cmath>

namespace chroma {

// Oscilador lento de un seno aproximado (parábola corregida, error < 0.1 %).
class Lfo {
public:
    void prepare(double sample_rate, double hz) noexcept {
        increment_ = static_cast<float>(hz / sample_rate);
        reset();
    }
    // Empieza en el mínimo, con pendiente nula.
    void reset() noexcept { phase_ = 0.0f; }

    // De 0 a 1, empezando en 0.
    float next_unipolar() noexcept {
        phase_ += increment_;
        if (phase_ >= 1.0f) phase_ -= 1.0f;
        // Adelanta tres cuartos de ciclo: el seno vale -1 con fase 0.
        const float shifted = phase_ < 0.25f ? phase_ + 0.75f : phase_ - 0.25f;
        const float x = 2.0f * shifted - 1.0f;
        const float parabola = -4.0f * x * (1.0f - std::abs(x));
        return 0.5f + 0.5f * (0.775f * parabola + 0.225f * parabola * std::abs(parabola));
    }

private:
    float phase_ = 0.0f;
    float increment_ = 0.0f;
};

} // namespace chroma
