#include "chroma/replay_sound.h"

#include <algorithm>
#include <cmath>
#include <exception>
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

ReplaySound::ReplaySound(Score score, std::uint32_t sample_rate, double seconds)
    : sample_rate_(sample_rate), frames_(static_cast<std::uint64_t>(std::llround(std::max(seconds, 0.0) * sample_rate))) {
    chunks_.resize(static_cast<std::size_t>(frames_ / kChunk + 1));
    levels_.resize(static_cast<std::size_t>(frames_ * kStepsPerSecond / sample_rate_ + 1));
    score.sample_rate = sample_rate;
    thread_ = std::thread([this, score = std::move(score)]() mutable {
        lower_priority();
        try {
            play(std::move(score));
        } catch (const std::exception&) { // Sin memoria: hasta aquí se puede oír
            failed_.store(true, std::memory_order_release);
        }
    });
}

void ReplaySound::play(Score score) {
    OfflineRenderer renderer(std::move(score));
    std::vector<float> block(2 * static_cast<std::size_t>(sample_rate_ / kStepsPerSecond + 1));
    std::uint64_t done = 0;
    for (std::uint64_t step = 0; done < frames_; ++step) {
        if (cancelled_.load(std::memory_order_relaxed)) return;
        const std::uint64_t end = std::min((step + 1) * sample_rate_ / kStepsPerSecond, frames_);
        const auto count = static_cast<std::uint32_t>(end - done);
        const std::uint32_t got = renderer.render(block.data(), count);
        std::fill(block.begin() + 2 * static_cast<std::ptrdiff_t>(got), block.begin() + 2 * static_cast<std::ptrdiff_t>(count), 0.0f);
        for (std::uint32_t n = 0; n < count; ++n) {
            const std::uint64_t at = done + n;
            auto& chunk = chunks_[static_cast<std::size_t>(at / kChunk)];
            if (!chunk) chunk = std::make_unique<std::int16_t[]>(2 * static_cast<std::size_t>(kChunk));
            for (std::size_t side = 0; side < 2; ++side) {
                chunk[2 * static_cast<std::size_t>(at % kChunk) + side] =
                    static_cast<std::int16_t>(std::lround(std::clamp(block[2 * static_cast<std::size_t>(n) + side], -1.0f, 1.0f) * 32767.0f));
            }
        }
        if (step < levels_.size()) {
            const EngineFeedback& engine = renderer.feedback();
            for (std::size_t i = 0; i < kLayerCount; ++i) levels_[static_cast<std::size_t>(step)][i] = engine.layer_level[i].load(std::memory_order_relaxed);
            steps_.store(step + 1, std::memory_order_release);
        }
        done = end;
        ready_.store(done, std::memory_order_release);
    }
}

void ReplaySound::cancel() {
    cancelled_ = true;
    if (thread_.joinable()) thread_.join();
}

ReplaySound::Levels ReplaySound::levels(std::uint64_t step) const noexcept {
    return step < steps_.load(std::memory_order_acquire) ? levels_[static_cast<std::size_t>(step)] : Levels{};
}

} // namespace chroma
