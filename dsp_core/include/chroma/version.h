#pragma once

namespace chroma {

// Cómo suena el motor. Va en la cabecera de cada obra guardada, para saber al abrirla si aquí puede sonar distinta. Se
// sube cada vez que cambie a propósito alguna huella de dsp_test (check_unchanged) o lo que escribe el arreglador.
inline constexpr int kSoundVersion = 1;

} // namespace chroma
