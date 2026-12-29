#include "stream_health.h"

#ifdef __ANDROID__
#include <dlfcn.h>

#include <cstdint>
#include <ctime>
#endif

namespace chroma {

#if defined(__ANDROID__) && defined(MA_SUPPORT_AAUDIO)
void read_stream_health(ma_device& device, int& cuts, double& latency_ms) {
    ma_context* const context = device.pContext;
    if (!context || context->backend != ma_backend_aaudio) return;
    // miniaudio no las carga. La biblioteca ya está abierta mientras lo esté el contexto.
    void* const library = context->aaudio.hAAudio;
    const auto get_cuts = reinterpret_cast<std::int32_t (*)(void*)>(dlsym(library, "AAudioStream_getXRunCount"));
    const auto get_written = reinterpret_cast<std::int64_t (*)(void*)>(dlsym(library, "AAudioStream_getFramesWritten"));
    const auto get_timestamp =
        reinterpret_cast<std::int32_t (*)(void*, clockid_t, std::int64_t*, std::int64_t*)>(dlsym(library, "AAudioStream_getTimestamp"));

    ma_mutex_lock(&device.aaudio.rerouteLock); // Al cambiar de altavoz a auriculares, miniaudio cierra esta salida y abre otra
    if (void* const stream = device.aaudio.pStreamPlayback) {
        if (get_cuts) cuts = get_cuts(stream);
        std::int64_t shown = 0, shown_at = 0;
        if (get_written && get_timestamp && get_timestamp(stream, CLOCK_MONOTONIC, &shown, &shown_at) == 0) {
            const std::int64_t written = get_written(stream);
            timespec now{};
            clock_gettime(CLOCK_MONOTONIC, &now);
            const double since = static_cast<double>(now.tv_sec) * 1e9 + static_cast<double>(now.tv_nsec) - static_cast<double>(shown_at);
            latency_ms = static_cast<double>(written - shown) * 1000.0 / device.playback.internalSampleRate - since * 1e-6;
        }
    }
    ma_mutex_unlock(&device.aaudio.rerouteLock);
}
#else
void read_stream_health(ma_device&, int&, double&) {}
#endif

} // namespace chroma
