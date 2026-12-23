#pragma once

#include <array>
#include <cstddef>
#include <vector>

namespace chroma {

// Freeverb ligera: 4 peines + 2 pasa-todo por canal (la original usa 8 + 4).
// Entrada mono y salida estéreo. Solo prepare() reserva memoria.
class Reverb {
public:
    void prepare(double sample_rate);
    // Suma la señal procesada a left y right.
    void process_add(float in, float& left, float& right) noexcept;

private:
    static constexpr std::size_t kCombs = 4;
    static constexpr std::size_t kAllpasses = 2;

    struct DelayLine {
        std::vector<float> buffer;
        std::size_t index = 0;
        float filter = 0.0f;
    };
    struct Channel {
        std::array<DelayLine, kCombs> combs;
        std::array<DelayLine, kAllpasses> allpasses;
    };

    float process_channel(Channel& channel, float in) noexcept;

    std::array<Channel, 2> channels_;
    float damping_ = 0.25f;
};

} // namespace chroma
