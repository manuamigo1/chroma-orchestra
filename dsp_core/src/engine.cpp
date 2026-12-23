#include "chroma/engine.h"

#include <algorithm>
#include <cmath>

#include "chroma/denormals.h"
#include "viola_body_ir.h"

namespace chroma {
namespace {

constexpr double kSmoothingSeconds = 0.020;
constexpr double kMinCutoffHz = 350.0;
constexpr double kMaxCutoffHz = 12000.0;
constexpr double kFilterQ = 0.9;
// La IR tiene RMS unidad, pero sus resonancias (+13 dB) caen justo donde la cuerda
// tiene más energía. Se compensa aquí, ya incluido en los coeficientes.
constexpr float kBodyGain = 0.262f;

// Bus maestro. Por debajo de kLimiterThreshold es totalmente lineal. El margen
// hasta kSaturationKnee deja pasar limpios los picos que el limitador aún no ha
// frenado; si ambos coinciden, la saturación los recorta y se oyen como clicks.
constexpr float kMasterGain = 0.85f;      // Headroom: -1.4 dB
constexpr float kLimiterThreshold = 0.50f; // -6 dBFS
constexpr float kSaturationKnee = 0.70f;   // -3.1 dBFS
constexpr float kCeiling = 0.98f;          // -0.2 dBFS: la salida nunca lo supera
constexpr double kLimiterAttackSeconds = 0.001;
constexpr double kLimiterReleaseSeconds = 0.150;
constexpr double kLimiterSmoothingSeconds = 0.001;

float read_unit(const std::atomic<float>& parameter) noexcept {
    const float value = parameter.load(std::memory_order_relaxed);
    if (!(value > 0.0f)) return 0.0f; // También descarta NaN
    return std::min(value, 1.0f);
}

// Última red de seguridad: recta hasta el codo y tanh hacia el techo, con
// pendiente continua en la unión.
float soft_clip(float x) noexcept {
    const float magnitude = std::abs(x);
    if (magnitude <= kSaturationKnee) return x;
    constexpr float kRoom = kCeiling - kSaturationKnee;
    return std::copysign(
        kSaturationKnee + kRoom * std::tanh((magnitude - kSaturationKnee) / kRoom), x);
}

int fold_into_range(int midi, const BowedStringPreset& preset) noexcept {
    while (midi > preset.highest_midi) midi -= 12;
    while (midi < preset.lowest_midi) midi += 12;
    return midi;
}

} // namespace

void Engine::prepare(double sample_rate, double bpm) {
    sample_rate_ = sample_rate;
    clock_.prepare(sample_rate, bpm);
    reverb_.prepare(sample_rate);
    for (auto& voice : voices_) voice.synth.prepare(sample_rate);
    body_ir_ = resample_ir(kViolaBodyIR, kViolaBodyIRSampleRate, sample_rate);
    for (float& tap : body_ir_) tap *= kBodyGain;
    for (auto& layer : layers_) {
        layer.body.prepare(body_ir_);
        layer.filter.reset();
        layer.cutoff.prepare(sample_rate, kSmoothingSeconds);
        layer.send.prepare(sample_rate, kSmoothingSeconds);
        layer.expression.prepare(sample_rate, kSmoothingSeconds);
        layer.next_event = 0;
        layer.loop = 0;
        schedule(layer);
    }
    const auto coefficient = [sample_rate](double seconds) {
        return static_cast<float>(1.0 - std::exp(-1.0 / (seconds * sample_rate)));
    };
    limiter_level_ = 0.0f;
    limiter_attack_ = coefficient(kLimiterAttackSeconds);
    limiter_release_ = coefficient(kLimiterReleaseSeconds);
    limiter_smoothing_ = coefficient(kLimiterSmoothingSeconds);
    limiter_gain_ = 1.0f;
    read_modulation(true);
    note_counter_ = 0;
    control_phase_ = 0;
    was_playing_ = false;
    feedback_.beat_position.store(0.0, std::memory_order_relaxed);
    feedback_.active_voices.store(0, std::memory_order_relaxed);
}

bool Engine::set_layer(std::size_t index, const LayerConfig& config) noexcept {
    if (index >= kMaxLayers || config.pattern.size() == 0 || config.max_polyphony < 1) return false;
    clear_layer(index);
    Layer& layer = layers_[index];
    layer.config = config;
    layer.active = true;

    // Se incorpora en el primer evento que aún no haya pasado.
    const double beat = clock_.beats();
    layer.loop = static_cast<std::uint64_t>(beat / config.pattern.length_beats());
    layer.next_event = 0;
    schedule(layer);
    while (layer.next_sample < clock_.position()) {
        if (++layer.next_event == config.pattern.size()) {
            layer.next_event = 0;
            ++layer.loop;
        }
        schedule(layer);
    }
    return true;
}

void Engine::clear_layer(std::size_t index) noexcept {
    if (index >= kMaxLayers) return;
    layers_[index].active = false;
    for (auto& voice : voices_) {
        if (voice.layer == index) voice.synth.release();
    }
}

bool Engine::set_bpm(double bpm) noexcept {
    if (!(bpm >= kMinBpm && bpm <= kMaxBpm)) return false; // También descarta NaN
    clock_.set_bpm(sample_rate_, bpm);
    for (auto& layer : layers_) schedule(layer);
    return true;
}

void Engine::read_modulation(bool snap) noexcept {
    for (std::size_t i = 0; i < kMaxLayers; ++i) {
        Layer& layer = layers_[i];
        const float cutoff = read_unit(modulation_[i].filter_cutoff);
        const float send = read_unit(modulation_[i].reverb_send);
        const float expression = read_unit(modulation_[i].expression);
        if (snap) {
            layer.cutoff.snap(cutoff);
            layer.send.snap(send);
            layer.expression.snap(expression);
        } else {
            layer.cutoff.set_target(cutoff);
            layer.send.set_target(send);
            layer.expression.set_target(expression);
        }
    }
}

void Engine::schedule(Layer& layer) const noexcept {
    const MidiPattern& pattern = layer.config.pattern;
    if (pattern.size() == 0) return;
    const double loop_start = static_cast<double>(layer.loop) * pattern.length_beats();
    layer.next_sample = clock_.sample_at(loop_start + pattern[layer.next_event].start_beat);
}

void Engine::trigger_due_events(std::size_t layer_index) noexcept {
    Layer& layer = layers_[layer_index];
    const MidiPattern& pattern = layer.config.pattern;
    while (layer.next_sample <= clock_.position()) {
        const PatternEvent& event = pattern[layer.next_event];
        const double start =
            static_cast<double>(layer.loop) * pattern.length_beats() + event.start_beat;
        const std::uint64_t gate =
            clock_.sample_at(start + event.duration_beat) - layer.next_sample;
        const int midi =
            resolve_note(event.note, harmony_.chord_at(start), layer.config.register_base);
        start_note(layer_index, fold_into_range(midi, layer.config.preset), event.velocity, gate);

        if (++layer.next_event == pattern.size()) {
            layer.next_event = 0;
            ++layer.loop;
        }
        schedule(layer);
    }
}

void Engine::start_note(std::size_t layer_index, int midi, float velocity,
                        std::uint64_t gate) noexcept {
    const LayerConfig& config = layers_[layer_index].config;

    int held = 0;
    std::size_t sounding = 0;
    Voice* oldest_in_layer = nullptr;
    Voice* quietest_releasing = nullptr;
    Voice* oldest = nullptr;
    for (auto& voice : voices_) {
        if (voice.synth.is_idle() || voice.synth.is_fading()) continue;
        ++sounding;
        if (!oldest || voice.order < oldest->order) oldest = &voice;
        if (!voice.synth.is_held()) {
            if (!quietest_releasing ||
                voice.synth.envelope() < quietest_releasing->synth.envelope()) {
                quietest_releasing = &voice;
            }
        } else if (voice.layer == layer_index) {
            ++held;
            if (!oldest_in_layer || voice.order < oldest_in_layer->order) oldest_in_layer = &voice;
        }
    }

    const auto free_slot = std::find_if(voices_.begin(), voices_.end(),
                                        [](const Voice& voice) { return voice.synth.is_idle(); });
    // Sin slot libre solo cabría cortar de golpe: se descarta la nota nueva.
    if (free_slot == voices_.end()) return;

    if (held >= config.max_polyphony) oldest_in_layer->synth.release();
    if (sounding >= kMaxVoices) {
        (quietest_releasing ? quietest_releasing : oldest)->synth.steal();
    }

    free_slot->layer = layer_index;
    free_slot->order = note_counter_++;
    free_slot->synth.start(config.preset, midi, velocity, gate,
                           static_cast<std::uint32_t>(note_counter_));
}

void Engine::update_filters() noexcept {
    for (auto& layer : layers_) {
        if (!layer.active) continue;
        const double cutoff =
            kMinCutoffHz * std::pow(kMaxCutoffHz / kMinCutoffHz, layer.cutoff.value());
        layer.filter.set(cutoff, kFilterQ, sample_rate_);
    }
}

// Limitador estéreo enlazado: ataque rápido, recuperación lenta y sin latencia.
// La ganancia se suaviza aparte porque su pendiente cambia de golpe al cruzar el
// umbral, y ese quiebro se oye como un click leve.
float Engine::master_gain(float left, float right) noexcept {
    const float level = std::max(std::abs(left), std::abs(right));
    limiter_level_ +=
        (level > limiter_level_ ? limiter_attack_ : limiter_release_) * (level - limiter_level_);
    const float target =
        limiter_level_ > kLimiterThreshold ? kLimiterThreshold / limiter_level_ : 1.0f;
    limiter_gain_ += limiter_smoothing_ * (target - limiter_gain_);
    return limiter_gain_;
}

void Engine::render(float* out, std::uint32_t frames) noexcept {
    std::array<float, kControlInterval> dry{};
    std::array<float, kControlInterval> wet{};

    for (std::size_t i = 0; i < kMaxLayers; ++i) {
        Layer& layer = layers_[i];
        std::array<float, kControlInterval> expression;
        for (std::uint32_t n = 0; n < frames; ++n) expression[n] = layer.expression.next();

        std::array<float, kControlInterval> buffer{};
        for (auto& voice : voices_) {
            if (voice.layer == i) voice.synth.render_add(buffer.data(), expression.data(), frames);
        }
        layer.body.process(buffer.data(), frames);
        for (std::uint32_t n = 0; n < frames; ++n) {
            layer.cutoff.next();
            const float sample = layer.filter.lowpass(buffer[n]) * expression[n];
            dry[n] += sample;
            wet[n] += sample * layer.send.next();
        }
    }

    for (std::uint32_t n = 0; n < frames; ++n) {
        float left = dry[n];
        float right = dry[n];
        reverb_.process_add(wet[n], left, right);
        left *= kMasterGain;
        right *= kMasterGain;
        const float gain = master_gain(left, right);
        out[2 * n] = soft_clip(left * gain);
        out[2 * n + 1] = soft_clip(right * gain);
    }
}

void Engine::process(float* interleaved_stereo, std::uint32_t frames) noexcept {
    const ScopedFlushDenormals flush_denormals;

    read_modulation(false);
    const bool playing = playing_.load(std::memory_order_relaxed);
    if (was_playing_ && !playing) {
        for (auto& voice : voices_) voice.synth.release();
    }
    was_playing_ = playing;

    while (frames > 0) {
        if (control_phase_ == 0) update_filters();

        std::uint32_t segment = std::min(frames, kControlInterval - control_phase_);
        if (playing) {
            for (std::size_t i = 0; i < kMaxLayers; ++i) {
                if (!layers_[i].active) continue;
                trigger_due_events(i);
                const std::uint64_t until_next = layers_[i].next_sample - clock_.position();
                segment = static_cast<std::uint32_t>(std::min<std::uint64_t>(segment, until_next));
            }
        }

        render(interleaved_stereo, segment);

        if (playing) clock_.advance(segment);
        control_phase_ = (control_phase_ + segment) % kControlInterval;
        interleaved_stereo += 2 * static_cast<std::size_t>(segment);
        frames -= segment;
    }

    const auto active = std::count_if(voices_.begin(), voices_.end(), [](const Voice& voice) {
        return !voice.synth.is_idle() && !voice.synth.is_fading();
    });
    feedback_.active_voices.store(static_cast<int>(active), std::memory_order_relaxed);
    feedback_.beat_position.store(clock_.beats(), std::memory_order_relaxed);
}

} // namespace chroma
