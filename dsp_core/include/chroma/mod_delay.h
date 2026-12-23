#pragma once

#include <cmath>
#include <cstddef>
#include <vector>

namespace chroma {

// Línea de retardo corta con lectura fraccionaria (Hermite de 4 puntos). Solo
// prepare() reserva memoria.
class ModDelay {
public:
    static constexpr float kMinDelay = 1.0f; // Muestras que necesita la interpolación

    void prepare(double sample_rate, double max_seconds) {
        const double needed = max_seconds * sample_rate + kMinDelay + 4.0;
        std::size_t size = 16;
        while (static_cast<double>(size) < needed) size *= 2;
        buffer_.assign(size, 0.0f);
        write_ = 0;
    }

    void clear() noexcept {
        for (float& sample : buffer_) sample = 0.0f;
    }

    // `delay` en muestras, desde kMinDelay. Con un valor entero no altera la señal.
    float process(float in, float delay) noexcept {
        const std::size_t mask = buffer_.size() - 1;
        buffer_[write_ & mask] = in;
        const auto whole = static_cast<std::size_t>(delay);
        const float t = delay - static_cast<float>(whole);
        const std::size_t at = write_ - whole; // Sin signo: el desborde lo absorbe la máscara
        const float newer = buffer_[(at + 1) & mask];
        const float a = buffer_[at & mask];
        const float b = buffer_[(at - 1) & mask];
        const float older = buffer_[(at - 2) & mask];
        ++write_;

        const float c1 = 0.5f * (b - newer);
        const float c2 = newer - 2.5f * a + 2.0f * b - 0.5f * older;
        const float c3 = 0.5f * (older - newer) + 1.5f * (a - b);
        return ((c3 * t + c2) * t + c1) * t + a;
    }

private:
    std::vector<float> buffer_;
    std::size_t write_ = 0;
};

} // namespace chroma
