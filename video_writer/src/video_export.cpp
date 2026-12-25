#include "chroma/video_export.h"

#include <algorithm>
#include <cstring>
#include <exception>
#include <system_error>
#include <utility>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#endif

namespace chroma {
namespace {

// El audio en vivo y la imagen van siempre antes.
void lower_priority() noexcept {
#ifdef _WIN32
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL);
#endif
}

} // namespace

std::uint32_t VideoFormat::bit_rate() const noexcept {
    constexpr double kFull = 8.0e6 / (1920.0 * 1080.0 * 30.0);
    return static_cast<std::uint32_t>(std::clamp(kFull * width * height * fps, 2.0e6, 24.0e6));
}

bool VideoExport::start(Score score, const std::filesystem::path& path, const VideoFormat& format) {
    if (state() == VideoState::Running || !format.is_valid() || !can_write_video()) return false;
    if (thread_.joinable()) thread_.join(); // El anterior ya terminó
    cancelled_ = false;
    finished_ = false;
    first_ = waiting_ = 0;
    progress_ = 0.0f;
    written_ = 0;
    format_ = format;
    score.sample_rate = VideoWriter::kSampleRate;
    state_ = VideoState::Running;
    try {
        for (auto& frame : queue_) frame.resize(format.frame_bytes());
        thread_ = std::thread([this, score = std::move(score), path]() mutable {
            lower_priority();
            const std::filesystem::path partial = partial_path(path);
            std::error_code failed;
            bool written = false;
            try {
                written = write(std::move(score), partial);
            } catch (const std::exception&) { // Sin memoria
            }
            if (written) {
                std::filesystem::rename(partial, path, failed); // Sustituye de una vez al que hubiera
                written = !failed;
            }
            if (!written) std::filesystem::remove(partial, failed);
            state_.store(written ? VideoState::Done : VideoState::Failed, std::memory_order_release);
        });
    } catch (const std::exception&) {
        state_ = VideoState::Failed;
        return false;
    }
    return true;
}

bool VideoExport::write(Score score, const std::filesystem::path& partial) {
    const std::unique_ptr<VideoWriter> writer = make_video_writer();
    if (!writer || !writer->open(partial, format_)) return false;
    OfflineRenderer renderer(std::move(score));
    std::vector<std::uint8_t> frame(format_.frame_bytes());
    std::vector<float> sound(2 * static_cast<std::size_t>(VideoWriter::kSampleRate / format_.fps + 1));
    std::uint64_t played = 0;
    bool sounding = true;
    // El sonido de un fotograma va justo detrás de él: el escritor los quiere a la par.
    const auto play_until = [&](std::uint64_t end) {
        const auto count = static_cast<std::uint32_t>(end - played);
        const std::uint32_t got = renderer.render(sound.data(), count);
        sounding = got == count;
        played += got;
        progress_.store(renderer.progress(), std::memory_order_relaxed);
        return got == 0 || writer->write_audio(sound.data(), got);
    };
    std::uint64_t index = 0;
    const auto sound_end = [&] { return index * VideoWriter::kSampleRate / format_.fps; };
    while (next_frame(frame)) {
        if (!writer->write_frame(frame.data())) return false;
        ++index;
        written_.store(static_cast<std::uint32_t>(index), std::memory_order_relaxed);
        if (sounding && !play_until(sound_end())) return false;
    }
    while (sounding && !cancelled_.load(std::memory_order_relaxed)) {
        ++index;
        if (!play_until(sound_end())) return false;
    }
    return !cancelled_.load(std::memory_order_relaxed) && written_.load(std::memory_order_relaxed) > 0 && writer->close();
}

bool VideoExport::next_frame(std::vector<std::uint8_t>& frame) {
    std::unique_lock lock(mutex_);
    arrived_.wait(lock, [this] { return waiting_ > 0 || finished_ || cancelled_; });
    if (cancelled_ || waiting_ == 0) return false;
    std::swap(frame, queue_[first_]);
    first_ = (first_ + 1) % kQueue;
    --waiting_;
    return true;
}

bool VideoExport::has_room() const {
    const std::lock_guard lock(mutex_);
    return state() == VideoState::Running && !finished_ && waiting_ < kQueue;
}

bool VideoExport::push_frame(const std::uint8_t* rgba, std::size_t bytes) {
    if (!has_room() || bytes != format_.frame_bytes()) return false;
    std::size_t slot;
    {
        const std::lock_guard lock(mutex_);
        slot = (first_ + waiting_) % kQueue;
    }
    std::memcpy(queue_[slot].data(), rgba, bytes); // Fuera del cerrojo: el otro hilo no mira un hueco libre
    {
        const std::lock_guard lock(mutex_);
        ++waiting_;
    }
    arrived_.notify_one();
    return true;
}

void VideoExport::finish() {
    {
        const std::lock_guard lock(mutex_);
        finished_ = true;
    }
    arrived_.notify_one();
}

void VideoExport::cancel() {
    {
        const std::lock_guard lock(mutex_);
        cancelled_ = true;
    }
    arrived_.notify_one();
    if (thread_.joinable()) thread_.join();
    if (state() == VideoState::Failed) state_ = VideoState::Idle;
}

} // namespace chroma
