#pragma once

#include <memory>

#include <godot_cpp/classes/node.hpp>

#include "chroma/audio_device.h"

// Puente entre Godot y el motor. Todos los métodos son del hilo principal.
class AudioBridge : public godot::Node {
    GDCLASS(AudioBridge, godot::Node)

public:
    AudioBridge();
    ~AudioBridge() override;

    bool start_audio();
    void stop_audio();
    void set_playing(bool playing);
    int add_demo_stroke(); // Devuelve el layer_id, o -1 si no hay sitio
    // `pattern_id` de 0 a 4 (stroke_patterns.h) y `pan` en [-1, 1].
    bool add_stroke(int layer_id, int pattern_id, float pan);
    void remove_stroke(int layer_id);
    void touch_layer(int layer_id); // Un trazo nuevo se ha unido a esa capa
    void clear_strokes();
    void set_layer_pan(int layer_id, float pan);
    void update_layer_modulation(int layer_id, float cutoff, float reverb_send, float expression,
                                 float tremolo, float pitch_wobble);
    double get_clock_beat() const;

protected:
    static void _bind_methods();

private:
    std::unique_ptr<chroma::AudioDevice> audio_;
};
