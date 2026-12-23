#include "chroma/reverb.h"

#include <algorithm>
#include <cmath>

namespace chroma {
namespace {

// Longitudes de la Freeverb original, en muestras a 44.1 kHz.
constexpr std::array<int, 4> kCombLengths{1116, 1277, 1422, 1617};
constexpr std::array<int, 2> kAllpassLengths{556, 225};
constexpr int kStereoSpread = 23;

constexpr float kFeedback = 0.84f;
constexpr float kInputGain = 0.06f;

} // namespace

void Reverb::prepare(double sample_rate) {
    const double scale = sample_rate / 44100.0;
    const auto resize = [scale](auto& line, int length) {
        const auto samples = std::max<long>(1, std::lround(length * scale));
        line.buffer.assign(static_cast<std::size_t>(samples), 0.0f);
        line.index = 0;
        line.filter = 0.0f;
    };
    for (std::size_t c = 0; c < channels_.size(); ++c) {
        const int spread = static_cast<int>(c) * kStereoSpread;
        for (std::size_t i = 0; i < kCombs; ++i) {
            resize(channels_[c].combs[i], kCombLengths[i] + spread);
        }
        for (std::size_t i = 0; i < kAllpasses; ++i) {
            resize(channels_[c].allpasses[i], kAllpassLengths[i] + spread);
        }
    }
    // Misma frecuencia de amortiguación (~9.7 kHz) con cualquier sample_rate.
    damping_ = static_cast<float>(std::pow(0.25, 44100.0 / sample_rate));
}

float Reverb::process_channel(Channel& channel, float in) noexcept {
    float out = 0.0f;
    for (auto& comb : channel.combs) {
        float& slot = comb.buffer[comb.index];
        const float delayed = slot;
        comb.filter = delayed + damping_ * (comb.filter - delayed);
        slot = in + comb.filter * kFeedback;
        if (++comb.index == comb.buffer.size()) comb.index = 0;
        out += delayed;
    }
    for (auto& allpass : channel.allpasses) {
        float& slot = allpass.buffer[allpass.index];
        const float delayed = slot;
        slot = out + delayed * 0.5f;
        if (++allpass.index == allpass.buffer.size()) allpass.index = 0;
        out = delayed - out;
    }
    return out;
}

void Reverb::process_add(float in, float& left, float& right) noexcept {
    const float input = in * kInputGain;
    left += process_channel(channels_[0], input);
    right += process_channel(channels_[1], input);
}

} // namespace chroma
