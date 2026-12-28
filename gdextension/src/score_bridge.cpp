#include "score_bridge.h"

#include <algorithm>
#include <cmath>
#include <utility>
#include <vector>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/error_macros.hpp>

#include "chroma/role_layers.h"
#include "chroma/stroke_patterns.h"
#include "layer_orders.h"

using namespace godot;

namespace {
constexpr const char* kNoLayer = "La capa no existe.";
constexpr const char* kNoBow = "Ese trazo de arco no existe o no se puede tocar.";
}

void ScoreBridge::setup(std::shared_ptr<const std::vector<SceneEntry>> scenes, std::uint32_t seed) {
    scenes_ = std::move(scenes);
    recorder_ = std::make_unique<chroma::ScoreRecorder>(seed);
}

bool ScoreBridge::set_scene(int id) {
    ERR_FAIL_COND_V_MSG(!scenes_ || id < 0 || id >= static_cast<int>(scenes_->size()), false, "La escena no existe.");
    chroma::Scene scene = (*scenes_)[static_cast<std::size_t>(id)].scene;
    scene.tag = static_cast<std::uint32_t>(id) + 1;
    return recorder_->set_scene(scene);
}

bool ScoreBridge::add_stroke(int layer_id, int pattern_id, float pan) {
    ERR_FAIL_INDEX_V_MSG(pattern_id, chroma::kStrokePatternCount, false, "El patron no existe.");
    ERR_FAIL_COND_V_MSG(layer_id < 0 || !recorder_->add_layer(static_cast<std::size_t>(layer_id), chroma::role_layer(pattern_id), pan), false,
                        "La capa no existe o esta ocupada.");
    return true;
}

void ScoreBridge::remove_stroke(int layer_id) { ERR_FAIL_COND_MSG(!recorder_->remove_layer(static_cast<std::size_t>(layer_id)), kNoLayer); }

void ScoreBridge::touch_layer(int layer_id) { ERR_FAIL_COND_MSG(!recorder_->touch_layer(static_cast<std::size_t>(layer_id)), kNoLayer); }

void ScoreBridge::set_layer_gesture(int layer_id, int register_shift, float gesture_density, bool held, float cycle_beats, int tone, int voicing, bool mirror_voice) {
    ERR_FAIL_INDEX_MSG(tone, 4, "El color no existe.");
    ERR_FAIL_INDEX_MSG(voicing, 4, "La forma del acorde no existe.");
    ERR_FAIL_COND_MSG(!recorder_->set_gesture(static_cast<std::size_t>(layer_id), make_gesture(register_shift, gesture_density, held, cycle_beats, tone, voicing, mirror_voice)), kNoLayer);
}

void ScoreBridge::set_layer_mask(int layer_id, std::int64_t mask) {
    ERR_FAIL_COND_MSG(!recorder_->set_mask(static_cast<std::size_t>(layer_id), static_cast<std::uint32_t>(mask)), kNoLayer);
}

bool ScoreBridge::add_bow_layer(int layer_id, int role) {
    ERR_FAIL_INDEX_V_MSG(role, chroma::kRoleCount, false, "El instrumento no existe.");
    ERR_FAIL_COND_V_MSG(layer_id < 0 || !recorder_->add_layer(static_cast<std::size_t>(layer_id), chroma::bow_layer(role), 0.0f), false,
                        "El instrumento no sabe frotar, o la capa no existe o esta ocupada.");
    return true;
}

bool ScoreBridge::add_pluck_layer(int layer_id, int role) {
    ERR_FAIL_INDEX_V_MSG(role, chroma::kRoleCount, false, "El instrumento no existe.");
    ERR_FAIL_COND_V_MSG(layer_id < 0 || !recorder_->add_layer(static_cast<std::size_t>(layer_id), chroma::pluck_layer(role), 0.0f), false,
                        "El instrumento no se pulsa, o la capa no existe o esta ocupada.");
    return true;
}

void ScoreBridge::lower_bow(int slot, int layer_id, int, float, float, float) {
    ERR_FAIL_COND_MSG(!recorder_->lower_bow(static_cast<std::size_t>(slot), static_cast<std::size_t>(layer_id)), kNoBow);
}

bool ScoreBridge::set_bow(int slot, int layer_id, int section, double beat, int tone, const PackedFloat32Array& points, std::int64_t mask) {
    ERR_FAIL_INDEX_V_MSG(tone, 4, false, "El color no existe.");
    ERR_FAIL_COND_V_MSG(!recorder_->set_bow(static_cast<std::size_t>(slot), static_cast<std::size_t>(layer_id), make_bow(section, beat, tone, points, mask)), false, kNoBow);
    return true;
}

void ScoreBridge::set_bow_mask(int slot, std::int64_t mask) {
    ERR_FAIL_COND_MSG(!recorder_->set_bow_mask(static_cast<std::size_t>(slot), static_cast<std::uint32_t>(mask)), kNoBow);
}

void ScoreBridge::clear_bow(int slot) { ERR_FAIL_COND_MSG(!recorder_->clear_bow(static_cast<std::size_t>(slot)), kNoBow); }

// Las vueltas se cuentan hacia atrás, de principio a principio, hasta dar con el de la escena.
Dictionary ScoreBridge::section_place_at(double seconds) const {
    constexpr double kJustBefore = 1.0e-3; // Beats
    const int section = recorder_->section_at(seconds);
    const double beat = recorder_->section_beat_at(seconds);
    const std::uint32_t tag = recorder_->scene_tag_at(seconds);
    if (tag == 0) return make_place(section, beat, nullptr, {});
    const chroma::HarmonyEngine& harmony = (*scenes_)[tag - 1].scene.harmony;
    const auto length_of = [&harmony](int wanted) {
        std::size_t i = 0;
        while (harmony.span(i).section != wanted) ++i;
        return harmony.span(i).length;
    };
    std::vector<SectionPass> recent{{section, beat, length_of(section)}};
    // En la cola la cuenta sigue, pero la pieza se ha quedado en su último beat (ScoreRecorder::section_beat_at).
    const double end = recorder_->score().beats;
    const double now = end > 0.0 ? std::min(recorder_->beat_at(seconds), end) : recorder_->beat_at(seconds);
    double since = beat;
    while (recent.size() <= harmony.order_size() && now - since > kJustBefore) {
        const double before = recorder_->seconds_at(now - since - kJustBefore);
        const int last = recorder_->section_at(before);
        const double lasted = recorder_->section_beat_at(before) + kJustBefore;
        if (recorder_->scene_tag_at(before) != tag || std::abs(lasted - length_of(last)) > 2.0 * kJustBefore) break; // Otra escena, o cortada
        since += length_of(last);
        recent.push_back({last, since, length_of(last)});
    }
    return make_place(section, beat, &harmony, recent);
}

void ScoreBridge::set_layer_pan(int layer_id, float pan, float spread) {
    chroma::LayerModulation* const modulation = recorder_->modulation(static_cast<std::size_t>(layer_id));
    ERR_FAIL_NULL_MSG(modulation, kNoLayer);
    write_pan(*modulation, pan, spread);
}

void ScoreBridge::update_layer_modulation(int layer_id, float cutoff, float reverb_send, float expression, float tremolo, float pitch_wobble) {
    chroma::LayerModulation* const modulation = recorder_->modulation(static_cast<std::size_t>(layer_id));
    ERR_FAIL_NULL_MSG(modulation, kNoLayer);
    write_modulation(*modulation, cutoff, reverb_send, expression, tremolo, pitch_wobble);
}

void ScoreBridge::set_layer_sends(int layer_id, float water, float echo, float breeze) {
    chroma::LayerModulation* const modulation = recorder_->modulation(static_cast<std::size_t>(layer_id));
    ERR_FAIL_NULL_MSG(modulation, kNoLayer);
    write_sends(*modulation, water, echo, breeze);
}

void ScoreBridge::set_instrument_level(int role, float level) {
    ERR_FAIL_INDEX_MSG(role, chroma::kRoleCount, "El instrumento no existe.");
    recorder_->set_level(chroma::role_layer(role).instrument, level);
}

void ScoreBridge::set_role_cues(int role, bool enabled) {
    ERR_FAIL_INDEX_MSG(role, chroma::kRoleCount, "El instrumento no existe.");
    recorder_->set_cues(role, enabled);
}

PackedFloat32Array ScoreBridge::get_layer_levels() const {
    PackedFloat32Array none;
    none.resize(static_cast<std::int64_t>(chroma::kLayerCount));
    none.fill(0.0f);
    return none;
}

void ScoreBridge::advance(double seconds) { recorder_->advance(seconds); }

void ScoreBridge::finish(double beats) { recorder_->finish(beats); }

void ScoreBridge::_bind_methods() {
    ClassDB::bind_method(D_METHOD("set_scene", "id"), &ScoreBridge::set_scene);
    ClassDB::bind_method(D_METHOD("add_stroke", "layer_id", "pattern_id", "pan"), &ScoreBridge::add_stroke);
    ClassDB::bind_method(D_METHOD("remove_stroke", "layer_id"), &ScoreBridge::remove_stroke);
    ClassDB::bind_method(D_METHOD("touch_layer", "layer_id"), &ScoreBridge::touch_layer);
    ClassDB::bind_method(D_METHOD("set_layer_gesture", "layer_id", "register_shift", "gesture_density", "held", "cycle_beats", "tone", "voicing", "mirror_voice"),
                         &ScoreBridge::set_layer_gesture, DEFVAL(false), DEFVAL(0.0f), DEFVAL(0), DEFVAL(0), DEFVAL(false));
    ClassDB::bind_method(D_METHOD("set_layer_mask", "layer_id", "mask"), &ScoreBridge::set_layer_mask);
    ClassDB::bind_method(D_METHOD("add_bow_layer", "layer_id", "role"), &ScoreBridge::add_bow_layer);
    ClassDB::bind_method(D_METHOD("add_pluck_layer", "layer_id", "role"), &ScoreBridge::add_pluck_layer);
    ClassDB::bind_method(D_METHOD("lower_bow", "slot", "layer_id", "tone", "height", "pressure", "pan"), &ScoreBridge::lower_bow);
    ClassDB::bind_method(D_METHOD("move_bow", "height", "pressure", "pan"), &ScoreBridge::move_bow);
    ClassDB::bind_method(D_METHOD("lift_bow"), &ScoreBridge::lift_bow);
    ClassDB::bind_method(D_METHOD("set_bow", "slot", "layer_id", "section", "beat", "tone", "points", "mask"), &ScoreBridge::set_bow, DEFVAL(0xFFFFFFFFll));
    ClassDB::bind_method(D_METHOD("set_bow_mask", "slot", "mask"), &ScoreBridge::set_bow_mask);
    ClassDB::bind_method(D_METHOD("clear_bow", "slot"), &ScoreBridge::clear_bow);
    ClassDB::bind_method(D_METHOD("set_layer_pan", "layer_id", "pan", "spread"), &ScoreBridge::set_layer_pan, DEFVAL(0.0f));
    ClassDB::bind_method(D_METHOD("update_layer_modulation", "layer_id", "cutoff", "reverb_send", "expression", "tremolo", "pitch_wobble"),
                         &ScoreBridge::update_layer_modulation, DEFVAL(0.0f), DEFVAL(0.0f));
    ClassDB::bind_method(D_METHOD("set_layer_sends", "layer_id", "water", "echo", "breeze"), &ScoreBridge::set_layer_sends);
    ClassDB::bind_method(D_METHOD("set_instrument_level", "role", "level"), &ScoreBridge::set_instrument_level);
    ClassDB::bind_method(D_METHOD("set_role_cues", "role", "enabled"), &ScoreBridge::set_role_cues);
    ClassDB::bind_method(D_METHOD("get_clock_beat"), &ScoreBridge::get_clock_beat);
    ClassDB::bind_method(D_METHOD("get_section"), &ScoreBridge::get_section);
    ClassDB::bind_method(D_METHOD("get_layer_levels"), &ScoreBridge::get_layer_levels);
    ClassDB::bind_method(D_METHOD("advance", "seconds"), &ScoreBridge::advance);
    ClassDB::bind_method(D_METHOD("finish", "beats"), &ScoreBridge::finish);
    ClassDB::bind_method(D_METHOD("get_duration"), &ScoreBridge::get_duration);
    ClassDB::bind_method(D_METHOD("beat_at", "seconds"), &ScoreBridge::beat_at);
    ClassDB::bind_method(D_METHOD("time_at", "beat"), &ScoreBridge::time_at);
    ClassDB::bind_method(D_METHOD("section_at", "seconds"), &ScoreBridge::section_at);
    ClassDB::bind_method(D_METHOD("get_section_place"), &ScoreBridge::get_section_place);
    ClassDB::bind_method(D_METHOD("section_place_at", "seconds"), &ScoreBridge::section_place_at);
}
