#pragma once

#include <cstdint>
#include <memory>
#include <vector>

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/typed_array.hpp>

#include "chroma/audio_device.h"
#include "chroma/mix_export.h"
#include "chroma/replay_sound.h"
#include "chroma/video_export.h"
#include "score_bridge.h"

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
    // `pattern_id` de 0 a 4 (stroke_patterns.h) y `pan` en [-1, 1]. Con `muted` nace apagada.
    bool add_stroke(int layer_id, int pattern_id, float pan, bool muted);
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
    // Apaga la capa entera, o la enciende, sin liberarla ni tocar su máscara. Los arcos y las gotas, de uno en uno: set_bow_muted().
    void set_layer_muted(int layer_id, bool muted);
    // Trazos de arco (chroma/bow.h): el lápiz frota la cuerda, o sopla el clarinete, y el gesto vuelve cada 1, 2 o 4 compases. Todos los de un papel comparten una
    // capa, que se añade con add_bow_layer(); cello (0), viola (1) y clarinete (3). `slot`, de 0 a 127, lo elige quien llama.
    //   height    0 la nota más grave, 1 la más aguda; `pressure`, en [0, 1]; `pan`, en [-1, 1]
    //   tone      como en set_layer_gesture(); es de todo el trazo
    //   section, beat  dónde se apoyó, como los da get_section_place()
    //   points    los de BowTake.finish()
    //   mask      los 32 tramos de su duración que siguen pintados; con 0 queda libre
    //   muted     apagado: calla y conserva su sitio
    bool add_bow_layer(int layer_id, int role);
    void lower_bow(int slot, int layer_id, int tone, float height, float pressure, float pan);
    void move_bow(float height, float pressure, float pan); // Hasta lift_bow(). No pasa por la cola
    void lift_bow();
    bool set_bow(int slot, int layer_id, int section, double beat, int tone, const godot::PackedFloat32Array& points, std::int64_t mask, bool muted);
    void set_bow_mask(int slot, std::int64_t mask); // Sin cortar la nota que suena
    void set_bow_muted(int slot, bool muted);
    void clear_bow(int slot);
    // Gotas sueltas (chroma/pluck.h): el lápiz pulsa las cuerdas del arpa o de la celesta. En su capa valen las mismas órdenes
    // de los trazos de arco y los mismos sitios. Un toque es un gesto de un solo punto.
    bool add_pluck_layer(int layer_id, int role);
    // Dónde se queda un gesto tocado en ese beat de su sección con la música en marcha; en pausa se queda donde está.
    double settle_pluck(double beat) const;
    // Lo que suena con ese gesto, para dibujarlo: 4 números por nota (make_plucks, en layer_orders.h). `start`, el beat de la escena en
    // el que empieza la vuelta que se pregunta; negativo, la primera.
    godot::PackedFloat32Array list_plucks(int scene_id, int role, int section, double beat, int tone, const godot::PackedFloat32Array& points, std::int64_t mask, double start) const;
    // El tacto: {wait, gap, late, rebound, curve, pulse}, como en PluckFeel. Cambiarlo es solo para ajustarlo con el lápiz: ni
    // la partitura ni lo que se exporta lo siguen.
    godot::Dictionary get_pluck_feel() const;
    void set_pluck_feel(const godot::Dictionary& feel); // Lo que falte se queda como estaba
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
    void set_role_cues(int role, bool enabled); // Con false, el instrumento no espera a sus tramos (`play`)
    double get_clock_beat() const;
    std::int64_t get_variation_seed() const; // La de la respiracion: la misma da siempre la misma musica
    void set_variation_seed(std::int64_t seed); // Sin capas: las que haya vuelven a empezar
    int get_sound_version() const; // Cómo suena este motor (chroma/version.h)
    // Lo que está sonando cada capa, en [0, 1]; 0 si calla. El índice es el layer_id.
    godot::PackedFloat32Array get_layer_levels() const;
    // Lo que cuesta el audio en esta máquina, para la prueba en la tablet: {load, worst, late, blocks, cuts, latency_ms} desde
    // la lectura anterior y {burst, buffer, capacity, low_latency, exclusive, mapped} de su búfer (audio_meter.h), más {voices,
    // rate, device_rate, period, periods, backend}.
    void set_metering(bool on);
    godot::Dictionary read_meter();
    void set_buffer_tuning(bool on); // En Android; a false, el búfer que da el sistema, para comparar

    // Escenas: `id` de 0 a 4 son las propias (own_scenes.h); load_scene añade las demás.
    // Cada una es {id, name, minor, chords, form}: `form` son sus secciones en el orden en que suenan,
    // 0 = A y 1 = B; [0] si es un bucle. `chords`, los acordes de la A. Una pieza (.chroma-piece) lleva además `written`, los
    // papeles que tocan una partitura, y `opening`, el beat de la primera nota: en pausa, el reloj salta hasta él al entrar.
    godot::TypedArray<godot::Dictionary> get_scenes() const;
    // Contenido de un .chroma-scene. Vacío si no se puede tocar; el motivo sale con --verbose.
    godot::Dictionary load_scene(const godot::String& text);
    // La música de una escena, en el mismo formato pero sin su nombre: load_scene la vuelve a dar. Vacío en las propias,
    // que siempre están y se reconocen por su id.
    godot::String get_scene_text(int id) const;
    // Las notas de una pieza, en orden y con cada sección tantas veces como suena; vacío si no tiene. Cada una es
    // {role, beat, beats, midi, velocity, root, in_chord}: el beat, de la pieza entera; `velocity`, de 1 a 127; `root`, la
    // fundamental de su acorde (0 = Do), e `in_chord`, si es una nota suya. Es de solo lectura.
    godot::Array get_scene_notes(int id) const;
    // Entra en la siguiente frontera de compás; en pausa, en el acto.
    bool set_scene(int id);
    int get_active_scene() const;  // La que suena
    int get_pending_scene() const; // La que espera al compás, o -1
    int get_section() const; // La sección que suena de la escena activa: 0 = A, 1 = B
    // {section, beat, piece, scene, bpm}: la sección, los beats desde que empezó por primera vez, el sitio en la pieza y qué escena
    // es (make_place, en layer_orders.h). Todo a la vez, para que no lo separe un cambio.
    godot::Dictionary get_section_place() const;

    // Exporta a un .wav lo que hay en el lienzo: la escena activa entera, desde su principio, con las
    // capas y los niveles de este momento. Va en segundo plano y no toca el audio en vivo; el altavoz en
    // silencio no cuenta. Falla sin capas o con otra exportación en curso.
    bool start_export(const godot::String& path);
    // Lo mismo con una partitura escrita paso a paso, como la de la repetición: se oye entrar cada capa.
    bool start_score_export(const ScoreBridge* score, const godot::String& path);
    void cancel_export(); // No deja nada escrito. También ocurre solo al liberar el puente
    int get_export_state() const; // 0 ninguna, 1 en curso, 2 terminada, 3 fallida
    float get_export_progress() const; // [0, 1]

    // Repetición: una partitura escrita paso a paso se toca en memoria y se oye en lugar del motor en vivo, que se
    // queda congelado hasta close_replay(). Los tiempos van en segundos desde el principio de la pieza.
    ScoreBridge* new_score() const; // Vacía, con estas escenas y la misma semilla. La libera quien la pide
    bool open_replay(const ScoreBridge* score); // En pausa y al principio. Con otra abierta, la sustituye
    void close_replay();
    void play_replay(bool playing);
    void seek_replay(double seconds);
    double get_replay_time() const;
    double get_replay_ready() const; // Hasta dónde está ya tocada
    godot::PackedFloat32Array get_replay_levels(double seconds) const; // Como get_layer_levels(), en ese momento

    // Vídeo .mp4 a 30 fotogramas por segundo, con el sonido de esa partitura; ni el altavoz en silencio ni la
    // repetición cuentan. Los fotogramas se dan en orden, y cuando no caben hay que esperar: no se pierde ninguno.
    bool can_write_video() const; // false si a este Windows le falta Media Foundation: lo demás funciona igual
    bool start_video(const ScoreBridge* score, const godot::String& path, int width, int height); // Medidas pares
    bool has_video_room() const;
    bool push_video_frame(const godot::PackedByteArray& rgba); // sRGB, la fila de arriba primero
    void finish_video(); // No hay más; el archivo aún tarda un poco en cerrarse
    void cancel_video(); // No deja nada escrito. También ocurre solo al liberar el puente
    int get_video_state() const; // Como get_export_state()
    float get_video_progress() const; // [0, 1]

protected:
    static void _bind_methods();

private:
    int current_scene(double& scene_beat) const; // La que suena, y los beats que lleva
    const godot::Dictionary& keep_scene(const chroma::SceneSpec& spec, const chroma::Scene& scene);

    std::unique_ptr<chroma::AudioDevice> audio_;
    chroma::PluckFeel feel_;
    chroma::MixExport export_; // Al destruirse para su hilo y borra lo que lleve a medias
    std::shared_ptr<chroma::ReplaySound> replay_;
    chroma::VideoExport video_; // Igual que export_
    std::shared_ptr<std::vector<SceneEntry>> scenes_ = std::make_shared<std::vector<SceneEntry>>(); // El índice es el id
    // Scene::tag de la última petición: el id y un contador, para distinguir dos peticiones
    // de la misma escena. 0 es Brasas, con la que arranca el motor.
    std::uint32_t requested_tag_ = 0;
};
