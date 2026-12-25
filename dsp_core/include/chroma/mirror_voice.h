#pragma once

#include <optional>
#include <span>

#include "chroma/breath.h"

namespace chroma {

// La voz espejo de un trazo con simetría arriba y abajo: el reflejo de una nota alrededor del centro
// del registro de su instrumento. Si la melodía sube, ella baja, y siempre cae en una nota del acorde
// vigente que admita el color de la capa. `sounding` son las notas que la capa ya tiene en el aire: el
// reflejo no se pega a ninguna. Si dura más que el acorde y no es también del siguiente, se acorta.
//
// Vacío si no hay ninguna nota buena cerca. Sin memoria dinámica: vale en el hilo de audio.
std::optional<BreathNote> mirror_note(const BreathNote& source, const LayerConfig& part, const HarmonyEngine& harmony,
                                      std::span<const int> sounding) noexcept;

} // namespace chroma
