#pragma once

#include <array>
#include <atomic>
#include <cstdint>
#include <memory>
#include <thread>
#include <vector>

#include "chroma/offline_render.h"

namespace chroma {

// Una Score tocada en memoria para poder recorrerla. La escribe un hilo propio de baja prioridad, bastante más
// deprisa de lo que se oye, así que se puede empezar a escuchar sin esperar al final. Aparte del sonido guarda cuánto
// suena cada capa en cada paso, que es lo que enseña el dibujo.
// El hilo de audio solo llama a frames(), ready() y read(): ni esperan ni reservan memoria.
class ReplaySound {
public:
    static constexpr std::uint32_t kStepsPerSecond = 30;
    using Levels = std::array<float, kLayerCount>;

    // `seconds` es lo que dura con su cola (ScoreRecorder::duration).
    ReplaySound(Score score, std::uint32_t sample_rate, double seconds);
    ~ReplaySound() { cancel(); }
    ReplaySound(const ReplaySound&) = delete;
    ReplaySound& operator=(const ReplaySound&) = delete;

    void cancel(); // Espera al hilo, unos milisegundos. Lo ya tocado se conserva

    std::uint32_t sample_rate() const noexcept { return sample_rate_; }
    std::uint64_t frames() const noexcept { return frames_; }
    std::uint64_t ready() const noexcept { return ready_.load(std::memory_order_acquire); } // Las que ya se pueden leer
    bool failed() const noexcept { return failed_.load(std::memory_order_acquire); } // Sin memoria
    // Una muestra ya lista, de 16 bits por canal: la mitad de memoria, y esto solo es para escuchar.
    void read(std::uint64_t frame, float& left, float& right) const noexcept {
        const std::int16_t* const at = chunks_[frame / kChunk].get() + 2 * (frame % kChunk);
        left = static_cast<float>(at[0]) * kUnit;
        right = static_cast<float>(at[1]) * kUnit;
    }
    // Lo que suena cada capa al acabar ese paso; ceros si aún no se sabe. No es para el hilo de audio.
    Levels levels(std::uint64_t step) const noexcept;

private:
    static constexpr std::uint64_t kChunk = 1u << 16; // Muestras de cada trozo: se reservan según hacen falta
    static constexpr float kUnit = 1.0f / 32767.0f;

    void play(Score score);

    std::uint32_t sample_rate_;
    std::uint64_t frames_;
    std::vector<std::unique_ptr<std::int16_t[]>> chunks_; // Su tamaño no cambia
    std::vector<Levels> levels_;
    std::atomic<std::uint64_t> ready_{0};
    std::atomic<std::uint64_t> steps_{0};
    std::atomic<bool> cancelled_{false};
    std::atomic<bool> failed_{false};
    std::thread thread_;
};

} // namespace chroma
