#pragma once

#include <memory>
#include <vector>

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

#include "chroma/score_recorder.h"

struct SceneEntry {
    chroma::Scene scene;
    godot::Dictionary info;
    godot::String text; // Para guardarla con una obra (chroma::write_scene); vacío en las propias
    godot::Array notes; // Solo en una pieza: AudioBridge::get_scene_notes()
};

// Un puente que no suena: responde a la obra (painting.gd) como AudioBridge, pero apunta en una partitura lo que le
// pide. El tiempo lo mueve quien repite la grabación, a paso fijo. Después sabe por dónde va la pieza en cada instante.
class ScoreBridge : public godot::Node {
    GDCLASS(ScoreBridge, godot::Node)

public:
    void setup(std::shared_ptr<const std::vector<SceneEntry>> scenes, std::uint32_t seed); // Lo llama AudioBridge::new_score

    bool set_scene(int id);
    bool add_stroke(int layer_id, int pattern_id, float pan, bool muted);
    void remove_stroke(int layer_id);
    void touch_layer(int layer_id);
    void set_layer_gesture(int layer_id, int register_shift, float gesture_density, bool held, float cycle_beats, int tone, int voicing, bool mirror_voice);
    void set_layer_mask(int layer_id, std::int64_t mask);
    void set_layer_muted(int layer_id, bool muted);
    // Trazos de arco. Lo que se frota a mano se escribe entero cuando llega su gesto con set_bow(), desde el instante en el que
    // se apoyó; por eso la mano no dice nada aquí. Un trazo que se descarta no se oye.
    bool add_bow_layer(int layer_id, int role);
    bool add_pluck_layer(int layer_id, int role); // De gotas sueltas, con las mismas órdenes
    void lower_bow(int slot, int layer_id, int tone, float height, float pressure, float pan);
    void move_bow(float, float, float) {}
    void lift_bow() {}
    bool set_bow(int slot, int layer_id, int section, double beat, int tone, const godot::PackedFloat32Array& points, std::int64_t mask, bool muted);
    void set_bow_mask(int slot, std::int64_t mask);
    void set_bow_muted(int slot, bool muted);
    void clear_bow(int slot);
    void set_layer_pan(int layer_id, float pan, float spread);
    void update_layer_modulation(int layer_id, float cutoff, float reverb_send, float expression, float tremolo, float pitch_wobble);
    void set_layer_sends(int layer_id, float water, float echo, float breeze);
    void set_instrument_level(int role, float level);
    void set_role_cues(int role, bool enabled); // Con false, el instrumento no espera a sus tramos (`play`)
    double get_clock_beat() const { return recorder_->beat(); }
    int get_section() const { return recorder_->section_at(recorder_->seconds()); }
    godot::Dictionary get_section_place() const { return section_place_at(recorder_->seconds()); }
    godot::PackedFloat32Array get_layer_levels() const; // Ceros: aún no suena nada

    void advance(double seconds);
    void finish(double beats); // La pieza dura esto, sin contar la cola

    // El mapa de la pieza, en segundos desde el principio.
    double get_duration() const { return recorder_->duration(); } // Con la cola
    double beat_at(double seconds) const { return recorder_->beat_at(seconds); }
    double time_at(double beat) const { return recorder_->seconds_at(beat); }
    int section_at(double seconds) const { return recorder_->section_at(seconds); }
    godot::Dictionary section_place_at(double seconds) const; // Como AudioBridge::get_section_place()

    const chroma::Score& score() const { return recorder_->score(); }

protected:
    static void _bind_methods();

private:
    std::unique_ptr<chroma::ScoreRecorder> recorder_ = std::make_unique<chroma::ScoreRecorder>(); // Sus atómicos no se copian
    std::shared_ptr<const std::vector<SceneEntry>> scenes_;
};
