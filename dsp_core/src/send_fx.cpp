#include "chroma/send_fx.h"

#include <algorithm>
#include <cmath>
#include <numbers>

namespace chroma {
namespace {

// Agua. Retardos en segundos, sin divisores comunes para que nada resuene.
constexpr std::array<double, 2> kEntrySeconds{0.00371, 0.00793};
constexpr std::array<double, 2> kLoopSeconds{0.01937, 0.03163};
constexpr double kBaseSeconds = 0.0713;
constexpr double kDriftSeconds = 0.0009, kDriftHz = 0.31; // Evita que el lazo suene a tubo
constexpr double kGrainSeconds = 0.090;
constexpr double kWaterLowCutHz = 210.0, kWaterDampingHz = 4200.0;
constexpr double kShimmerLowCutHz = 480.0, kShimmerHighCutHz = 2600.0;
constexpr float kDiffusion = 0.58f;
constexpr float kWaterCeiling = 0.055f; // Nivel de entrada desde el que ya no crece
constexpr double kCeilingAttackSeconds = 0.030, kCeilingReleaseSeconds = 0.400;
constexpr float kWaterGain = 1.5f;

// Eco.
constexpr double kEchoLowCutHz = 230.0, kEchoHighCutHz = 2900.0;
constexpr double kEchoFadeSeconds = 0.180;
constexpr float kEchoGain = 0.62f;
constexpr float kEchoCross = 0.72f; // Lo que cruza de lado en cada vuelta
constexpr float kEchoTilt = 0.62f;  // Lo centrado entra algo ladeado; si no, no rebotaría

// Brisa.
constexpr double kNearSeconds = 0.0105, kFarSeconds = 0.0172;
constexpr double kNearDepthSeconds = 0.0038, kFarDepthSeconds = 0.0052, kFlutterSeconds = 0.00030;
constexpr double kSlowHz = 0.43, kSlowerHz = 0.27, kFlutterHz = 4.7;
constexpr double kBreezeLowCutHz = 170.0, kBreezeHighCutHz = 6200.0;
constexpr float kBreezeGain = 0.56f;

constexpr double kGentleQ = 0.62;

std::size_t whole(double seconds, double sample_rate) {
    return static_cast<std::size_t>(std::max<long>(1, std::lround(seconds * sample_rate)));
}

// Recta por debajo del codo y curva suave hasta el techo: solo actúa si algo se desmanda.
float soft_ceiling(float x) noexcept {
    constexpr float kKnee = 0.45f, kRoom = 0.25f;
    const float magnitude = std::abs(x);
    return magnitude <= kKnee ? x : std::copysign(kKnee + kRoom * std::tanh((magnitude - kKnee) / kRoom), x);
}

// Calidez: segundo y tercer armónico muy leves.
float warm(float x) noexcept {
    const float y = std::clamp(x, -0.8f, 0.8f);
    return y + 0.16f * y * y - 0.30f * y * y * y;
}

} // namespace

void DelayTape::prepare(std::size_t samples) {
    std::size_t size = 16;
    while (size < samples + 4) size *= 2;
    buffer_.assign(size, 0.0f);
    mask_ = size - 1;
    head_ = 0;
}

float DelayTape::at(float delay) const noexcept {
    const auto base = static_cast<std::size_t>(delay);
    const float t = delay - static_cast<float>(base);
    const float newer = at(base - 1), a = at(base), b = at(base + 1), older = at(base + 2);
    const float c1 = 0.5f * (b - newer);
    const float c2 = newer - 2.5f * a + 2.0f * b - 0.5f * older;
    const float c3 = 0.5f * (older - newer) + 1.5f * (a - b);
    return ((c3 * t + c2) * t + c1) * t + a;
}

// --- Agua ------------------------------------------------------------------------

float WaterBus::Diffuser::process(float in) noexcept {
    const float delayed = tape.at(delay - 1);
    const float feed = in + kDiffusion * delayed;
    tape.write(feed);
    return delayed - kDiffusion * feed;
}

void WaterBus::prepare(double sample_rate) {
    for (std::size_t i = 0; i < entry_.size(); ++i) {
        entry_[i].delay = whole(kEntrySeconds[i], sample_rate);
        entry_[i].tape.prepare(entry_[i].delay);
        loop_[i].delay = whole(kLoopSeconds[i], sample_rate);
        loop_[i].tape.prepare(loop_[i].delay);
    }
    base_delay_ = static_cast<float>(kBaseSeconds * sample_rate);
    drift_depth_ = static_cast<float>(kDriftSeconds * sample_rate);
    drift_.prepare(sample_rate, kDriftHz);
    grain_ = 2 * whole(0.5 * kGrainSeconds, sample_rate);
    grain_phase_ = 0;
    const std::size_t longest = std::max(whole(kBaseSeconds + kDriftSeconds, sample_rate) + 4, grain_ + 1);
    tape_.prepare(longest);
    for (Svf* filter : {&low_cut_, &damping_, &shimmer_low_cut_, &shimmer_high_cut_}) filter->reset();
    low_cut_.set(kWaterLowCutHz, kGentleQ, sample_rate);
    damping_.set(kWaterDampingHz, kGentleQ, sample_rate);
    shimmer_low_cut_.set(kShimmerLowCutHz, kGentleQ, sample_rate);
    shimmer_high_cut_.set(kShimmerHighCutHz, kGentleQ, sample_rate);
    level_ = 0.0f;
    attack_ = static_cast<float>(1.0 - std::exp(-1.0 / (kCeilingAttackSeconds * sample_rate)));
    release_ = static_cast<float>(1.0 - std::exp(-1.0 / (kCeilingReleaseSeconds * sample_rate)));
    timer_.prepare(longest + whole(0.1, sample_rate));
}

// Dos lecturas que avanzan al doble de velocidad y se relevan con ventanas que suman 1. Como el
// retardo baja una muestra entera cada vez, no hace falta interpolar.
float WaterBus::octave_up() noexcept {
    const std::size_t half = grain_ / 2;
    const std::size_t first = grain_phase_, second = first < half ? first + half : first - half;
    if (++grain_phase_ == grain_) grain_phase_ = 0;
    // Parábolas en lugar de senos: la ventana sube y baja sin esquinas en los extremos.
    const float x = static_cast<float>(first < half ? first : grain_ - first) / static_cast<float>(half);
    const float window = x * x * (3.0f - 2.0f * x);
    return window * tape_.at(grain_ - first) + (1.0f - window) * tape_.at(grain_ - second);
}

float WaterBus::process(float in) noexcept {
    if (in == 0.0f && asleep()) return 0.0f;
    float x = low_cut_.highpass(in);
    const float magnitude = std::abs(x);
    level_ += (magnitude > level_ ? attack_ : release_) * (magnitude - level_);
    x *= kWaterCeiling / (kWaterCeiling + level_); // Nunca de golpe: al doble de entrada, menos del doble de Agua
    for (Diffuser& diffuser : entry_) x = diffuser.process(x);

    const float body = damping_.lowpass(tape_.at(base_delay_ + drift_depth_ * drift_.next_unipolar()));
    const float shimmer = shimmer_high_cut_.lowpass(shimmer_low_cut_.highpass(octave_up()));
    float around = kBodyFeedback * body + kShimmerFeedback * shimmer;
    for (Diffuser& diffuser : loop_) around = diffuser.process(around);
    const float sum = soft_ceiling(x + around);
    tape_.write(sum);
    timer_.hear(std::max(std::abs(in), std::abs(sum)));
    return kWaterGain * (0.5f * x + around);
}

// --- Eco -------------------------------------------------------------------------

void EchoBus::prepare(double sample_rate, double slowest_bpm) {
    const std::size_t longest = whole(kBeats * 60.0 / slowest_bpm, sample_rate) + 2;
    for (Side& side : sides_) {
        side.tape.prepare(longest);
        side.low_cut.reset();
        side.high_cut.reset();
        side.low_cut.set(kEchoLowCutHz, kGentleQ, sample_rate);
        side.high_cut.set(kEchoHighCutHz, kGentleQ, sample_rate);
    }
    fade_length_ = static_cast<std::uint32_t>(whole(kEchoFadeSeconds, sample_rate));
    fade_left_ = 0;
    timer_.prepare(longest);
}

void EchoBus::set_beat(double samples_per_beat) noexcept {
    wanted_delay_ = static_cast<std::size_t>(std::max<long long>(1, std::llround(kBeats * samples_per_beat)));
    if (asleep()) {
        delay_ = next_delay_ = wanted_delay_;
        fade_left_ = 0;
    }
}

void EchoBus::process_add(float in_left, float in_right, float& left, float& right) noexcept {
    if (in_left == 0.0f && in_right == 0.0f && asleep()) return;
    if (fade_left_ == 0 && wanted_delay_ != delay_) {
        next_delay_ = wanted_delay_;
        fade_left_ = fade_length_;
    }
    std::array<float, 2> heard{sides_[0].tape.at(delay_ - 1), sides_[1].tape.at(delay_ - 1)};
    if (fade_left_ > 0) {
        const float t = 1.0f - static_cast<float>(--fade_left_) / static_cast<float>(fade_length_);
        const float s = t * t * (3.0f - 2.0f * t);
        // Son dos momentos distintos de la música: a potencia constante no hay hueco en medio.
        const float fresh = std::sin(0.5f * std::numbers::pi_v<float> * s);
        const float stale = std::cos(0.5f * std::numbers::pi_v<float> * s);
        for (std::size_t i = 0; i < 2; ++i) heard[i] = stale * heard[i] + fresh * sides_[i].tape.at(next_delay_ - 1);
        if (fade_left_ == 0) delay_ = next_delay_;
    }
    // Se filtra al salir: ya la primera repetición es más oscura que la nota, y cada vuelta, más.
    for (std::size_t i = 0; i < 2; ++i) heard[i] = sides_[i].high_cut.lowpass(sides_[i].low_cut.highpass(heard[i]));
    const auto cross = [](float same, float other) { return (1.0f - kEchoCross) * same + kEchoCross * other; };
    const std::array<float, 2> written{soft_ceiling(cross(in_left, in_right) + kFeedback * cross(heard[0], heard[1])),
                                       soft_ceiling(kEchoTilt * cross(in_right, in_left) + kFeedback * cross(heard[1], heard[0]))};
    sides_[0].tape.write(written[0]);
    sides_[1].tape.write(written[1]);
    timer_.hear(std::max({std::abs(in_left), std::abs(in_right), std::abs(written[0]), std::abs(written[1])}));
    left += kEchoGain * heard[0];
    right += kEchoGain * heard[1];
}

// --- Brisa -----------------------------------------------------------------------

void BreezeBus::prepare(double sample_rate) {
    const std::size_t longest = whole(kFarSeconds + kFarDepthSeconds + kFlutterSeconds, sample_rate) + 4;
    for (Side& side : sides_) {
        side.tape.prepare(longest);
        side.low_cut.reset();
        side.high_cut.reset();
        side.low_cut.set(kBreezeLowCutHz, kGentleQ, sample_rate);
        side.high_cut.set(kBreezeHighCutHz, kGentleQ, sample_rate);
    }
    const auto samples = [sample_rate](double seconds) { return static_cast<float>(seconds * sample_rate); };
    near_ = samples(kNearSeconds);
    far_ = samples(kFarSeconds);
    near_depth_ = samples(kNearDepthSeconds);
    far_depth_ = samples(kFarDepthSeconds);
    flutter_depth_ = samples(kFlutterSeconds);
    slow_.prepare(sample_rate, kSlowHz);
    slower_.prepare(sample_rate, kSlowerHz);
    flutter_.prepare(sample_rate, kFlutterHz);
    timer_.prepare(longest + whole(0.05, sample_rate)); // Lo que tardan los filtros en vaciarse
}

void BreezeBus::process_add(float in_left, float in_right, float& left, float& right) noexcept {
    if (in_left == 0.0f && in_right == 0.0f && asleep()) return;
    const float a = slow_.next_unipolar(), b = slower_.next_unipolar(), shake = flutter_depth_ * flutter_.next_unipolar();
    const std::array<float, 2> in{in_left, in_right}, near_at{a, 1.0f - a}, far_at{1.0f - b, b}; // Los lados, a contratiempo
    std::array<float, 2> out{};
    for (std::size_t i = 0; i < 2; ++i) {
        Side& side = sides_[i];
        side.tape.write(warm(side.low_cut.highpass(in[i])));
        const float moved = side.tape.at(near_ + near_depth_ * near_at[i] + shake) + 0.8f * side.tape.at(far_ + far_depth_ * far_at[i] + shake);
        out[i] = side.high_cut.lowpass(moved);
    }
    timer_.hear(std::max({std::abs(in_left), std::abs(in_right), std::abs(out[0]), std::abs(out[1])}));
    left += kBreezeGain * out[0];
    right += kBreezeGain * out[1];
}

} // namespace chroma
