#pragma once

#include <array>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

#include "chroma/harmony_engine.h"
#include "chroma/layer_config.h"

namespace chroma {

inline constexpr int kRoleCount = 5; // Cello, viola, arpa, clarinete y celesta
inline constexpr double kBeatsPerBar = 4.0;

// Escena lista para el motor: la armonía y lo que toca cada papel. No usa memoria
// dinámica, así que el hilo de audio puede copiarla.
struct Scene {
    double bpm = 120.0;
    HarmonyEngine harmony;
    std::array<LayerConfig, kRoleCount> parts{};
    std::uint32_t tag = 0; // La elige quien la pide; vuelve en EngineFeedback al entrar
};

// Escena tal como se escribe o se importa. Lo que sigue es SOLO del hilo de control:
// reserva memoria.
struct SceneSpec {
    std::string name;
    Mode mode = Mode::AMinor; // Carácter mayor o menor; la tonalidad puede ser cualquiera
    double bpm = 120.0;
    std::vector<ProgressionStep> steps;
};

// `tones` y `key` son clases de altura (0 = Do). La escala contiene todas las notas del
// acorde y se completa con las de `key`. Falla con más de 7 notas distintas.
std::optional<Chord> make_chord(int root_pc, int bass_pc, std::span<const int> tones,
                                std::span<const int> key);

// Escribe las cinco partes: voces conducidas con el mínimo movimiento y ninguna nota
// mantenida sobre un acorde al que no pertenece. Si no es posible, explica por qué.
std::optional<Scene> arrange_scene(const SceneSpec& spec, std::string& error);

// Lee un archivo .chroma-scene (tools/import_progressions.py).
std::optional<SceneSpec> parse_scene(std::string_view text, std::string& error);

} // namespace chroma
