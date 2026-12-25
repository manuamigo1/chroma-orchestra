#include "chroma/room.h"

#include <algorithm>
#include <cmath>
#include <numbers>

namespace chroma {
namespace {

// Primeras reflexiones: segundos y ganancia de cada rebote. Lo cercano vuelve por su lado y lo que
// cruza la sala, más tarde. Tiempos y signos salen de buscar, entre miles, los
// que menos huecos y picos dejan en el espectro, en estéreo y sumados a mono.
struct Tap {
    double seconds;
    float gain;
};
constexpr std::array<std::array<Tap, 7>, 2> kNear{{
    {{{0.01013, 0.62f}, {0.01487, -0.48f}, {0.02254, 0.36f}, {0.02861, -0.31f}, {0.03673, 0.26f}, {0.04438, -0.23f}, {0.05410, 0.20f}}},
    {{{0.01024, 0.62f}, {0.01565, -0.46f}, {0.02000, 0.39f}, {0.03129, 0.29f}, {0.03586, 0.26f}, {0.04683, -0.22f}, {0.05642, 0.19f}}},
}};
constexpr std::array<std::array<Tap, 5>, 2> kFar{{
    {{{0.01148, 0.40f}, {0.02004, 0.29f}, {0.02735, 0.24f}, {0.03392, -0.21f}, {0.04383, -0.18f}}},
    {{{0.01445, -0.35f}, {0.02182, 0.27f}, {0.02583, -0.25f}, {0.03577, 0.20f}, {0.04434, 0.18f}}},
}};
constexpr double kWallSeconds = 0.060; // Ningún rebote llega más tarde
constexpr std::array<std::array<double, 2>, 2> kBlurSeconds{{{0.00223, 0.00371}, {0.00251, 0.00347}}};
constexpr float kBlur = 0.55f;
constexpr double kEarlyLowCutHz = 170.0, kEarlyAirHz = 5200.0;
constexpr float kEarlyGain = 0.44f;

// Cuerpo: más corto que el oído separa como eco.
constexpr std::array<double, 3> kBodySeconds{0.00131, 0.00293, 0.00517};
constexpr float kBodyBlur = 0.50f;
constexpr double kBodyLowCutHz = 320.0, kBodyAirHz = 7500.0;

// Cola. Ninguna línea es múltiplo de otra: sus resonancias no coinciden.
constexpr std::array<double, Room::kLines> kLineSeconds{0.03371, 0.04013, 0.04691, 0.05309, 0.06197, 0.07079, 0.08053, 0.08923};
constexpr std::array<double, 4> kEntrySeconds{0.00213, 0.00419, 0.00761, 0.01187};
// Un difusor dentro de cada línea: más resonancias, y por eso ninguna sobresale.
constexpr std::array<double, Room::kLines> kInnerSeconds{0.00907, 0.01103, 0.00797, 0.01301, 0.00977, 0.01213, 0.00853, 0.01033};
constexpr float kDiffusion = 0.62f, kInnerDiffusion = 0.50f;
constexpr double kDecaySeconds = 1.30;     // Hasta -60 dB en graves y medios
constexpr double kHighDecaySeconds = 0.62; // A kHighHz
constexpr double kHighHz = 6000.0;
constexpr double kTailLowCutHz = 150.0;
constexpr float kTailGain = 0.32f;
// Un retardo que oscila D segundos a f Hz desafina como mucho pi * f * D: aquí, menos de una décima
// de cent por vuelta. Rompe las resonancias fijas de la cola sin que se oiga como coro.
constexpr double kDriftSeconds = 0.00011;
constexpr std::array<double, 4> kDriftHz{0.071, 0.097, 0.131, 0.163};

constexpr double kGentleQ = 0.62;

std::size_t whole(double seconds, double sample_rate) {
    return static_cast<std::size_t>(std::max<long>(1, std::lround(seconds * sample_rate)));
}

// Matriz de Hadamard: cada línea alimenta a todas por igual y la energía se conserva.
void mix(std::array<float, Room::kLines>& x) noexcept {
    for (std::size_t step = 1; step < x.size(); step *= 2) {
        for (std::size_t i = 0; i < x.size(); i += 2 * step) {
            for (std::size_t j = i; j < i + step; ++j) {
                const float a = x[j], b = x[j + step];
                x[j] = a + b;
                x[j + step] = a - b;
            }
        }
    }
    constexpr float kScale = 0.35355339f; // 1 / raíz de 8
    for (float& v : x) v *= kScale;
}

} // namespace

float Room::Diffuser::process(float in, float amount) noexcept {
    const float delayed = tape.at(delay - 1);
    const float feed = in + amount * delayed;
    tape.write(feed);
    return delayed - amount * feed;
}

void Room::prepare(double sample_rate) {
    for (std::size_t w = 0; w < walls_.size(); ++w) {
        Wall& wall = walls_[w];
        for (std::size_t i = 0; i < kNearTaps; ++i) wall.near_at[i] = whole(kNear[w][i].seconds, sample_rate);
        for (std::size_t i = 0; i < kFarTaps; ++i) wall.far_at[i] = whole(kFar[w][i].seconds, sample_rate); // En la cinta del otro lado
        wall.tape.prepare(whole(kWallSeconds, sample_rate));
        wall.low_cut.reset();
        wall.air.reset();
        wall.low_cut.set(kEarlyLowCutHz, kGentleQ, sample_rate);
        wall.air.set(kEarlyAirHz, kGentleQ, sample_rate);
        for (std::size_t i = 0; i < wall.blur.size(); ++i) {
            wall.blur[i].delay = whole(kBlurSeconds[w][i], sample_rate);
            wall.blur[i].tape.prepare(wall.blur[i].delay);
        }
    }
    for (std::size_t i = 0; i < body_.size(); ++i) {
        body_[i].delay = whole(kBodySeconds[i], sample_rate);
        body_[i].tape.prepare(body_[i].delay);
    }
    body_low_cut_.reset();
    body_air_.reset();
    body_low_cut_.set(kBodyLowCutHz, kGentleQ, sample_rate);
    body_air_.set(kBodyAirHz, kGentleQ, sample_rate);
    for (std::size_t i = 0; i < entry_.size(); ++i) {
        entry_[i].delay = whole(kEntrySeconds[i], sample_rate);
        entry_[i].tape.prepare(entry_[i].delay);
    }
    drift_depth_ = static_cast<float>(kDriftSeconds * sample_rate);
    for (std::size_t i = 0; i < drifts_.size(); ++i) drifts_[i].prepare(sample_rate, kDriftHz[i]);
    const double turn = 2.0 * std::numbers::pi * std::min(kHighHz, 0.4 * sample_rate) / sample_rate;
    for (std::size_t i = 0; i < kLines; ++i) {
        Line& line = lines_[i];
        line.inner.delay = whole(kInnerSeconds[i], sample_rate);
        line.inner.tape.prepare(line.inner.delay);
        line.delay = static_cast<float>(kLineSeconds[i] * sample_rate);
        line.tape.prepare(whole(kLineSeconds[i] + kDriftSeconds, sample_rate) + 4);
        const double seconds = kLineSeconds[i] + kInnerSeconds[i]; // Lo que dura una vuelta
        line.gain = static_cast<float>(std::pow(10.0, -3.0 * seconds / kDecaySeconds));
        // Un polo que, a kHighHz, pierda por vuelta lo que falta para la caída de los agudos.
        const double loss = std::pow(10.0, -6.0 * seconds * (1.0 / kHighDecaySeconds - 1.0 / kDecaySeconds)); // En potencia
        const double b = (1.0 - loss * std::cos(turn)) / (1.0 - loss);
        line.damping = static_cast<float>(b - std::sqrt(b * b - 1.0));
        line.low = 0.0f;
    }
    tail_low_cut_.reset();
    tail_low_cut_.set(kTailLowCutHz, 1.0 / std::numbers::sqrt2, sample_rate);
}

void Room::process_add(const Input& input, float side, float& left, float& right) noexcept {
    walls_[0].tape.write(walls_[0].low_cut.highpass(input.early_left));
    walls_[1].tape.write(walls_[1].low_cut.highpass(input.early_right));
    std::array<float, 2> early{};
    for (std::size_t w = 0; w < 2; ++w) {
        Wall& wall = walls_[w];
        float sum = 0.0f;
        for (std::size_t i = 0; i < kNearTaps; ++i) sum += kNear[w][i].gain * wall.tape.at(wall.near_at[i]);
        for (std::size_t i = 0; i < kFarTaps; ++i) sum += kFar[w][i].gain * walls_[1 - w].tape.at(wall.far_at[i]);
        sum = wall.air.lowpass(sum);
        for (Diffuser& blur : wall.blur) sum = blur.process(sum, kBlur);
        early[w] = kEarlyGain * sum;
    }
    const float shared = 0.5f * (early[0] + early[1]), bounced = side * 0.5f * (early[0] - early[1]);
    float body = body_air_.lowpass(body_low_cut_.highpass(input.body));
    for (Diffuser& diffuser : body_) body = diffuser.process(body, kBodyBlur);
    const float apart = bounced + body;

    float in = tail_low_cut_.highpass(input.tail);
    for (Diffuser& diffuser : entry_) in = diffuser.process(in, kDiffusion);
    std::array<float, kDrifts> drift;
    for (std::size_t i = 0; i < kDrifts; ++i) drift[i] = drift_depth_ * drifts_[i].next_unipolar();
    std::array<float, kLines> heard;
    for (std::size_t i = 0; i < kLines; ++i) {
        Line& line = lines_[i];
        // Cada oscilación mueve dos líneas a contratiempo: la afinación media no se mueve.
        const float out = line.tape.at(line.delay + (i < kDrifts ? drift[i] : drift_depth_ - drift[i - kDrifts]));
        line.low = out + line.damping * (line.low - out);
        heard[i] = line.gain * line.low;
    }
    // Cuatro líneas en común y cuatro a contrafase: la mitad de la cola sobrevive siempre en mono.
    const float common = heard[0] - heard[3] + heard[5] - heard[6], crossed = heard[1] - heard[2] + heard[4] - heard[7];
    left += shared + apart + kTailGain * (common + crossed);
    right += shared - apart + kTailGain * (common - crossed);
    mix(heard);
    for (std::size_t i = 0; i < kLines; ++i) lines_[i].tape.write(lines_[i].inner.process(heard[i] + (i % 2 == 0 ? in : -in) * 0.5f, kInnerDiffusion));
}

} // namespace chroma
