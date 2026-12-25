#pragma once

#include <algorithm>
#include <cmath>
#include <numbers>

#include "chroma/instrument_voice.h"
#include "chroma/smoother.h"

namespace chroma {

// Dónde se sienta cada instrumento: lo lejano llega más por la sala que de frente. Multiplica su envío.
struct Seat {
    float early, tail;
    float body; // Cuánto ocupa por sí mismo, a lo ancho
};
constexpr Seat seat_of(Instrument instrument) noexcept {
    switch (instrument) {
        case Instrument::Cello: return {0.90f, 0.85f, 0.50f};
        case Instrument::Harp: return {1.05f, 1.05f, 1.10f};
        case Instrument::Clarinet: return {1.20f, 1.25f, 0.80f};
        case Instrument::Celesta: return {1.10f, 1.35f, 1.10f};
        case Instrument::Viola: break;
    }
    return {1.0f, 1.0f, 1.0f};
}

// Último cuidado de la imagen estéreo. Solo toca la diferencia entre los dos lados (Side); lo que
// comparten (Mid), que es lo que se oye en mono, sale intacto.
//   - Los graves se quedan en el centro.
//   - Si la diferencia llega a pesar casi tanto como lo común, cede despacio: así las dos salidas nunca
//     van a contrafase.
class StereoStage {
public:
    static constexpr double kCentreHz = 140.0;
    static constexpr float kWiden = 1.18f;    // La diferencia, un poco más grande: +1,4 dB
    static constexpr float kMostSide = 0.50f; // Energía de Side sobre la de Mid: unos -3 dB

    void prepare(double sample_rate) noexcept {
        const double g = std::tan(std::numbers::pi * kCentreHz / sample_rate);
        low_coef_ = static_cast<float>(g / (1.0 + g));
        follow_ = static_cast<float>(1.0 - std::exp(-1.0 / (0.080 * sample_rate)));
        gain_.prepare(sample_rate, 0.030);
        gain_.snap(1.0f);
        low_ = mid_ = side_ = 0.0f;
    }
    void process(float& left, float& right) noexcept {
        const float mid = 0.5f * (left + right);
        // Un polo, no dos: gira menos la fase de Side y cada instrumento se queda en su sitio.
        const float in = 0.5f * (left - right), step = (in - low_) * low_coef_, low = low_ + step;
        low_ = low + step;
        const float side = kWiden * (in - low);
        mid_ += follow_ * (mid * mid - mid_);
        side_ += follow_ * (side * side - side_);
        gain_.set_target(side_ > kMostSide * mid_ + 1.0e-12f ? std::sqrt((kMostSide * mid_ + 1.0e-12f) / side_) : 1.0f);
        const float kept = side * gain_.next();
        left = mid + kept;
        right = mid - kept;
    }

private:
    float low_coef_ = 0.0f, low_ = 0.0f;
    float follow_ = 1.0f, mid_ = 0.0f, side_ = 0.0f;
    OnePoleSmoother gain_;
};

} // namespace chroma
