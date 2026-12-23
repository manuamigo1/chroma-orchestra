#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <numbers>
#include <span>
#include <vector>

namespace chroma {

// Adapta una respuesta impulsiva a otra frecuencia de muestreo para que sus
// resonancias no cambien de tono. Reserva memoria: solo con el audio detenido.
inline std::vector<float> resample_ir(std::span<const float> ir, double from_rate, double to_rate) {
    if (from_rate == to_rate) return {ir.begin(), ir.end()};
    constexpr double kHalfWidth = 16.0;
    const double step = from_rate / to_rate;
    const double cutoff = std::min(1.0, 1.0 / step);
    const auto length = static_cast<std::size_t>(std::ceil(static_cast<double>(ir.size()) / step));
    std::vector<float> out(length);
    for (std::size_t n = 0; n < length; ++n) {
        const double centre = static_cast<double>(n) * step;
        double sum = 0.0;
        for (std::size_t k = 0; k < ir.size(); ++k) {
            const double x = (static_cast<double>(k) - centre) * cutoff;
            if (std::abs(x) >= kHalfWidth) continue;
            const double angle = std::numbers::pi * x;
            const double sinc = x == 0.0 ? 1.0 : std::sin(angle) / angle;
            sum += ir[k] * sinc * (0.5 + 0.5 * std::cos(angle / kHalfWidth));
        }
        out[n] = static_cast<float>(sum * cutoff * step);
    }
    return out;
}

// Convolución FIR directa: sin latencia y sin depender del tamaño de bloque.
class BodyFilter {
public:
    static constexpr std::uint32_t kMaxFrames = 16;

    // `ir` debe seguir viva mientras se use el filtro. Reserva memoria.
    void prepare(std::span<const float> ir) {
        ir_ = ir;
        history_.assign(ir.size() - 1 + kSpan, 0.0f);
        write_ = ir.size() - 1;
        silent_ = ir.size();
    }

    // Cambia la respuesta sin reservar memoria: la nueva debe medir lo mismo. Solo con el
    // filtro limpio, porque el historial se conserva.
    void set_response(std::span<const float> ir) noexcept { ir_ = ir; }

    void clear() noexcept {
        std::fill(history_.begin(), history_.end(), 0.0f);
        silent_ = ir_.size();
    }

    // Filtra en el sitio un máximo de kMaxFrames muestras.
    void process(float* samples, std::uint32_t frames) noexcept {
        const bool silence =
            std::all_of(samples, samples + frames, [](float v) { return v == 0.0f; });
        // Con entrada e historial a cero la salida es cero: una capa callada no cuesta.
        if (silence && silent_ >= ir_.size()) return;
        silent_ = silence ? silent_ + frames : 0;

        if (write_ + frames > history_.size()) {
            const std::size_t keep = ir_.size() - 1;
            std::copy(history_.begin() + static_cast<std::ptrdiff_t>(write_ - keep),
                      history_.begin() + static_cast<std::ptrdiff_t>(write_), history_.begin());
            write_ = keep;
        }
        float* const input = history_.data() + write_;
        std::copy(samples, samples + frames, input);
        write_ += frames;

        // Cada muestra suma sus productos siempre en el mismo orden, así que el
        // resultado es idéntico sea cual sea `frames`.
        std::array<float, kMaxFrames> sum{};
        if (frames == kMaxFrames) {
            convolve<kMaxFrames>(input, sum.data()); // Tamaño fijo: se vectoriza mejor
        } else {
            for (std::size_t tap = 0; tap < ir_.size(); ++tap) {
                for (std::uint32_t n = 0; n < frames; ++n) sum[n] += ir_[tap] * (input - tap)[n];
            }
        }
        std::copy(sum.begin(), sum.begin() + frames, samples);
    }

private:
    static constexpr std::size_t kSpan = 4096; // Muestras entre recolocaciones del historial

    template <std::uint32_t Frames>
    void convolve(const float* input, float* sum) const noexcept {
        for (std::size_t tap = 0; tap < ir_.size(); ++tap) {
            const float gain = ir_[tap];
            const float* const delayed = input - tap;
            for (std::uint32_t n = 0; n < Frames; ++n) sum[n] += gain * delayed[n];
        }
    }

    std::span<const float> ir_;
    std::vector<float> history_;
    std::size_t write_ = 0;
    std::size_t silent_ = 0;
};

} // namespace chroma
