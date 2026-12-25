#pragma once

#include <cstdint>
#include <memory>
#include <vector>

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/typed_array.hpp>

#include "chroma/audio_device.h"
#include "chroma/mix_export.h"

// Puente entre Godot y el motor. Todos los métodos son del hilo principal.
class AudioBridge : public godot::Node {
    GDCLASS(AudioBridge, godot::Node)

public:
    AudioBridge();
    ~AudioBridge() override;

    bool start_audio();
    void stop_audio();
    void set_playing(bool playing);
    void set_muted(bool muted); // Sin sonido, pero todo lo demás sigue
    int add_demo_stroke(); // Devuelve el layer_id, o -1 si no hay sitio
    // `pattern_id` de 0 a 4 (stroke_patterns.h) y `pan` en [-1, 1].
    bool add_stroke(int layer_id, int pattern_id, float pan);
    void remove_stroke(int layer_id);
    void touch_layer(int layer_id); // Un trazo nuevo se ha unido a esa capa
    // Lo que dicen la forma y el color del trazo (gesture.h). Cada instrumento acepta lo suyo:
    //   register_shift  peldaños de la escala, en [-7, 7]
    //   gesture_density en [0, 1]
    //   held            una sola nota pedal, quieta cuatro vueltas o mientras no cambie la sección
    //   cycle_beats     lo que dura su motivo: 1, 2, 4 u 8; 0 = la frase completa
    //   tone            0 el del instrumento, 1 tierras, 2 cuerpo, 3 luces
    //   voicing         0 lo escrito, 1 la nota más aguda, 2 el acorde completo, 3 la fundamental
    //   mirror_voice    una voz más, que refleja a la capa (mirror_voice.h); solo entra si sobra sitio
    void set_layer_gesture(int layer_id, int register_shift, float gesture_density, bool held, float cycle_beats, int tone, int voicing, bool mirror_voice);
    // Los 32 tramos del ciclo de la capa que siguen sonando, uno por bit; con 0 queda libre.
    void set_layer_mask(int layer_id, std::int64_t mask);
    void clear_strokes();
    // `spread`, en [0, 1], abre la capa alrededor de `pan`: sus notas se reparten a los dos lados.
    void set_layer_pan(int layer_id, float pan, float spread);
    void update_layer_modulation(int layer_id, float cutoff, float reverb_send, float expression,
                                 float tremolo, float pitch_wobble);
    // Cuánto de cada matiz lleva pintado la capa, en [0, 1] (send_fx.h). Una capa nueva empieza sin ninguno.
    void set_layer_sends(int layer_id, float water, float echo, float breeze);
    // Nivel de un instrumento, por su papel (de 0 a 4), en [0, 1.35]; 1 = el natural. A 0 tampoco
    // llega nada suyo a la sala ni a los matices.
    void set_instrument_level(int role, float level);
    double get_clock_beat() const;
    // Lo que está sonando cada capa, en [0, 1]; 0 si calla. El índice es el layer_id.
    godot::PackedFloat32Array get_layer_levels() const;

    // Escenas: `id` de 0 a 4 son las propias (own_scenes.h); load_scene añade las demás.
    // Cada una es {id, name, minor, chords, form}: `form` son sus secciones en el orden en que suenan,
    // 0 = A y 1 = B; [0] si es un bucle. `chords`, los acordes de la A.
    godot::TypedArray<godot::Dictionary> get_scenes() const;
    // Contenido de un .chroma-scene. Vacío si no se puede tocar; el motivo sale con --verbose.
    godot::Dictionary load_scene(const godot::String& text);
    // Entra en la siguiente frontera de compás; en pausa, en el acto.
    bool set_scene(int id);
    int get_active_scene() const;  // La que suena
    int get_pending_scene() const; // La que espera al compás, o -1
    int get_section() const; // La sección que suena de la escena activa: 0 = A, 1 = B

    // Exporta a un .wav lo que hay en el lienzo: la escena activa entera, desde su principio, con las
    // capas y los niveles de este momento. Va en segundo plano y no toca el audio en vivo; el altavoz en
    // silencio no cuenta. Falla sin capas o con otra exportación en curso.
    bool start_export(const godot::String& path);
    void cancel_export(); // No deja nada escrito. También ocurre solo al liberar el puente
    int get_export_state() const; // 0 ninguna, 1 en curso, 2 terminada, 3 fallida
    float get_export_progress() const; // [0, 1]

protected:
    static void _bind_methods();

private:
    struct SceneEntry {
        chroma::Scene scene;
        godot::Dictionary info;
    };
    const godot::Dictionary& keep_scene(const chroma::SceneSpec& spec, const chroma::Scene& scene);

    std::unique_ptr<chroma::AudioDevice> audio_;
    chroma::MixExport export_; // Al destruirse para su hilo y borra lo que lleve a medias
    std::vector<SceneEntry> scenes_; // El índice es el id
    // Scene::tag de la última petición: el id y un contador, para distinguir dos peticiones
    // de la misma escena. 0 es Brasas, con la que arranca el motor.
    std::uint32_t requested_tag_ = 0;
};
