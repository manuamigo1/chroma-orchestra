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

// Envío a un bus: igual, pero al bajar llega a cero de verdad (desde -120 dB). El suavizado por sí
// solo se queda siempre a las puertas, y el bus no podría dormirse.
class SendSmoother {
public:
    void prepare(double sample_rate, double time_constant_s) noexcept { smoother_.prepare(sample_rate, time_constant_s); }
    void snap(float value) noexcept { smoother_.snap(target_ = value); }
    void set_target(float value) noexcept { smoother_.set_target(target_ = value); }
    float next() noexcept {
        const float value = smoother_.next();
        if (target_ == 0.0f && value < 1.0e-6f) smoother_.snap(0.0f);
        return value;
    }
    bool is_off() const noexcept { return target_ == 0.0f && smoother_.value() == 0.0f; }

private:
    OnePoleSmoother smoother_;
    float target_ = 0.0f;
};

} // namespace chroma
