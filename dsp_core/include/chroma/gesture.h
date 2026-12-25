#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>

#include "chroma/instrument_voice.h"

namespace chroma {

// El color del trazo: qué notas del acorde vigente prefiere su capa. Nunca sale de él.
enum class Tone : std::uint8_t {
    Natural, // Lo propio de cada instrumento
    Dark,    // Tierras: fundamental y quinta
    Middle,  // Cuerpo: la tercera y la tríada
    Light,   // Luces: séptimas, novenas y demás tensiones; si no hay, la octava alta
};

// Cuántas notas del acorde suenan a la vez. Solo la viola, el colchón.
enum class Voicing : std::uint8_t {
    Natural, // Las dos o tres voces escritas
    Air,     // Solo la más aguda
    Full,    // El acorde completo, a 3 o 4 voces
    Root,    // Solo la fundamental
};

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
    // progresión o, si la escena tiene dos secciones, mientras no cambie la que suena. Mientras
    // dure, lo demás no cuenta.
    bool held = false;
    // Beats que dura el motivo de la capa: 1, 2, 4 u 8. Se repite adaptado a cada acorde. 0 = la
    // frase completa, sin motivo.
    float cycle_beats = 0.0f;
    Tone tone = Tone::Natural;
    Voicing voicing = Voicing::Natural;
    // Simetría arriba y abajo: una voz más que refleja a la capa (mirror_voice.h). Solo entra si
    // sobra sitio en las 24, y es la primera que se va cuando falta.
    bool mirror_voice = false;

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

// El color con el que cada instrumento suena como siempre.
constexpr Tone home_tone(Instrument instrument) noexcept {
    return instrument == Instrument::Cello ? Tone::Dark : instrument == Instrument::Celesta ? Tone::Light : Tone::Middle;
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
    if (gesture.held) return limited; // Una nota pedal no tiene motivo, color ni reflejo
    limited.mirror_voice = gesture.mirror_voice && instrument != Instrument::Cello; // Dos bajos embarran
    const float cycle = gesture.cycle_beats;
    if (cycle > 0.0f) { // El motivo ya dice a qué paso va
        limited.cycle_beats = cycle < 1.5f ? 1.0f : cycle < 3.0f ? 2.0f : cycle < 6.0f ? 4.0f : 8.0f;
        limited.time_scale = 1.0f;
    }
    if (gesture.tone != home_tone(instrument)) limited.tone = gesture.tone;
    if (instrument == Instrument::Viola) {
        limited.voicing = gesture.voicing;
        const bool shaped = limited.tone != Tone::Natural || limited.cycle_beats > 0.0f;
        if (shaped && limited.voicing == Voicing::Natural) limited.voicing = Voicing::Full;
        if (limited.voicing != Voicing::Natural) limited.register_shift = 0; // La altura ya es la del acorde
    }
    return limited;
}

} // namespace chroma
