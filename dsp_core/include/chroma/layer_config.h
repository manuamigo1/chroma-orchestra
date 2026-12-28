#pragma once

#include <cstdint>

#include "chroma/bow.h"
#include "chroma/bowed_string_voice.h"
#include "chroma/gesture.h"
#include "chroma/instrument_voice.h"
#include "chroma/midi_pattern.h"

namespace chroma {

struct LayerConfig {
    MidiPattern pattern;
    Instrument instrument = Instrument::Viola;
    BowedStringPreset preset = kViola; // Solo para la viola
    int register_base = 48;  // La fundamental cae en [register_base, register_base + 11]
    int max_polyphony = 6;   // Vientos: 1, o 2 en divisi
    int role = -1;           // Papel de la escena que toca (role_layers.h); -1 = patrón fijo
    LayerGesture gesture;    // Solo lo interpretan las capas que respiran (breath.h)
    // Los 32 tramos del ciclo de la capa, del bit 0 en adelante. En un tramo a 0 la capa calla.
    std::uint32_t phase_mask = 0xFFFFFFFFu;
    // Capa de arco (bow.h): solo suena lo que se frota en ella. Ni patrón, ni gesto, ni máscara: eso lo lleva cada trazo.
    bool bowed = false;
};

// ¿Tiene algo que tocar? Lo que no, lo rechaza el motor.
inline bool is_playable(const LayerConfig& config) noexcept {
    return config.max_polyphony >= 1 && (config.bowed ? can_bow(config.instrument) : config.pattern.size() > 0);
}

} // namespace chroma
