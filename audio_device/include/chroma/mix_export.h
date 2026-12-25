#pragma once

#include <atomic>
#include <cstdint>
#include <filesystem>
#include <thread>

#include "chroma/offline_render.h"

namespace chroma {

enum class ExportState : std::uint8_t { Idle, Running, Done, Failed };

// Escribe una Score en un .wav desde un hilo propio de baja prioridad, sin compartir nada con el de audio.
// Mientras tanto el archivo es un temporal junto al definitivo: si se cancela o falla, no queda nada.
// Todos los métodos son del hilo de control.
class MixExport {
public:
    MixExport() = default;
    ~MixExport() { cancel(); }
    MixExport(const MixExport&) = delete;
    MixExport& operator=(const MixExport&) = delete;

    bool start(Score score, const std::filesystem::path& path); // false si ya hay una en curso
    void cancel(); // Espera a que el hilo termine, unos milisegundos, y borra lo escrito
    ExportState state() const noexcept { return state_.load(std::memory_order_acquire); }
    float progress() const noexcept { return progress_.load(std::memory_order_relaxed); } // [0, 1]

    static std::filesystem::path partial_path(std::filesystem::path path) { return path += ".parte"; }

private:
    bool write(Score score, const std::filesystem::path& partial);

    std::thread thread_;
    std::atomic<ExportState> state_{ExportState::Idle};
    std::atomic<float> progress_{0.0f};
    std::atomic<bool> cancelled_{false};
};

} // namespace chroma
