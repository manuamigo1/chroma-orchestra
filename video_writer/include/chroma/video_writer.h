#pragma once

#include <cstdint>
#include <filesystem>
#include <memory>
#include <string>

namespace chroma {

struct VideoFormat {
    std::uint32_t width = 1920; // Las dos medidas, pares: H.264 guarda el color a la mitad
    std::uint32_t height = 1080;
    std::uint32_t fps = 30;

    bool is_valid() const noexcept {
        return width >= 64 && height >= 64 && width <= 4096 && height <= 4096 && width % 2 == 0 && height % 2 == 0 && fps >= 1 && fps <= 120;
    }
    std::size_t frame_bytes() const noexcept { return static_cast<std::size_t>(width) * height * 4; }
    std::uint32_t bit_rate() const noexcept; // Holgado: 8 Mbps a 1920 x 1080 y 30 fps, para que la noche no salga a bandas
};

// Escribe un .mp4 (H.264 y AAC) con el codificador del sistema. Hay una implementación por plataforma.
// Todo va en un mismo hilo, también crearlo y destruirlo, y puede bloquear: nunca en el de Godot ni en el de audio.
// Imagen y sonido se entregan intercalados: los dos avanzan a la vez.
class VideoWriter {
public:
    static constexpr std::uint32_t kSampleRate = 48000; // La única que admiten los codificadores AAC de todas partes

    // El archivo solo está completo tras close(): destruirlo antes lo deja a medias, pero ya cerrado para poder borrarlo.
    virtual ~VideoWriter() = default;

    // La ruta puede llevar cualquier extensión.
    virtual bool open(const std::filesystem::path& path, const VideoFormat& format) = 0;
    // RGBA de 8 bits en sRGB, sin relleno entre filas y con la de arriba primero.
    virtual bool write_frame(const std::uint8_t* rgba) = 0;
    virtual bool write_audio(const float* interleaved_stereo, std::uint32_t frames) = 0;
    virtual bool close() = 0;

    const std::string& last_error() const noexcept { return error_; }

protected:
    std::string error_;
};

// null si el sistema no sabe codificar, p. ej. una edición N de Windows sin Media Foundation.
// Usa la tarjeta gráfica si sabe codificar; con `hardware` a false, nunca.
std::unique_ptr<VideoWriter> make_video_writer(bool hardware = true);
bool can_write_video(); // Se puede preguntar desde cualquier hilo

} // namespace chroma
