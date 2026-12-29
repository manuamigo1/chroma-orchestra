#pragma once

#include "chroma/audio_meter.h"
#include "miniaudio.h"

namespace chroma {

// Lo que el sistema sabe de su propia salida: cortes desde que se abrió, retraso hasta que suena y su búfer. Solo en Android, con
// AAudio; en lo demás devuelve false y no toca nada. Con el dispositivo abierto, nunca desde el hilo de audio: puede esperar.
bool read_stream_health(ma_device& device, AudioMeterReading& reading);

// Lo mismo, solo con lo que hace falta para ajustar el búfer. `stream` dice cuál es: al cambiar de altavoz a auriculares es otra.
struct StreamBuffer {
    const void* stream = nullptr;
    int burst = 0;
    int size = 0;
    int capacity = 0;
    int cuts = 0;
};
bool read_stream_buffer(ma_device& device, StreamBuffer& buffer);
int resize_stream_buffer(ma_device& device, const void* stream, int frames); // Lo que ha quedado, o negativo si no se puede o ya es otra

} // namespace chroma
