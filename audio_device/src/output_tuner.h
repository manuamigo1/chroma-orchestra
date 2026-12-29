#pragma once

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <mutex>
#include <thread>

#include "miniaudio.h"

namespace chroma {

// Ajusta en marcha el búfer de salida de AAudio (buffer_tuner.h). Va en su propio hilo: el de audio no puede tocarlo, y el
// principal se para mientras dibuja. En los demás sistemas no hay nada que ajustar y no arranca.
class OutputTuner {
public:
    ~OutputTuner() { stop(); }

    // Hilo de control. `device` tiene que estar abierto hasta stop().
    void start(ma_device& device);
    void stop();
    // A false, vuelve al búfer que da el sistema: para compararlos.
    void turn_on(bool on) { on_.store(on, std::memory_order_relaxed); }

    // Hilo de audio.
    bool is_watching() const noexcept { return watching_.load(std::memory_order_relaxed); }
    void add(double spent_seconds, std::uint32_t frames, std::uint32_t sample_rate) noexcept;

private:
    void run(ma_device& device);

    std::atomic<bool> on_{true};
    std::atomic<bool> watching_{false};
    std::atomic<float> need_{0.0f}; // El mayor desde la última mirada, en muestras del motor
    std::thread thread_;
    std::mutex mutex_; // Solo para despertar al hilo al cerrar
    std::condition_variable wake_;
    bool leaving_ = false;
};

} // namespace chroma
