#include "audio_bridge.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/error_macros.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include "chroma/demo_layers.h"
#include "chroma/own_scenes.h"
#include "chroma/role_layers.h"

using namespace godot;

namespace {
constexpr std::uint32_t kIdBits = 16;
constexpr std::uint32_t kIdMask = (1u << kIdBits) - 1;
} // namespace

AudioBridge::AudioBridge() : audio_(std::make_unique<chroma::AudioDevice>()) {
    for (int id = 0; id < chroma::kOwnSceneCount; ++id) {
        keep_scene(*chroma::own_scene_spec(id), *chroma::own_scene(id));
    }
}
AudioBridge::~AudioBridge() = default; // AudioDevice cierra el dispositivo

bool AudioBridge::start_audio() {
    if (audio_->is_running()) return true;
    ERR_FAIL_COND_V_MSG(!audio_->start(), false, String::utf8(audio_->last_error().c_str()));
    const chroma::AudioDeviceInfo& info = audio_->info();
    UtilityFunctions::print("AudioBridge: ", String::utf8(info.name.c_str()), " (",
                            info.backend.c_str(), "), motor a ", info.sample_rate,
                            " Hz, dispositivo a ", info.device_sample_rate, " Hz, ", info.periods,
                            " x ", info.period_frames, " muestras");
    return true;
}

void AudioBridge::stop_audio() { audio_->stop(); }

void AudioBridge::set_playing(bool playing) {
    ERR_FAIL_COND_MSG(!audio_->set_playing(playing), "Cola de audio llena: orden descartada.");
}

void AudioBridge::set_muted(bool muted) { audio_->set_muted(muted); }

int AudioBridge::add_demo_stroke() {
    const int layer = audio_->add_stroke(chroma::viola_demo_layer());
    ERR_FAIL_COND_V_MSG(layer < 0, -1, "No quedan capas libres o la cola de audio esta llena.");
    return layer;
}

bool AudioBridge::add_stroke(int layer_id, int pattern_id, float pan) {
    ERR_FAIL_INDEX_V_MSG(pattern_id, chroma::kStrokePatternCount, false, "El patron no existe.");
    ERR_FAIL_COND_V_MSG(!audio_->add_stroke(layer_id, chroma::role_layer(pattern_id), pan),
                        false, "La capa no existe, esta ocupada o la cola de audio esta llena.");
    return true;
}

void AudioBridge::touch_layer(int layer_id) {
    ERR_FAIL_COND_MSG(!audio_->touch_layer(layer_id),
                      "La capa no existe o la cola de audio esta llena.");
}

void AudioBridge::set_layer_gesture(int layer_id, int register_shift, float gesture_density, bool held, float cycle_beats, int tone, int voicing, bool mirror_voice) {
    ERR_FAIL_INDEX_MSG(tone, 4, "El color no existe.");
    ERR_FAIL_INDEX_MSG(voicing, 4, "La forma del acorde no existe.");
    chroma::LayerGesture gesture;
    gesture.register_shift = register_shift;
    gesture.density = gesture_density;
    gesture.held = held;
    gesture.cycle_beats = cycle_beats;
    gesture.tone = static_cast<chroma::Tone>(tone);
    gesture.voicing = static_cast<chroma::Voicing>(voicing);
    gesture.mirror_voice = mirror_voice;
    ERR_FAIL_COND_MSG(!audio_->set_layer_gesture(layer_id, gesture),
                      "La capa no existe o la cola de audio esta llena.");
}

void AudioBridge::set_layer_mask(int layer_id, std::int64_t mask) {
    ERR_FAIL_COND_MSG(!audio_->set_layer_mask(layer_id, static_cast<std::uint32_t>(mask)),
                      "La capa no existe o la cola de audio esta llena.");
}

void AudioBridge::clear_strokes() {
    ERR_FAIL_COND_MSG(!audio_->clear_strokes(), "Cola de audio llena: orden descartada.");
}

void AudioBridge::set_layer_pan(int layer_id, float pan, float spread) {
    chroma::LayerModulation* modulation = audio_->modulation(layer_id);
    ERR_FAIL_NULL_MSG(modulation, "La capa no existe.");
    modulation->pan.store(pan, std::memory_order_relaxed);
    modulation->spread.store(spread, std::memory_order_relaxed);
}

void AudioBridge::remove_stroke(int layer_id) {
    ERR_FAIL_COND_MSG(!audio_->remove_stroke(layer_id),
                      "La capa no existe o la cola de audio esta llena.");
}

void AudioBridge::update_layer_modulation(int layer_id, float cutoff, float reverb_send,
                                          float expression, float tremolo, float pitch_wobble) {
    chroma::LayerModulation* modulation = audio_->modulation(layer_id);
    ERR_FAIL_NULL_MSG(modulation, "La capa no existe.");
    modulation->filter_cutoff.store(cutoff, std::memory_order_relaxed);
    modulation->reverb_send.store(reverb_send, std::memory_order_relaxed);
    modulation->expression.store(expression, std::memory_order_relaxed);
    modulation->tremolo.store(tremolo, std::memory_order_relaxed);
    modulation->pitch_wobble.store(pitch_wobble, std::memory_order_relaxed);
}

void AudioBridge::set_layer_sends(int layer_id, float water, float echo, float breeze) {
    chroma::LayerModulation* modulation = audio_->modulation(layer_id);
    ERR_FAIL_NULL_MSG(modulation, "La capa no existe.");
    modulation->send_water.store(water, std::memory_order_relaxed);
    modulation->send_echo.store(echo, std::memory_order_relaxed);
    modulation->send_breeze.store(breeze, std::memory_order_relaxed);
}

void AudioBridge::set_instrument_level(int role, float level) {
    ERR_FAIL_INDEX_MSG(role, chroma::kRoleCount, "El instrumento no existe.");
    audio_->set_instrument_level(chroma::role_layer(role).instrument, level);
}

double AudioBridge::get_clock_beat() const {
    return audio_->feedback().beat_position.load(std::memory_order_relaxed);
}

PackedFloat32Array AudioBridge::get_layer_levels() const {
    const auto& levels = audio_->feedback().layer_level;
    PackedFloat32Array out;
    out.resize(static_cast<int64_t>(levels.size()));
    float* const values = out.ptrw();
    for (std::size_t i = 0; i < levels.size(); ++i) values[i] = levels[i].load(std::memory_order_relaxed);
    return out;
}

const Dictionary& AudioBridge::keep_scene(const chroma::SceneSpec& spec, const chroma::Scene& scene) {
    Dictionary info;
    info["id"] = static_cast<int>(scenes_.size());
    info["name"] = String::utf8(spec.name.c_str());
    info["minor"] = spec.mode == chroma::Mode::AMinor;
    info["chords"] = static_cast<int>(spec.steps.size());
    PackedInt32Array form;
    for (std::size_t i = 0; i < scene.harmony.order_size(); ++i) form.push_back(scene.harmony.span(i).section);
    info["form"] = form;
    scenes_.push_back({scene, info});
    return scenes_.back().info;
}

TypedArray<Dictionary> AudioBridge::get_scenes() const {
    TypedArray<Dictionary> list;
    for (const SceneEntry& entry : scenes_) list.push_back(entry.info);
    return list;
}

Dictionary AudioBridge::load_scene(const String& text) {
    std::string error = "demasiadas escenas";
    if (scenes_.size() <= kIdMask) {
        const auto spec = chroma::parse_scene(text.utf8().get_data(), error);
        const auto scene = spec ? chroma::arrange_scene(*spec, error) : std::nullopt;
        if (scene) return keep_scene(*spec, *scene);
    }
    UtilityFunctions::print_verbose("AudioBridge: escena descartada, ", String::utf8(error.c_str()));
    return {};
}

bool AudioBridge::set_scene(int id) {
    ERR_FAIL_INDEX_V_MSG(id, static_cast<int>(scenes_.size()), false, "La escena no existe.");
    chroma::Scene& scene = scenes_[static_cast<std::size_t>(id)].scene;
    scene.tag = (((requested_tag_ >> kIdBits) + 1) << kIdBits) | static_cast<std::uint32_t>(id);
    ERR_FAIL_COND_V_MSG(!audio_->set_scene(scene), false, "La cola de audio esta llena: orden descartada.");
    requested_tag_ = scene.tag;
    return true;
}

int AudioBridge::get_active_scene() const {
    return static_cast<int>(audio_->feedback().scene_tag.load(std::memory_order_relaxed) & kIdMask);
}

int AudioBridge::get_pending_scene() const {
    const bool entered = audio_->feedback().scene_tag.load(std::memory_order_relaxed) == requested_tag_;
    return entered ? -1 : static_cast<int>(requested_tag_ & kIdMask);
}

int AudioBridge::get_section() const {
    const chroma::EngineFeedback& feedback = audio_->feedback();
    const std::uint32_t id = feedback.scene_tag.load(std::memory_order_acquire) & kIdMask; // Antes que el beat
    return scenes_[id].scene.harmony.span_at(feedback.scene_beat.load(std::memory_order_relaxed)).section;
}

bool AudioBridge::start_export(const String& path) {
    chroma::Score score = audio_->snapshot(scenes_[static_cast<std::size_t>(get_active_scene())].scene);
    if (score.layers.empty()) return false;
    const CharString utf8 = path.utf8();
    return export_.start(std::move(score), std::filesystem::path(reinterpret_cast<const char8_t*>(utf8.get_data())));
}

void AudioBridge::cancel_export() { export_.cancel(); }

int AudioBridge::get_export_state() const { return static_cast<int>(export_.state()); }

float AudioBridge::get_export_progress() const { return export_.progress(); }

void AudioBridge::_bind_methods() {
    ClassDB::bind_method(D_METHOD("start_audio"), &AudioBridge::start_audio);
    ClassDB::bind_method(D_METHOD("stop_audio"), &AudioBridge::stop_audio);
    ClassDB::bind_method(D_METHOD("set_playing", "playing"), &AudioBridge::set_playing);
    ClassDB::bind_method(D_METHOD("set_muted", "muted"), &AudioBridge::set_muted);
    ClassDB::bind_method(D_METHOD("add_demo_stroke"), &AudioBridge::add_demo_stroke);
    ClassDB::bind_method(D_METHOD("remove_stroke", "layer_id"), &AudioBridge::remove_stroke);
    ClassDB::bind_method(
        D_METHOD("update_layer_modulation", "layer_id", "cutoff", "reverb_send", "expression",
                 "tremolo", "pitch_wobble"),
        &AudioBridge::update_layer_modulation, DEFVAL(0.0f), DEFVAL(0.0f));
    ClassDB::bind_method(D_METHOD("set_layer_sends", "layer_id", "water", "echo", "breeze"), &AudioBridge::set_layer_sends);
    ClassDB::bind_method(D_METHOD("add_stroke", "layer_id", "pattern_id", "pan"),
                         &AudioBridge::add_stroke);
    ClassDB::bind_method(D_METHOD("touch_layer", "layer_id"), &AudioBridge::touch_layer);
    ClassDB::bind_method(D_METHOD("set_layer_gesture", "layer_id", "register_shift", "gesture_density", "held", "cycle_beats", "tone", "voicing", "mirror_voice"),
                         &AudioBridge::set_layer_gesture, DEFVAL(false), DEFVAL(0.0f), DEFVAL(0), DEFVAL(0), DEFVAL(false));
    ClassDB::bind_method(D_METHOD("set_layer_mask", "layer_id", "mask"), &AudioBridge::set_layer_mask);
    ClassDB::bind_method(D_METHOD("clear_strokes"), &AudioBridge::clear_strokes);
    ClassDB::bind_method(D_METHOD("set_layer_pan", "layer_id", "pan", "spread"), &AudioBridge::set_layer_pan, DEFVAL(0.0f));
    ClassDB::bind_method(D_METHOD("set_instrument_level", "role", "level"), &AudioBridge::set_instrument_level);
    ClassDB::bind_method(D_METHOD("start_export", "path"), &AudioBridge::start_export);
    ClassDB::bind_method(D_METHOD("cancel_export"), &AudioBridge::cancel_export);
    ClassDB::bind_method(D_METHOD("get_export_state"), &AudioBridge::get_export_state);
    ClassDB::bind_method(D_METHOD("get_export_progress"), &AudioBridge::get_export_progress);
    ClassDB::bind_method(D_METHOD("get_clock_beat"), &AudioBridge::get_clock_beat);
    ClassDB::bind_method(D_METHOD("get_layer_levels"), &AudioBridge::get_layer_levels);
    ClassDB::bind_method(D_METHOD("get_scenes"), &AudioBridge::get_scenes);
    ClassDB::bind_method(D_METHOD("load_scene", "text"), &AudioBridge::load_scene);
    ClassDB::bind_method(D_METHOD("set_scene", "id"), &AudioBridge::set_scene);
    ClassDB::bind_method(D_METHOD("get_active_scene"), &AudioBridge::get_active_scene);
    ClassDB::bind_method(D_METHOD("get_pending_scene"), &AudioBridge::get_pending_scene);
    ClassDB::bind_method(D_METHOD("get_section"), &AudioBridge::get_section);
}
