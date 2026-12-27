#include "chroma/score_recorder.h"

#include <algorithm>
#include <cmath>

namespace chroma {
namespace {

constexpr double kRounding = 1.0e-7; // Beats: menos que una muestra

} // namespace

ScoreRecorder::ScoreRecorder(std::uint32_t seed) {
    score_.seed = seed;
    stretches_.push_back({0.0, 0.0, 120.0, 0.0, kNone}); // Como el motor antes de recibir una escena
}

bool ScoreRecorder::set_scene(const Scene& scene) {
    if (!(scene.bpm >= Engine::kMinBpm && scene.bpm <= Engine::kMaxBpm) || !is_complete(scene)) return false;
    const auto known = std::find_if(score_.scenes.begin(), score_.scenes.end(), [&](const Scene& s) { return s.tag == scene.tag; });
    const auto index = static_cast<std::size_t>(known - score_.scenes.begin());
    if (known == score_.scenes.end()) score_.scenes.push_back(scene);
    write(ScoreEvent::SetScene{index});
    if (started_) {
        waiting_ = index;
    } else {
        const double now = beat(), origin = kBeatsPerBar * std::floor(now / kBeatsPerBar); // La misma cuenta que Engine::enter_scene()
        stretches_.clear();
        enter(0.0, std::max(now, origin + opening_beat(scene)), origin, index);
    }
    return true;
}

bool ScoreRecorder::add_layer(std::size_t layer, const LayerConfig& config, float pan) {
    if (layer >= used_.size() || used_[layer] || config.pattern.size() == 0 || config.max_polyphony < 1) return false;
    used_[layer] = true;
    ModulationValues{}.write_to(modulation_[layer]);
    modulation_[layer].pan = pan;
    written_[layer] = ModulationValues(modulation_[layer]);
    write(ScoreEvent::AddLayer{layer, score_.layers.size(), written_[layer]});
    score_.layers.push_back(config);
    return true;
}

bool ScoreRecorder::remove_layer(std::size_t layer) {
    if (!modulation(layer)) return false;
    used_[layer] = false;
    write(ScoreEvent::RemoveLayer{layer});
    return true;
}

bool ScoreRecorder::touch_layer(std::size_t layer) {
    if (!modulation(layer)) return false;
    write(ScoreEvent::TouchLayer{layer});
    return true;
}

bool ScoreRecorder::set_gesture(std::size_t layer, const LayerGesture& gesture) {
    if (!modulation(layer)) return false;
    write(ScoreEvent::SetGesture{layer, gesture});
    return true;
}

bool ScoreRecorder::set_mask(std::size_t layer, std::uint32_t mask) {
    if (mask == 0) return remove_layer(layer);
    if (!modulation(layer)) return false;
    write(ScoreEvent::SetMask{layer, mask});
    return true;
}

LayerModulation* ScoreRecorder::modulation(std::size_t layer) noexcept {
    return layer < used_.size() && used_[layer] ? &modulation_[layer] : nullptr;
}

void ScoreRecorder::set_level(Instrument instrument, float level) { write(ScoreEvent::SetLevel{instrument, level}); }

void ScoreRecorder::set_cues(int role, bool enabled) { write(ScoreEvent::SetCues{role, enabled}); }

void ScoreRecorder::write_modulations() {
    for (std::size_t i = 0; i < used_.size(); ++i) {
        if (!used_[i]) continue;
        const ModulationValues now(modulation_[i]);
        if (now.values == written_[i].values) continue;
        written_[i] = now;
        write(ScoreEvent::Modulate{i, now});
    }
}

void ScoreRecorder::advance(double seconds) {
    write_modulations();
    started_ = true;
    const double target = now_ + seconds;
    if (waiting_ != kNone) {
        const double bar = kBeatsPerBar * std::ceil((beat() - kRounding) / kBeatsPerBar);
        const double at = std::max(seconds_at(bar), now_);
        if (at <= target) {
            enter(at, bar, bar, waiting_);
            waiting_ = kNone;
        }
    }
    now_ = target;
}

void ScoreRecorder::finish(double beats) {
    write_modulations();
    score_.beats = beats;
}

void ScoreRecorder::enter(double seconds, double beat, double origin, std::size_t scene) {
    stretches_.push_back({seconds, beat, score_.scenes[scene].bpm, origin, scene});
}

const ScoreRecorder::Stretch& ScoreRecorder::stretch_at(double seconds) const noexcept {
    std::size_t i = stretches_.size() - 1;
    while (i > 0 && stretches_[i].seconds > seconds) --i;
    return stretches_[i];
}

double ScoreRecorder::beat_at(double seconds) const noexcept {
    const Stretch& s = stretch_at(seconds);
    return s.beat + (seconds - s.seconds) * s.bpm / 60.0;
}

double ScoreRecorder::seconds_at(double beat) const noexcept {
    std::size_t i = stretches_.size() - 1;
    while (i > 0 && stretches_[i].beat > beat) --i;
    return stretches_[i].seconds + (beat - stretches_[i].beat) * 60.0 / stretches_[i].bpm;
}

int ScoreRecorder::section_at(double seconds) const noexcept {
    if (score_.beats > 0.0) seconds = std::min(seconds, seconds_at(score_.beats) - 1.0e-4);
    const Stretch& s = stretch_at(seconds);
    if (s.scene == kNone) return 0;
    return score_.scenes[s.scene].harmony.span_at(std::max(0.0, beat_at(seconds) - s.origin)).section;
}

std::uint32_t ScoreRecorder::scene_tag_at(double seconds) const noexcept {
    const Stretch& s = stretch_at(seconds);
    return s.scene == kNone ? 0 : score_.scenes[s.scene].tag;
}

} // namespace chroma
