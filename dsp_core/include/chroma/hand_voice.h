#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <span>

#include "chroma/instrument_voice.h"

namespace chroma {

// Una nota que sigue a la mano mientras dura (bow.h): la cuerda frotada (bow_voice.h) y la caña soplada (blown_voice.h).
class IHandVoice : public IInstrumentVoice {
public:
    // Dónde está el dedo y cuánto aprieta el lápiz. Con presión 0 calla, sin soltar la nota.
    virtual void follow(float pressure, int midi) noexcept = 0;
};

// Del lápiz al instrumento. El lápiz llega arriba con poca fuerza: así el fuerte se guarda para el final, y volumen, timbre y
// ataque van juntos. Abajo es casi una recta, para que un roce siga sonando. 0 y 1 no se mueven.
inline float hand_weight(float pen) noexcept {
    constexpr float kEasy = 0.4f; // Lo que pesa la mano al rozar; con 1, lo mismo que el lápiz
    return pen * (kEasy + (1.0f - kEasy) * pen);
}

// Lo que hay que corregir una nota para que todo el registro suene parejo: {nota, dB}, de grave a agudo.
inline float even_gain(std::span<const std::array<float, 2>> even, float midi) noexcept {
    std::size_t i = 1;
    while (i + 1 < even.size() && midi > even[i][0]) ++i;
    const auto& [low, from] = even[i - 1];
    const auto& [high, to] = even[i];
    const float t = std::clamp((midi - low) / (high - low), 0.0f, 1.0f);
    return std::pow(10.0f, (from + t * (to - from)) / 20.0f);
}

} // namespace chroma
