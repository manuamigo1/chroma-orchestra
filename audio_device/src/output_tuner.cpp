#include "output_tuner.h"

#include <chrono>

#include "chroma/buffer_tuner.h"
#include "stream_health.h"

namespace chroma {
namespace {
constexpr auto kEvery = std::chrono::milliseconds(20); // Lo que se tarda en reaccionar, como mucho
}

void OutputTuner::start(ma_device& device) {
    stop();
    StreamBuffer buffer;
    if (!read_stream_buffer(device, buffer)) return;
    leaving_ = false;
    need_.store(0.0f, std::memory_order_relaxed);
    watching_.store(true, std::memory_order_relaxed);
    thread_ = std::thread([this, &device] { run(device); });
}

void OutputTuner::stop() {
    if (!thread_.joinable()) return;
    {
        const std::lock_guard lock(mutex_);
        leaving_ = true;
    }
    wake_.notify_all();
    thread_.join();
    watching_.store(false, std::memory_order_relaxed);
}

void OutputTuner::add(double spent_seconds, std::uint32_t frames, std::uint32_t sample_rate) noexcept {
    const auto need = static_cast<float>(BufferTuner::need_of(frames, spent_seconds * sample_rate));
    // El otro hilo solo lo pone a 0: si lo hace justo ahora, esta medida cuenta en la siguiente mirada.
    if (need > need_.load(std::memory_order_relaxed)) need_.store(need, std::memory_order_relaxed);
}

void OutputTuner::run(ma_device& device) {
    BufferTuner tuner;
    const void* stream = nullptr;
    int asked = 0;
    auto last = std::chrono::steady_clock::now();
    std::unique_lock lock(mutex_);
    while (!wake_.wait_for(lock, kEvery, [this] { return leaving_; })) {
        const auto now = std::chrono::steady_clock::now();
        const double seconds = std::chrono::duration<double>(now - last).count();
        last = now;
        StreamBuffer buffer;
        if (!read_stream_buffer(device, buffer)) continue; // Está cambiando de salida
        const double rate = device.playback.internalSampleRate;
        if (buffer.stream != stream || buffer.cuts < 0) { // La primera, o la de los auriculares: cada una con lo suyo
            stream = buffer.stream;
            asked = buffer.size;
            tuner.start(buffer.burst, buffer.size, buffer.capacity, buffer.cuts, rate);
        }
        const double need = need_.exchange(0.0f, std::memory_order_relaxed) * rate / device.sampleRate;
        const int tuned = tuner.next(need, buffer.cuts, seconds);
        const int wanted = on_.load(std::memory_order_relaxed) ? tuned : tuner.usual();
        if (wanted == asked) continue;
        if (resize_stream_buffer(device, stream, wanted) >= 0) asked = wanted; // Puede quedar en otro tamaño: no se insiste
    }
}

} // namespace chroma
