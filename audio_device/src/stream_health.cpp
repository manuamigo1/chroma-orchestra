#include "stream_health.h"

#ifdef __ANDROID__
#include <dlfcn.h>

#include <cstdint>
#include <ctime>
#endif

namespace chroma {

#if defined(__ANDROID__) && defined(MA_SUPPORT_AAUDIO)
namespace {

constexpr std::int32_t kLowLatency = 12; // AAUDIO_PERFORMANCE_MODE_LOW_LATENCY
constexpr std::int32_t kExclusive = 0;   // AAUDIO_SHARING_MODE_EXCLUSIVE

// La salida abierta, sin que miniaudio la cierre mientras tanto: al cambiar de altavoz a auriculares cierra una y abre otra.
class OpenStream {
public:
    explicit OpenStream(ma_device& device) : device_(device) {
        const ma_context* const context = device.pContext;
        if (!context || context->backend != ma_backend_aaudio) return;
        library_ = context->aaudio.hAAudio; // Ya está abierta mientras lo esté el contexto
        ma_mutex_lock(&device_.aaudio.rerouteLock);
        is_locked_ = true;
        stream = device_.aaudio.pStreamPlayback;
    }
    ~OpenStream() {
        if (is_locked_) ma_mutex_unlock(&device_.aaudio.rerouteLock);
    }
    OpenStream(const OpenStream&) = delete;
    OpenStream& operator=(const OpenStream&) = delete;

    // miniaudio no carga estas funciones.
    template <typename Function>
    Function find(const char* name) const { return reinterpret_cast<Function>(dlsym(library_, name)); }
    std::int32_t ask(const char* name, std::int32_t otherwise) const {
        const auto get = find<std::int32_t (*)(void*)>(name);
        return get ? get(stream) : otherwise;
    }

    void* stream = nullptr;

private:
    ma_device& device_;
    void* library_ = nullptr;
    bool is_locked_ = false;
};

} // namespace

bool read_stream_health(ma_device& device, AudioMeterReading& reading) {
    const OpenStream open(device);
    if (!open.stream) return false;
    reading.cuts = open.ask("AAudioStream_getXRunCount", -1);
    reading.burst = open.ask("AAudioStream_getFramesPerBurst", 0);
    reading.buffer = open.ask("AAudioStream_getBufferSizeInFrames", 0);
    reading.capacity = open.ask("AAudioStream_getBufferCapacityInFrames", 0);
    reading.low_latency = open.ask("AAudioStream_getPerformanceMode", -1) == kLowLatency;
    reading.exclusive = open.ask("AAudioStream_getSharingMode", -1) == kExclusive;
    const auto is_mapped = open.find<bool (*)(void*)>("AAudioStream_isMMapUsed"); // No está en la documentación: puede faltar
    reading.mapped = is_mapped ? static_cast<int>(is_mapped(open.stream)) : -1;

    const auto get_written = open.find<std::int64_t (*)(void*)>("AAudioStream_getFramesWritten");
    const auto get_timestamp = open.find<std::int32_t (*)(void*, clockid_t, std::int64_t*, std::int64_t*)>("AAudioStream_getTimestamp");
    std::int64_t shown = 0, shown_at = 0;
    if (get_written && get_timestamp && get_timestamp(open.stream, CLOCK_MONOTONIC, &shown, &shown_at) == 0) {
        const std::int64_t written = get_written(open.stream);
        timespec now{};
        clock_gettime(CLOCK_MONOTONIC, &now);
        const double since = static_cast<double>(now.tv_sec) * 1e9 + static_cast<double>(now.tv_nsec) - static_cast<double>(shown_at);
        reading.latency_ms = static_cast<double>(written - shown) * 1000.0 / device.playback.internalSampleRate - since * 1e-6;
    }
    return true;
}

bool read_stream_buffer(ma_device& device, StreamBuffer& buffer) {
    const OpenStream open(device);
    if (!open.stream) return false;
    buffer.stream = open.stream;
    buffer.burst = open.ask("AAudioStream_getFramesPerBurst", 0);
    buffer.size = open.ask("AAudioStream_getBufferSizeInFrames", 0);
    buffer.capacity = open.ask("AAudioStream_getBufferCapacityInFrames", 0);
    buffer.cuts = open.ask("AAudioStream_getXRunCount", 0);
    return buffer.burst > 0 && buffer.size > 0;
}

int resize_stream_buffer(ma_device& device, const void* stream, int frames) {
    const OpenStream open(device);
    if (!open.stream || open.stream != stream) return -1;
    const auto resize = open.find<std::int32_t (*)(void*, std::int32_t)>("AAudioStream_setBufferSizeInFrames");
    return resize ? resize(open.stream, frames) : -1;
}
#else
bool read_stream_health(ma_device&, AudioMeterReading&) { return false; }
bool read_stream_buffer(ma_device&, StreamBuffer&) { return false; }
int resize_stream_buffer(ma_device&, const void*, int) { return -1; }
#endif

} // namespace chroma
