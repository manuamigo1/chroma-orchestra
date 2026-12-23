#pragma once

#include <optional>

#include "chroma/scene.h"

namespace chroma {

// Escenas propias, sin material de terceros. Solo desde el hilo de control.
//   0 Brasas         La menor, 120   la de siempre: patrones escritos a mano
//   1 Alba           Re mayor, 96    luminosa, bajo que camina por inversiones y un sus final
//   2 Bruma          Fa dórico, 60   novenas y sus sobre un bajo casi quieto
//   3 Marea          Mi menor, 108   acordes cada 2 beats sobre un bajo que desciende
//   4 Constelación   La♭ lidio, 80   pedal de tónica y acordes de tonalidades lejanas
inline constexpr int kOwnSceneCount = 5;
inline constexpr const char* kOwnSceneNames[kOwnSceneCount] = {"Brasas", "Alba", "Bruma", "Marea",
                                                               "Constelación"};

std::optional<SceneSpec> own_scene_spec(int id); // Brasas no pasa por el arreglador, pero también la tiene
std::optional<Scene> own_scene(int id);

} // namespace chroma
