#pragma once

#include <atomic>
#include <chrono>
#include <cstdint>

namespace chroma {

// Lo que le cuesta el audio a esta máquina entre dos lecturas (AudioDevice::read_meter).
struct AudioMeterReading {
    std::uint64_t blocks = 0;
    std::uint64_t late = 0;     // Bloques que han tardado más de lo que duran
    double load = 0.0;          // Tiempo de cálculo entre tiempo de música: 1 = el hilo entero
    double worst = 0.0;         // Lo mismo, del peor bloque
    int cuts = -1;              // Cortes desde que se abrió la salida, según el sistema; -1 si no lo dice
    double latency_ms = -1.0;   // De que el motor escribe una muestra a que suena; -1 si no lo dice
    // Su búfer, en muestras del dispositivo; a 0 si el sistema no lo dice. Hoy solo AAudio.
    int burst = 0;              // Lo que se lleva de una vez
    int buffer = 0;             // Lo que se guarda por delante: casi todo el retraso
    int capacity = 0;
    bool low_latency = false;   // Si ha concedido el camino rápido
    bool exclusive = false;
    int mapped = -1;            // 1 si escribe directamente en la memoria del dispositivo (MMAP); -1 si no lo dice
};

// Lo escribe el hilo de audio y lo lee el de control. Solo mira el reloj, y no espera a nadie.
class AudioMeter {
public:
    using Clock = std::chrono::steady_clock;

    void turn_on(bool on) noexcept { on_.store(on, std::memory_order_relaxed); }
    bool is_on() const noexcept { return on_.load(std::memory_order_relaxed); }

    // Hilo de audio.
    void add(Clock::duration spent, std::uint32_t frames, std::uint32_t sample_rate) noexcept {
        const auto spent_ns = static_cast<std::uint64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(spent).count());
        const std::uint64_t lasts_ns = std::uint64_t{frames} * 1'000'000'000u / sample_rate;
        if (lasts_ns == 0) return;
        blocks_.fetch_add(1, std::memory_order_relaxed);
        spent_.fetch_add(spent_ns, std::memory_order_relaxed);
        lasts_.fetch_add(lasts_ns, std::memory_order_relaxed);
        if (spent_ns > lasts_ns) late_.fetch_add(1, std::memory_order_relaxed);
        const float share = static_cast<float>(spent_ns) / static_cast<float>(lasts_ns);
        if (share > worst_.load(std::memory_order_relaxed)) worst_.store(share, std::memory_order_relaxed);
    }

    // Hilo de control. Empieza otra cuenta.
    AudioMeterReading read() noexcept {
        AudioMeterReading reading;
        reading.blocks = blocks_.exchange(0, std::memory_order_relaxed);
        reading.late = late_.exchange(0, std::memory_order_relaxed);
        const std::uint64_t spent = spent_.exchange(0, std::memory_order_relaxed);
        const std::uint64_t lasts = lasts_.exchange(0, std::memory_order_relaxed);
        reading.load = lasts > 0 ? static_cast<double>(spent) / static_cast<double>(lasts) : 0.0;
        reading.worst = worst_.exchange(0.0f, std::memory_order_relaxed);
        return reading;
    }

private:
    std::atomic<bool> on_{false};
    std::atomic<std::uint64_t> blocks_{0}, late_{0}, spent_{0}, lasts_{0}; // Los tiempos, en ns
    std::atomic<float> worst_{0.0f};
};

} // namespace chroma
