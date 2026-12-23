#pragma once

#include <algorithm>
#include <cmath>
#include <numbers>

namespace chroma {

// Filtro de estado variable TPT de Andrew Simper (Cytomic). Es estable aunque
// la frecuencia de corte cambie de forma continua.
class Svf {
public:
    void set(double cutoff_hz, double q, double sample_rate) noexcept {
        const double fc = std::clamp(cutoff_hz, 10.0, 0.45 * sample_rate);
        const double g = std::tan(std::numbers::pi * fc / sample_rate);
        const double k = 1.0 / q;
        const double a1 = 1.0 / (1.0 + g * (g + k));
        k_ = static_cast<float>(k);
        a1_ = static_cast<float>(a1);
        a2_ = static_cast<float>(g * a1);
        a3_ = static_cast<float>(g * g * a1);
    }

    void reset() noexcept { ic1_ = ic2_ = 0.0f; }

    float lowpass(float in) noexcept {
        tick(in);
        return v2_;
    }

    // Paso banda con ganancia unidad en la frecuencia central.
    float bandpass(float in) noexcept {
        tick(in);
        return k_ * v1_;
    }

    float highpass(float in) noexcept {
        tick(in);
        return in - k_ * v1_ - v2_;
    }

private:
    void tick(float in) noexcept {
        const float v3 = in - ic2_;
        v1_ = a1_ * ic1_ + a2_ * v3;
        v2_ = ic2_ + a2_ * ic1_ + a3_ * v3;
        ic1_ = 2.0f * v1_ - ic1_;
        ic2_ = 2.0f * v2_ - ic2_;
    }

    float k_ = 1.0f, a1_ = 1.0f, a2_ = 0.0f, a3_ = 0.0f;
    float ic1_ = 0.0f, ic2_ = 0.0f;
    float v1_ = 0.0f, v2_ = 0.0f;
};

} // namespace chroma
