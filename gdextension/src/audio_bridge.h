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
    void remove_stroke(int layer_id);
    void update_layer_modulation(int layer_id, float cutoff, float reverb_send, float expression);
    double get_clock_beat() const;

protected:
    static void _bind_methods();

private:
    std::unique_ptr<chroma::AudioDevice> audio_;
};
