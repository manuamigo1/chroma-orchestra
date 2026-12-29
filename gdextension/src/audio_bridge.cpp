#include "audio_bridge.h"

#include <algorithm>
#include <tuple>
#include <utility>
#include <vector>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/error_macros.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include "chroma/demo_layers.h"
#include "chroma/own_scenes.h"
#include "chroma/role_layers.h"
#include "chroma/version.h"
#include "layer_orders.h"

using namespace godot;

namespace {
constexpr std::uint32_t kIdBits = 16;
constexpr std::uint32_t kIdMask = (1u << kIdBits) - 1;

std::filesystem::path to_path(const String& path) {
    const CharString utf8 = path.utf8();
    return reinterpret_cast<const char8_t*>(utf8.get_data());
}

// Las notas de la pieza entera, sección a sección en el orden en que suenan.
Array list_notes(const chroma::SceneSpec& spec, const chroma::Scene& scene) {
    struct Placed {
        double beat;
        const chroma::PieceNote* note;
    };
    std::vector<Placed> placed;
    for (std::size_t i = 0; i < scene.harmony.order_size(); ++i) {
        const chroma::HarmonyEngine::Span span = scene.harmony.span(i);
        for (const chroma::PieceNote& note : span.section == 0 ? spec.notes : spec.notes_b) placed.push_back({span.start + note.beat, &note});
    }
    std::sort(placed.begin(), placed.end(), [](const Placed& a, const Placed& b) {
        return std::tie(a.beat, a.note->role, a.note->midi) < std::tie(b.beat, b.note->role, b.note->midi);
    });
    Array list;
    for (const Placed& at : placed) {
        const chroma::Chord& chord = scene.harmony.chord_at(at.beat);
        Dictionary note;
        note["role"] = at.note->role;
        note["beat"] = at.beat;
        note["beats"] = at.note->beats;
        note["midi"] = at.note->midi;
        note["velocity"] = at.note->velocity;
        note["root"] = chord.root_pc;
        note["in_chord"] = chroma::relate_note(at.note->midi, chord, 0).ref == chroma::NoteRef::ChordTone;
        note.make_read_only();
        list.push_back(note);
    }
    list.make_read_only();
    return list;
}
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

bool AudioBridge::add_stroke(int layer_id, int pattern_id, float pan, bool muted) {
    ERR_FAIL_INDEX_V_MSG(pattern_id, chroma::kStrokePatternCount, false, "El patron no existe.");
    ERR_FAIL_COND_V_MSG(!audio_->add_stroke(layer_id, make_layer(pattern_id, muted), pan),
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
    ERR_FAIL_COND_MSG(!audio_->set_layer_gesture(layer_id, make_gesture(register_shift, gesture_density, held, cycle_beats, tone, voicing, mirror_voice)),
                      "La capa no existe o la cola de audio esta llena.");
}

void AudioBridge::set_layer_mask(int layer_id, std::int64_t mask) {
    ERR_FAIL_COND_MSG(!audio_->set_layer_mask(layer_id, static_cast<std::uint32_t>(mask)),
                      "La capa no existe o la cola de audio esta llena.");
}

void AudioBridge::set_layer_muted(int layer_id, bool muted) {
    ERR_FAIL_COND_MSG(!audio_->set_layer_muted(layer_id, muted), "La capa no existe o la cola de audio esta llena.");
}

bool AudioBridge::add_bow_layer(int layer_id, int role) {
    ERR_FAIL_INDEX_V_MSG(role, chroma::kRoleCount, false, "El instrumento no existe.");
    ERR_FAIL_COND_V_MSG(!audio_->add_stroke(layer_id, chroma::bow_layer(role)), false,
                        "El instrumento no se frota ni se sopla, la capa no existe o esta ocupada, o la cola de audio esta llena.");
    return true;
}

namespace {
constexpr const char* kNoBow = "Ese trazo de arco no se puede tocar, o la cola de audio esta llena.";
}

void AudioBridge::lower_bow(int slot, int layer_id, int tone, float height, float pressure, float pan) {
    ERR_FAIL_INDEX_MSG(tone, 4, "El color no existe.");
    ERR_FAIL_COND_MSG(!audio_->lower_bow(slot, layer_id, static_cast<chroma::Tone>(tone), height, pressure, pan), kNoBow);
}

void AudioBridge::move_bow(float height, float pressure, float pan) { audio_->move_bow(height, pressure, pan); }

void AudioBridge::lift_bow() { ERR_FAIL_COND_MSG(!audio_->lift_bow(), "Cola de audio llena: orden descartada."); }

bool AudioBridge::set_bow(int slot, int layer_id, int section, double beat, int tone, const PackedFloat32Array& points, std::int64_t mask, bool muted) {
    ERR_FAIL_INDEX_V_MSG(tone, 4, false, "El color no existe.");
    ERR_FAIL_COND_V_MSG(!audio_->set_bow(slot, layer_id, make_bow(section, beat, tone, points, mask, muted)), false, kNoBow);
    return true;
}

void AudioBridge::set_bow_mask(int slot, std::int64_t mask) { ERR_FAIL_COND_MSG(!audio_->set_bow_mask(slot, static_cast<std::uint32_t>(mask)), kNoBow); }

void AudioBridge::set_bow_muted(int slot, bool muted) { ERR_FAIL_COND_MSG(!audio_->set_bow_muted(slot, muted), kNoBow); }

void AudioBridge::clear_bow(int slot) { ERR_FAIL_COND_MSG(!audio_->clear_bow(slot), kNoBow); }

bool AudioBridge::add_pluck_layer(int layer_id, int role) {
    ERR_FAIL_INDEX_V_MSG(role, chroma::kRoleCount, false, "El instrumento no existe.");
    ERR_FAIL_COND_V_MSG(!audio_->add_stroke(layer_id, chroma::pluck_layer(role)), false,
                        "El instrumento no se pulsa, la capa no existe o esta ocupada, o la cola de audio esta llena.");
    return true;
}

double AudioBridge::settle_pluck(double beat) const { return chroma::settle_pluck(beat, feel_.pulse); }

PackedFloat32Array AudioBridge::list_plucks(int scene_id, int role, int section, double beat, int tone, const PackedFloat32Array& points, std::int64_t mask, double start) const {
    ERR_FAIL_INDEX_V_MSG(scene_id, static_cast<int>(scenes_->size()), {}, "La escena no existe.");
    ERR_FAIL_INDEX_V_MSG(role, chroma::kRoleCount, {}, "El instrumento no existe.");
    ERR_FAIL_INDEX_V_MSG(tone, 4, {}, "El color no existe.");
    return make_plucks((*scenes_)[static_cast<std::size_t>(scene_id)].scene, role, make_bow(section, beat, tone, points, mask), points, feel_, start);
}

Dictionary AudioBridge::get_pluck_feel() const {
    Dictionary feel;
    feel["wait"] = feel_.wait_s;
    feel["gap"] = feel_.gap_s;
    feel["late"] = feel_.late_s;
    feel["rebound"] = feel_.rebound_s;
    feel["curve"] = feel_.curve;
    feel["pulse"] = feel_.pulse;
    return feel;
}

void AudioBridge::set_pluck_feel(const Dictionary& feel) {
    chroma::PluckFeel wanted;
    wanted.wait_s = feel.get("wait", feel_.wait_s);
    wanted.gap_s = feel.get("gap", feel_.gap_s);
    wanted.late_s = feel.get("late", feel_.late_s);
    wanted.rebound_s = feel.get("rebound", feel_.rebound_s);
    wanted.curve = feel.get("curve", feel_.curve);
    wanted.pulse = feel.get("pulse", feel_.pulse);
    wanted = chroma::limit_feel(wanted);
    ERR_FAIL_COND_MSG(!audio_->set_pluck_feel(wanted), "Cola de audio llena: orden descartada.");
    feel_ = wanted;
}

void AudioBridge::clear_strokes() {
    ERR_FAIL_COND_MSG(!audio_->clear_strokes(), "Cola de audio llena: orden descartada.");
}

void AudioBridge::set_layer_pan(int layer_id, float pan, float spread) {
    chroma::LayerModulation* modulation = audio_->modulation(layer_id);
    ERR_FAIL_NULL_MSG(modulation, "La capa no existe.");
    write_pan(*modulation, pan, spread);
}

void AudioBridge::remove_stroke(int layer_id) {
    ERR_FAIL_COND_MSG(!audio_->remove_stroke(layer_id),
                      "La capa no existe o la cola de audio esta llena.");
}

void AudioBridge::update_layer_modulation(int layer_id, float cutoff, float reverb_send,
                                          float expression, float tremolo, float pitch_wobble) {
    chroma::LayerModulation* modulation = audio_->modulation(layer_id);
    ERR_FAIL_NULL_MSG(modulation, "La capa no existe.");
    write_modulation(*modulation, cutoff, reverb_send, expression, tremolo, pitch_wobble);
}

void AudioBridge::set_layer_sends(int layer_id, float water, float echo, float breeze) {
    chroma::LayerModulation* modulation = audio_->modulation(layer_id);
    ERR_FAIL_NULL_MSG(modulation, "La capa no existe.");
    write_sends(*modulation, water, echo, breeze);
}

void AudioBridge::set_instrument_level(int role, float level) {
    ERR_FAIL_INDEX_MSG(role, chroma::kRoleCount, "El instrumento no existe.");
    audio_->set_instrument_level(chroma::role_layer(role).instrument, level);
}

void AudioBridge::set_role_cues(int role, bool enabled) {
    ERR_FAIL_INDEX_MSG(role, chroma::kRoleCount, "El instrumento no existe.");
    ERR_FAIL_COND_MSG(!audio_->set_cues(role, enabled), "Cola de audio llena: orden descartada.");
}

std::int64_t AudioBridge::get_variation_seed() const { return audio_->variation_seed(); }

void AudioBridge::set_variation_seed(std::int64_t seed) {
    ERR_FAIL_COND_MSG(!audio_->set_variation_seed(static_cast<std::uint32_t>(seed)), "Cola de audio llena: orden descartada.");
}

int AudioBridge::get_sound_version() const { return chroma::kSoundVersion; }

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

void AudioBridge::set_metering(bool on) { audio_->set_metering(on); }
void AudioBridge::set_buffer_tuning(bool on) { audio_->set_buffer_tuning(on); }

Dictionary AudioBridge::read_meter() {
    const chroma::AudioMeterReading reading = audio_->read_meter();
    const chroma::AudioDeviceInfo& info = audio_->info();
    Dictionary out;
    out["load"] = reading.load;
    out["worst"] = reading.worst;
    out["late"] = static_cast<std::int64_t>(reading.late);
    out["blocks"] = static_cast<std::int64_t>(reading.blocks);
    out["cuts"] = reading.cuts;
    out["latency_ms"] = reading.latency_ms;
    out["burst"] = reading.burst;
    out["buffer"] = reading.buffer;
    out["capacity"] = reading.capacity;
    out["low_latency"] = reading.low_latency;
    out["exclusive"] = reading.exclusive;
    out["mapped"] = reading.mapped;
    out["voices"] = audio_->feedback().active_voices.load(std::memory_order_relaxed);
    out["rate"] = info.sample_rate;
    out["device_rate"] = info.device_sample_rate;
    out["period"] = info.period_frames;
    out["periods"] = info.periods;
    out["backend"] = String::utf8(info.backend.c_str());
    return out;
}

const Dictionary& AudioBridge::keep_scene(const chroma::SceneSpec& spec, const chroma::Scene& scene) {
    Dictionary info;
    info["id"] = static_cast<int>(scenes_->size());
    info["name"] = String::utf8(spec.name.c_str());
    info["minor"] = spec.mode == chroma::Mode::AMinor;
    info["chords"] = static_cast<int>(spec.steps.size());
    info["bpm"] = scene.bpm;
    info["beats"] = chroma::piece_beats(scene); // Lo que dura la pieza, como al exportarla
    PackedInt32Array form;
    for (std::size_t i = 0; i < scene.harmony.order_size(); ++i) form.push_back(scene.harmony.span(i).section);
    info["form"] = form;
    if (chroma::has_written_parts(scene)) {
        PackedInt32Array written;
        for (int role = 0; role < chroma::kRoleCount; ++role) {
            if (scene.written[static_cast<std::size_t>(role)]) written.push_back(role);
        }
        info["written"] = written;
        info["opening"] = chroma::opening_beat(scene);
    }
    PackedInt32Array cued; // Los papeles que solo tocan en sus tramos
    for (int role = 0; role < chroma::kRoleCount; ++role) {
        if (scene.cues[static_cast<std::size_t>(role)].any()) cued.push_back(role);
    }
    if (!cued.is_empty()) info["cued"] = cued;
    const bool own = scenes_->size() < static_cast<std::size_t>(chroma::kOwnSceneCount);
    scenes_->push_back({scene, info, own ? String() : String::utf8(chroma::write_scene(spec).c_str()), list_notes(spec, scene)});
    return scenes_->back().info;
}

TypedArray<Dictionary> AudioBridge::get_scenes() const {
    TypedArray<Dictionary> list;
    for (const SceneEntry& entry : *scenes_) list.push_back(entry.info);
    return list;
}

Dictionary AudioBridge::load_scene(const String& text) {
    std::string error = "demasiadas escenas";
    if (scenes_->size() <= kIdMask) {
        const auto spec = chroma::parse_scene(text.utf8().get_data(), error);
        const auto scene = spec ? chroma::arrange_scene(*spec, error) : std::nullopt;
        if (scene) return keep_scene(*spec, *scene);
    }
    UtilityFunctions::print_verbose("AudioBridge: escena descartada, ", String::utf8(error.c_str()));
    return {};
}

String AudioBridge::get_scene_text(int id) const {
    ERR_FAIL_INDEX_V_MSG(id, static_cast<int>(scenes_->size()), String(), "La escena no existe.");
    return (*scenes_)[static_cast<std::size_t>(id)].text;
}

Array AudioBridge::get_scene_notes(int id) const {
    ERR_FAIL_INDEX_V_MSG(id, static_cast<int>(scenes_->size()), Array(), "La escena no existe.");
    return (*scenes_)[static_cast<std::size_t>(id)].notes;
}

bool AudioBridge::set_scene(int id) {
    ERR_FAIL_INDEX_V_MSG(id, static_cast<int>(scenes_->size()), false, "La escena no existe.");
    chroma::Scene& scene = (*scenes_)[static_cast<std::size_t>(id)].scene;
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

int AudioBridge::current_scene(double& scene_beat) const {
    const chroma::EngineFeedback& feedback = audio_->feedback();
    const std::uint32_t id = feedback.scene_tag.load(std::memory_order_acquire) & kIdMask; // Antes que el beat
    scene_beat = feedback.scene_beat.load(std::memory_order_relaxed);
    return static_cast<int>(id);
}

int AudioBridge::get_section() const {
    double scene_beat = 0.0;
    const int id = current_scene(scene_beat);
    return (*scenes_)[static_cast<std::size_t>(id)].scene.harmony.span_at(scene_beat).section;
}

Dictionary AudioBridge::get_section_place() const {
    double scene_beat = 0.0;
    const int id = current_scene(scene_beat);
    return make_place(scene_beat, id, &(*scenes_)[static_cast<std::size_t>(id)].scene);
}

bool AudioBridge::start_export(const String& path) {
    chroma::Score score = audio_->snapshot((*scenes_)[static_cast<std::size_t>(get_active_scene())].scene);
    if (score.layers.empty()) return false;
    return export_.start(std::move(score), to_path(path));
}

bool AudioBridge::start_score_export(const ScoreBridge* score, const String& path) {
    ERR_FAIL_NULL_V(score, false);
    if (score->score().layers.empty()) return false;
    return export_.start(score->score(), to_path(path));
}

void AudioBridge::cancel_export() { export_.cancel(); }

int AudioBridge::get_export_state() const { return static_cast<int>(export_.state()); }

float AudioBridge::get_export_progress() const { return export_.progress(); }

ScoreBridge* AudioBridge::new_score() const {
    ScoreBridge* const score = memnew(ScoreBridge);
    score->setup(scenes_, audio_->variation_seed());
    return score;
}

bool AudioBridge::open_replay(const ScoreBridge* score) {
    ERR_FAIL_NULL_V(score, false);
    const auto before = std::exchange(replay_, std::make_shared<chroma::ReplaySound>(score->score(), audio_->sample_rate(), score->get_duration()));
    audio_->open_replay(replay_);
    if (before) before->cancel();
    return true;
}

void AudioBridge::close_replay() {
    if (!replay_) return;
    audio_->close_replay();
    replay_->cancel();
    replay_.reset();
}

void AudioBridge::play_replay(bool playing) { audio_->play_replay(playing); }

void AudioBridge::seek_replay(double seconds) { audio_->seek_replay(seconds); }

double AudioBridge::get_replay_time() const { return audio_->replay_seconds(); }

double AudioBridge::get_replay_ready() const { return replay_ ? static_cast<double>(replay_->ready()) / replay_->sample_rate() : 0.0; }

PackedFloat32Array AudioBridge::get_replay_levels(double seconds) const {
    PackedFloat32Array out;
    out.resize(static_cast<std::int64_t>(chroma::kLayerCount));
    const auto step = static_cast<std::uint64_t>(std::max(seconds, 0.0) * chroma::ReplaySound::kStepsPerSecond + 1.0e-6);
    const chroma::ReplaySound::Levels levels = replay_ ? replay_->levels(step) : chroma::ReplaySound::Levels{};
    std::copy(levels.begin(), levels.end(), out.ptrw());
    return out;
}

bool AudioBridge::can_write_video() const { return chroma::can_write_video(); }

bool AudioBridge::start_video(const ScoreBridge* score, const String& path, int width, int height) {
    ERR_FAIL_NULL_V(score, false);
    if (width < 0 || height < 0) return false;
    return video_.start(score->score(), to_path(path), {static_cast<std::uint32_t>(width), static_cast<std::uint32_t>(height), chroma::ReplaySound::kStepsPerSecond});
}

bool AudioBridge::has_video_room() const { return video_.has_room(); }

bool AudioBridge::push_video_frame(const PackedByteArray& rgba) { return video_.push_frame(rgba.ptr(), static_cast<std::size_t>(rgba.size())); }

void AudioBridge::finish_video() { video_.finish(); }

void AudioBridge::cancel_video() { video_.cancel(); }

int AudioBridge::get_video_state() const { return static_cast<int>(video_.state()); }

float AudioBridge::get_video_progress() const { return video_.progress(); }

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
    ClassDB::bind_method(D_METHOD("add_stroke", "layer_id", "pattern_id", "pan", "muted"), &AudioBridge::add_stroke, DEFVAL(false));
    ClassDB::bind_method(D_METHOD("touch_layer", "layer_id"), &AudioBridge::touch_layer);
    ClassDB::bind_method(D_METHOD("set_layer_gesture", "layer_id", "register_shift", "gesture_density", "held", "cycle_beats", "tone", "voicing", "mirror_voice"),
                         &AudioBridge::set_layer_gesture, DEFVAL(false), DEFVAL(0.0f), DEFVAL(0), DEFVAL(0), DEFVAL(false));
    ClassDB::bind_method(D_METHOD("set_layer_mask", "layer_id", "mask"), &AudioBridge::set_layer_mask);
    ClassDB::bind_method(D_METHOD("set_layer_muted", "layer_id", "muted"), &AudioBridge::set_layer_muted);
    ClassDB::bind_method(D_METHOD("add_bow_layer", "layer_id", "role"), &AudioBridge::add_bow_layer);
    ClassDB::bind_method(D_METHOD("lower_bow", "slot", "layer_id", "tone", "height", "pressure", "pan"), &AudioBridge::lower_bow);
    ClassDB::bind_method(D_METHOD("move_bow", "height", "pressure", "pan"), &AudioBridge::move_bow);
    ClassDB::bind_method(D_METHOD("lift_bow"), &AudioBridge::lift_bow);
    ClassDB::bind_method(D_METHOD("set_bow", "slot", "layer_id", "section", "beat", "tone", "points", "mask", "muted"), &AudioBridge::set_bow, DEFVAL(std::int64_t{0xFFFFFFFF}), DEFVAL(false));
    ClassDB::bind_method(D_METHOD("set_bow_mask", "slot", "mask"), &AudioBridge::set_bow_mask);
    ClassDB::bind_method(D_METHOD("set_bow_muted", "slot", "muted"), &AudioBridge::set_bow_muted);
    ClassDB::bind_method(D_METHOD("clear_bow", "slot"), &AudioBridge::clear_bow);
    ClassDB::bind_method(D_METHOD("add_pluck_layer", "layer_id", "role"), &AudioBridge::add_pluck_layer);
    ClassDB::bind_method(D_METHOD("settle_pluck", "beat"), &AudioBridge::settle_pluck);
    ClassDB::bind_method(D_METHOD("list_plucks", "scene_id", "role", "section", "beat", "tone", "points", "mask", "start"), &AudioBridge::list_plucks, DEFVAL(std::int64_t{0xFFFFFFFF}), DEFVAL(-1.0));
    ClassDB::bind_method(D_METHOD("get_pluck_feel"), &AudioBridge::get_pluck_feel);
    ClassDB::bind_method(D_METHOD("set_pluck_feel", "feel"), &AudioBridge::set_pluck_feel);
    ClassDB::bind_method(D_METHOD("clear_strokes"), &AudioBridge::clear_strokes);
    ClassDB::bind_method(D_METHOD("set_layer_pan", "layer_id", "pan", "spread"), &AudioBridge::set_layer_pan, DEFVAL(0.0f));
    ClassDB::bind_method(D_METHOD("set_instrument_level", "role", "level"), &AudioBridge::set_instrument_level);
    ClassDB::bind_method(D_METHOD("set_role_cues", "role", "enabled"), &AudioBridge::set_role_cues);
    ClassDB::bind_method(D_METHOD("start_export", "path"), &AudioBridge::start_export);
    ClassDB::bind_method(D_METHOD("start_score_export", "score", "path"), &AudioBridge::start_score_export);
    ClassDB::bind_method(D_METHOD("cancel_export"), &AudioBridge::cancel_export);
    ClassDB::bind_method(D_METHOD("get_export_state"), &AudioBridge::get_export_state);
    ClassDB::bind_method(D_METHOD("get_export_progress"), &AudioBridge::get_export_progress);
    ClassDB::bind_method(D_METHOD("new_score"), &AudioBridge::new_score);
    ClassDB::bind_method(D_METHOD("open_replay", "score"), &AudioBridge::open_replay);
    ClassDB::bind_method(D_METHOD("close_replay"), &AudioBridge::close_replay);
    ClassDB::bind_method(D_METHOD("play_replay", "playing"), &AudioBridge::play_replay);
    ClassDB::bind_method(D_METHOD("seek_replay", "seconds"), &AudioBridge::seek_replay);
    ClassDB::bind_method(D_METHOD("get_replay_time"), &AudioBridge::get_replay_time);
    ClassDB::bind_method(D_METHOD("get_replay_ready"), &AudioBridge::get_replay_ready);
    ClassDB::bind_method(D_METHOD("get_replay_levels", "seconds"), &AudioBridge::get_replay_levels);
    ClassDB::bind_method(D_METHOD("can_write_video"), &AudioBridge::can_write_video);
    ClassDB::bind_method(D_METHOD("start_video", "score", "path", "width", "height"), &AudioBridge::start_video);
    ClassDB::bind_method(D_METHOD("has_video_room"), &AudioBridge::has_video_room);
    ClassDB::bind_method(D_METHOD("push_video_frame", "rgba"), &AudioBridge::push_video_frame);
    ClassDB::bind_method(D_METHOD("finish_video"), &AudioBridge::finish_video);
    ClassDB::bind_method(D_METHOD("cancel_video"), &AudioBridge::cancel_video);
    ClassDB::bind_method(D_METHOD("get_video_state"), &AudioBridge::get_video_state);
    ClassDB::bind_method(D_METHOD("get_video_progress"), &AudioBridge::get_video_progress);
    ClassDB::bind_method(D_METHOD("get_variation_seed"), &AudioBridge::get_variation_seed);
    ClassDB::bind_method(D_METHOD("set_variation_seed", "seed"), &AudioBridge::set_variation_seed);
    ClassDB::bind_method(D_METHOD("get_sound_version"), &AudioBridge::get_sound_version);
    ClassDB::bind_method(D_METHOD("get_clock_beat"), &AudioBridge::get_clock_beat);
    ClassDB::bind_method(D_METHOD("get_layer_levels"), &AudioBridge::get_layer_levels);
    ClassDB::bind_method(D_METHOD("set_metering", "on"), &AudioBridge::set_metering);
    ClassDB::bind_method(D_METHOD("read_meter"), &AudioBridge::read_meter);
    ClassDB::bind_method(D_METHOD("set_buffer_tuning", "on"), &AudioBridge::set_buffer_tuning);
    ClassDB::bind_method(D_METHOD("get_scenes"), &AudioBridge::get_scenes);
    ClassDB::bind_method(D_METHOD("load_scene", "text"), &AudioBridge::load_scene);
    ClassDB::bind_method(D_METHOD("get_scene_text", "id"), &AudioBridge::get_scene_text);
    ClassDB::bind_method(D_METHOD("get_scene_notes", "id"), &AudioBridge::get_scene_notes);
    ClassDB::bind_method(D_METHOD("set_scene", "id"), &AudioBridge::set_scene);
    ClassDB::bind_method(D_METHOD("get_active_scene"), &AudioBridge::get_active_scene);
    ClassDB::bind_method(D_METHOD("get_pending_scene"), &AudioBridge::get_pending_scene);
    ClassDB::bind_method(D_METHOD("get_section"), &AudioBridge::get_section);
    ClassDB::bind_method(D_METHOD("get_section_place"), &AudioBridge::get_section_place);
}
