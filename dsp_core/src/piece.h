#pragma once

#include <array>
#include <string>
#include <string_view>

#include "chroma/scene.h"

namespace chroma {

// Como se llama cada papel en un .chroma-piece, en el orden de role_layers.h.
inline constexpr std::array<std::string_view, kRoleCount> kPartNames{"cello", "viola", "harp", "clarinet", "celesta"};

// Sustituye en `scene`, ya arreglada, las partes que `spec` trae escritas. Devuelve por qué no puede, o vacío.
std::string write_notes(const SceneSpec& spec, Scene& scene);

// Lo mismo con los tramos de los papeles que improvisan.
std::string write_cues(const SceneSpec& spec, Scene& scene);

} // namespace chroma
