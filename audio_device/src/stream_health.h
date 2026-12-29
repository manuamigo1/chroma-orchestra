#pragma once

#include "miniaudio.h"

namespace chroma {

// Lo que el sistema sabe de su propia salida: cortes desde que se abrió y retraso hasta que suena. Solo en Android, con
// AAudio; en lo demás los deja como están. Hilo de control, con el dispositivo abierto.
void read_stream_health(ma_device& device, int& cuts, double& latency_ms);

} // namespace chroma
