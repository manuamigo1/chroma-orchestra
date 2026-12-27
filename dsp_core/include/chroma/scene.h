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
    // Lo que toca cada papel en la sección B, si la armonía la tiene; `parts` es entonces la A.
    // Cambian las notas, no el instrumento ni el registro.
    std::array<MidiPattern, kRoleCount> parts_b{};
    // Papeles que tocan una partitura (piece.cpp): sus notas suenan tal cual, sin respiración ni gesto. Los demás improvisan
    // sobre sus acordes, como siempre.
    std::array<bool, kRoleCount> written{};
    std::uint32_t tag = 0; // La elige quien la pide; vuelve en EngineFeedback al entrar
};

inline bool has_written_parts(const Scene& scene) noexcept {
    for (const bool written : scene.written) {
        if (written) return true;
    }
    return false;
}

// ¿Tiene cada papel algo que tocar? Con dos secciones, cada parte dura lo que la suya.
inline bool is_complete(const Scene& scene) noexcept {
    const bool sections = scene.harmony.has_sections();
    for (std::size_t role = 0; role < scene.parts.size(); ++role) {
        const LayerConfig& part = scene.parts[role];
        if (part.pattern.size() == 0 || part.max_polyphony < 1) return false;
        if (!sections) continue;
        const MidiPattern& b = scene.parts_b[role];
        if (b.size() == 0 || b.length_beats() != scene.harmony.section_length(1) ||
            part.pattern.length_beats() != scene.harmony.section_length(0)) {
            return false;
        }
    }
    return true;
}

// Una nota de una partitura, tal como viene de un MIDI. Solo existe en el archivo y en el hilo de control: arrange_scene() la
// convierte en relativa a su acorde sin mover un semitono, también si es ajena a él.
struct PieceNote {
    int role = 0;
    double beat = 0.0;  // Desde el principio de su sección
    double beats = 1.0; // Puede pasar del final de la sección: la última suena hasta donde diga
    int midi = 60;
    int velocity = 80;  // De 1 a 127

    bool operator==(const PieceNote&) const = default;
};

// Escena tal como se escribe o se importa. Lo que sigue es SOLO del hilo de control:
// reserva memoria.
struct SceneSpec {
    std::string name;
    Mode mode = Mode::AMinor; // Carácter mayor o menor; la tonalidad puede ser cualquiera
    double bpm = 120.0;
    std::vector<ProgressionStep> steps; // Sección A, o la única
    std::vector<ProgressionStep> steps_b{}; // Sección B; vacía = no tiene
    std::vector<int> order{}; // 0 = A, 1 = B, hasta HarmonyEngine::kMaxOrder; vacío = A A B B
    // Solo en una pieza (chroma-piece). Un papel con notas las toca nota a nota; tiene que tenerlas en todas las secciones.
    std::vector<PieceNote> notes{};
    std::vector<PieceNote> notes_b{};
    std::vector<int> key{0, 2, 4, 5, 7, 9, 11}; // Con la que se completa la escala de cada acorde
    std::array<int, 2> meter{4, 4};             // Compases de cuatro negras: 4 4, 2 2...
};

// `tones` y `key` son clases de altura (0 = Do). La escala contiene todas las notas del
// acorde y se completa con las de `key`. Falla con más de 7 notas distintas.
std::optional<Chord> make_chord(int root_pc, int bass_pc, std::span<const int> tones,
                                std::span<const int> key);

// Escribe las cinco partes: voces conducidas con el mínimo movimiento y ninguna nota
// mantenida sobre un acorde al que no pertenece. Si no es posible, explica por qué. La sección
// A se escribe como si estuviera sola; la B, enlazada con el final y el principio de la A.
std::optional<Scene> arrange_scene(const SceneSpec& spec, std::string& error);

// Lee un archivo .chroma-scene (tools/import_progressions.py) o .chroma-piece (tools/import_piece.py).
std::optional<SceneSpec> parse_scene(std::string_view text, std::string& error);

// Lo contrario: solo la música (tempo, modo, acordes, forma y, en una pieza, sus notas), sin el nombre ni nada que diga de dónde salió. Leerlo da la
// misma escena si sus acordes vienen de parse_scene(); las propias llevan escalas que este formato no guarda.
std::string write_scene(const SceneSpec& spec);

} // namespace chroma
