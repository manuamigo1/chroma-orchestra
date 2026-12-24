#include "audio_bridge.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/error_macros.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include "chroma/demo_layers.h"
#include "chroma/role_layers.h"

using namespace godot;

AudioBridge::AudioBridge() : audio_(std::make_unique<chroma::AudioDevice>()) {}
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

void AudioBridge::clear_strokes() {
    ERR_FAIL_COND_MSG(!audio_->clear_strokes(), "Cola de audio llena: orden descartada.");
}

void AudioBridge::set_layer_pan(int layer_id, float pan) {
    chroma::LayerModulation* modulation = audio_->modulation(layer_id);
    ERR_FAIL_NULL_MSG(modulation, "La capa no existe.");
    modulation->pan.store(pan, std::memory_order_relaxed);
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

double AudioBridge::get_clock_beat() const {
    return audio_->feedback().beat_position.load(std::memory_order_relaxed);
}

void AudioBridge::_bind_methods() {
    ClassDB::bind_method(D_METHOD("start_audio"), &AudioBridge::start_audio);
    ClassDB::bind_method(D_METHOD("stop_audio"), &AudioBridge::stop_audio);
    ClassDB::bind_method(D_METHOD("set_playing", "playing"), &AudioBridge::set_playing);
    ClassDB::bind_method(D_METHOD("add_demo_stroke"), &AudioBridge::add_demo_stroke);
    ClassDB::bind_method(D_METHOD("remove_stroke", "layer_id"), &AudioBridge::remove_stroke);
    ClassDB::bind_method(
        D_METHOD("update_layer_modulation", "layer_id", "cutoff", "reverb_send", "expression",
                 "tremolo", "pitch_wobble"),
        &AudioBridge::update_layer_modulation, DEFVAL(0.0f), DEFVAL(0.0f));
    ClassDB::bind_method(D_METHOD("add_stroke", "layer_id", "pattern_id", "pan"),
                         &AudioBridge::add_stroke);
    ClassDB::bind_method(D_METHOD("touch_layer", "layer_id"), &AudioBridge::touch_layer);
    ClassDB::bind_method(D_METHOD("clear_strokes"), &AudioBridge::clear_strokes);
    ClassDB::bind_method(D_METHOD("set_layer_pan", "layer_id", "pan"), &AudioBridge::set_layer_pan);
    ClassDB::bind_method(D_METHOD("get_clock_beat"), &AudioBridge::get_clock_beat);
}
