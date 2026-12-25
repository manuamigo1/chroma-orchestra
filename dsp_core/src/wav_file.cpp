#include "chroma/wav_file.h"

#include <algorithm>
#include <cmath>

namespace chroma {

bool WavFile::open(const std::filesystem::path& path, std::uint32_t sample_rate) {
    sample_rate_ = sample_rate;
    data_bytes_ = 0;
    file_.open(path, std::ios::binary | std::ios::trunc);
    write_header();
    return file_.good();
}

void WavFile::write_header() {
    const auto put = [this](std::uint32_t value, int bytes) {
        for (int i = 0; i < bytes; ++i) file_.put(static_cast<char>((value >> (8 * i)) & 0xFF));
    };
    file_ << "RIFF";
    put(kHeaderBytes - 8 + data_bytes_, 4);
    file_ << "WAVEfmt ";
    put(16, 4); // Tamaño del bloque fmt
    put(1, 2);  // PCM
    put(kChannels, 2);
    put(sample_rate_, 4);
    put(sample_rate_ * kChannels * kBytes, 4);
    put(kChannels * kBytes, 2);
    put(8 * kBytes, 2);
    file_ << "data";
    put(data_bytes_, 4);
}

bool WavFile::write(const float* interleaved_stereo, std::uint32_t frames) {
    const std::size_t samples = static_cast<std::size_t>(frames) * kChannels;
    bytes_.resize(samples * kBytes);
    for (std::size_t i = 0; i < samples; ++i) {
        const float x = interleaved_stereo[i];
        const long value = std::isnan(x) ? 0 : std::lround(std::clamp(x, -1.0f, 1.0f) * 8388607.0);
        for (std::size_t b = 0; b < kBytes; ++b) bytes_[kBytes * i + b] = static_cast<char>((value >> (8 * b)) & 0xFF);
    }
    file_.write(bytes_.data(), static_cast<std::streamsize>(bytes_.size()));
    data_bytes_ += static_cast<std::uint32_t>(bytes_.size());
    return file_.good();
}

bool WavFile::close() {
    if (!file_.is_open()) return false;
    file_.seekp(0);
    write_header();
    file_.close();
    return !file_.fail();
}

} // namespace chroma
