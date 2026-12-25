#pragma once

#include <cstdint>

namespace chroma {

// RGBA sRGB de 0 a 255 a NV12 BT.709 de rango limitado (Y de 16 a 235): lo que esperan todos los reproductores.
// Las dos imágenes van sin relleno y con la fila de arriba primero; la segunda ocupa ancho x alto x 3/2.
void rgba_to_nv12(const std::uint8_t* rgba, std::uint32_t width, std::uint32_t height, std::uint8_t* nv12) noexcept;

} // namespace chroma
