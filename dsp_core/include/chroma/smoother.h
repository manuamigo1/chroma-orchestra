#pragma once

#include <cmath>

namespace chroma {

// Suavizado exponencial de un polo, evaluado por muestra.
class OnePoleSmoother {
public:
    void prepare(double sample_rate, double time_constant_s) noexcept {
        coef_ = static_cast<float>(1.0 - std::exp(-1.0 / (time_constant_s * sample_rate)));
    }
    void snap(float value) noexcept { target_ = value_ = value; }
    void set_target(float value) noexcept { target_ = value; }
    float next() noexcept {
        value_ += coef_ * (target_ - value_);
        return value_;
    }
    float value() const noexcept { return value_; }

private:
    float coef_ = 1.0f;
    float target_ = 0.0f;
    float value_ = 0.0f;
};

} // namespace chroma
