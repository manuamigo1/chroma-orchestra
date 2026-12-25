#pragma once

#include <array>
#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <filesystem>
#include <mutex>
#include <thread>
#include <vector>

#include "chroma/offline_render.h"
#include "chroma/video_writer.h"

namespace chroma {

enum class VideoState : std::uint8_t { Idle, Running, Done, Failed };

// Guarda un vídeo desde un hilo propio de baja prioridad: el hilo de control entrega los fotogramas y el otro los
// convierte, los codifica y les pone el sonido de la Score, que toca él mismo. Mientras tanto el archivo es un temporal
// junto al definitivo: si se cancela o falla, no queda nada.
// Todos los métodos son del hilo de control y ninguno espera, salvo cancel().
class VideoExport {
public:
    VideoExport() = default;
    ~VideoExport() { cancel(); }
    VideoExport(const VideoExport&) = delete;
    VideoExport& operator=(const VideoExport&) = delete;

    // false si ya hay uno en curso o no se puede. La Score suena a 48 kHz, sea cual sea la suya.
    bool start(Score score, const std::filesystem::path& path, const VideoFormat& format);
    // Copia un fotograma (VideoWriter::write_frame). false si la cola está llena: hay que volver a darle el mismo
    // más tarde, porque ninguno se pierde.
    bool push_frame(const std::uint8_t* rgba, std::size_t bytes);
    bool has_room() const;
    void finish(); // Ya no hay más fotogramas; el sonido que falte se añade entero
    void cancel(); // Espera a que el hilo termine y borra lo escrito

    VideoState state() const noexcept { return state_.load(std::memory_order_acquire); }
    float progress() const noexcept { return progress_.load(std::memory_order_relaxed); } // [0, 1], por el sonido
    std::uint32_t frames_written() const noexcept { return written_.load(std::memory_order_relaxed); }

    static std::filesystem::path partial_path(std::filesystem::path path) { return path += ".parte"; }

private:
    static constexpr std::size_t kQueue = 4;

    bool write(Score score, const std::filesystem::path& partial);
    bool next_frame(std::vector<std::uint8_t>& frame); // false al acabar o al cancelar

    std::thread thread_;
    std::atomic<VideoState> state_{VideoState::Idle};
    std::atomic<float> progress_{0.0f};
    std::atomic<std::uint32_t> written_{0};
    std::atomic<bool> cancelled_{false};
    VideoFormat format_;

    mutable std::mutex mutex_;
    std::condition_variable arrived_;
    std::array<std::vector<std::uint8_t>, kQueue> queue_; // Se reutilizan: a 1920 x 1080 son 8 MB cada uno
    std::size_t first_ = 0;
    std::size_t waiting_ = 0;
    bool finished_ = false;
};

} // namespace chroma
