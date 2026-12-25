#include "chroma/mix_export.h"

#include <cmath>
#include <exception>
#include <system_error>
#include <utility>
#include <vector>

#include "chroma/wav_file.h"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#endif

namespace chroma {
namespace {

constexpr std::uint32_t kBlock = 2048;

// El audio en vivo y la imagen van siempre antes.
void lower_priority() noexcept {
#ifdef _WIN32
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL);
#endif
}

} // namespace

bool MixExport::start(Score score, const std::filesystem::path& path) {
    if (state() == ExportState::Running) return false;
    if (thread_.joinable()) thread_.join(); // La anterior ya terminó
    cancelled_ = false;
    progress_ = 0.0f;
    state_ = ExportState::Running;
    try {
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
                std::filesystem::rename(partial, path, failed); // Sustituye al que hubiera
                written = !failed;
            }
            if (!written) std::filesystem::remove(partial, failed);
            state_.store(written ? ExportState::Done : ExportState::Failed, std::memory_order_release);
        });
    } catch (const std::system_error&) {
        state_ = ExportState::Failed;
        return false;
    }
    return true;
}

bool MixExport::write(Score score, const std::filesystem::path& partial) {
    WavFile file;
    if (!file.open(partial, static_cast<std::uint32_t>(std::lround(score.sample_rate)))) return false;
    OfflineRenderer renderer(std::move(score));
    std::vector<float> block(2 * static_cast<std::size_t>(kBlock));
    std::uint32_t frames = kBlock;
    while (frames == kBlock) {
        if (cancelled_.load(std::memory_order_relaxed)) return false; // `file` se cierra al salir
        frames = renderer.render(block.data(), kBlock);
        if (!file.write(block.data(), frames)) return false;
        progress_.store(renderer.progress(), std::memory_order_relaxed);
    }
    return file.close();
}

void MixExport::cancel() {
    cancelled_ = true;
    if (thread_.joinable()) thread_.join();
    if (state() == ExportState::Failed) state_ = ExportState::Idle;
}

} // namespace chroma
