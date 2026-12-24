#pragma once

#include <algorithm>
#include <cmath>

#include "chroma/instrument_voice.h"

namespace chroma {

// Lo que la forma de un trazo dice sobre cómo toca su capa. La interfaz lo mide una sola
// vez, al soltar el lápiz; aquí solo llegan estos valores. Los valores por defecto son
// neutros: la capa suena bit a bit como si no hubiera gesto.
struct LayerGesture {
    // Peldaños de la escala que sube o baja la capa, en [-7, 7]; 7 son una octava. Las notas
    // se mueven por la escalera del acorde vigente, así que nunca salen de la armonía.
    int register_shift = 0;
    float time_scale = 1.0f; // 0.5 = figuras el doble de largas; 2 = el doble de rápidas
    float density = 0.5f;    // [0, 1]: 0 = esqueleto, 1 = lleno de detalle
    // Nota pedal: una sola, grave, que no se mueve con los acordes en varias vueltas de la
    // progresión. Mientras dure, lo demás no cuenta.
    bool held = false;

    bool operator==(const LayerGesture&) const = default;
};

inline constexpr int kMaxRegisterShift = 7;

struct PitchRange {
    int low, high;
};

// Hasta dónde puede llevar el gesto a cada instrumento. Es más estrecho que lo que saben
// tocar las voces: ni el cello chilla arriba ni la celesta embarra abajo.
constexpr PitchRange gesture_range(Instrument instrument) noexcept {
    switch (instrument) {
        case Instrument::Cello: return {36, 64};
        case Instrument::Harp: return {43, 93};
        case Instrument::Clarinet: return {55, 89};
        case Instrument::Celesta: return {69, 100};
        case Instrument::Viola: break;
    }
    return {50, 84};
}

// Lo que ese instrumento admite de `gesture`; un NaN vale como neutro. Cello y viola nunca
// doblan la velocidad, y el cello solo se mueve por octavas: lleva el bajo real del acorde.
inline LayerGesture limit_gesture(LayerGesture gesture, Instrument instrument) noexcept {
    const bool bowed = instrument == Instrument::Cello || instrument == Instrument::Viola;
    int shift = std::clamp(gesture.register_shift, -kMaxRegisterShift, kMaxRegisterShift);
    if (instrument == Instrument::Cello) shift = shift >= 4 ? kMaxRegisterShift : shift <= -4 ? -kMaxRegisterShift : 0;
    const float scale = gesture.time_scale;
    LayerGesture limited;
    limited.register_shift = shift;
    limited.time_scale = scale > 0.0f && scale < 0.75f ? 0.5f : scale >= 1.5f && !bowed ? 2.0f : 1.0f;
    limited.held = gesture.held;
    if (!std::isnan(gesture.density)) limited.density = std::clamp(gesture.density, 0.0f, 1.0f);
    return limited;
}

} // namespace chroma
