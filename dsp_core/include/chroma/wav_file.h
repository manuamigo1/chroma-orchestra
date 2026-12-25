#pragma once

#include <cstdint>
#include <filesystem>
#include <fstream>
#include <vector>

namespace chroma {

// WAV estéreo PCM de 24 bits, escrito por bloques: el tamaño se anota al cerrar. Con 24 bits el error queda
// por debajo de -138 dBFS, así que no hace falta dither y el silencio del final son ceros exactos.
class WavFile {
public:
    static constexpr std::uint32_t kChannels = 2, kBytes = 3; // Por muestra
    static constexpr std::uint32_t kHeaderBytes = 44;

    bool open(const std::filesystem::path& path, std::uint32_t sample_rate);
    bool write(const float* interleaved_stereo, std::uint32_t frames); // Acota a [-1, 1]; un NaN es silencio
    bool close(); // false si algo no se pudo escribir

private:
    void write_header();

    std::ofstream file_;
    std::vector<char> bytes_;
    std::uint32_t sample_rate_ = 0, data_bytes_ = 0;
};

} // namespace chroma
