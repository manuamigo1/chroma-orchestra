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

// Ganancia que llega de verdad a su destino: en 1 no toca la señal ni un bit, y en 0 calla del todo. Guarda lo
// que falta, no el valor: así el redondeo no la deja atascada a las puertas.
class LevelSmoother {
public:
    void prepare(double sample_rate, double time_constant_s) noexcept {
        keep_ = static_cast<float>(std::exp(-1.0 / (time_constant_s * sample_rate)));
    }
    void snap(float value) noexcept {
        target_ = value;
        left_ = 0.0f;
    }
    void set_target(float value) noexcept {
        left_ += target_ - value;
        target_ = value;
    }
    float next() noexcept {
        left_ = std::abs(left_) < 1.0e-6f ? 0.0f : left_ * keep_;
        return target_ + left_;
    }
    bool is_silent() const noexcept { return target_ == 0.0f && left_ == 0.0f; }

private:
    float keep_ = 0.0f;
    float target_ = 1.0f;
    float left_ = 0.0f;
};

} // namespace chroma
