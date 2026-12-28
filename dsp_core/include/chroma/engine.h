#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <vector>

#include "chroma/arc.h"
#include "chroma/blown_voice.h"
#include "chroma/body_filter.h"
#include "chroma/bow.h"
#include "chroma/bow_voice.h"
#include "chroma/bowed_string_voice.h"
#include "chroma/breath.h"
#include "chroma/celesta_voice.h"
#include "chroma/clarinet_voice.h"
#include "chroma/harmony_engine.h"
#include "chroma/harp_voice.h"
#include "chroma/instrument_voice.h"
#include "chroma/layer_config.h"
#include "chroma/lfo.h"
#include "chroma/master_clock.h"
#include "chroma/midi_pattern.h"
#include "chroma/mod_delay.h"
#include "chroma/modulation.h"
#include "chroma/onset_grain.h"
#include "chroma/pluck.h"
#include "chroma/room.h"
#include "chroma/scene.h"
#include "chroma/send_fx.h"
#include "chroma/smoother.h"
#include "chroma/stage.h"
#include "chroma/svf.h"

namespace chroma {

// Motor completo e independiente del dispositivo de audio.
//
// Con el audio detenido: prepare(), harmony() y set_variation().
// Hilo de audio:         process() y, entre bloques, set_layer(), clear_layer(),
//                        touch_layer(), set_gesture(), set_phase_mask(), set_bpm(), set_scene() y los trazos de arco.
//                        También valen con el audio detenido. Al final de un render, let_ring().
// Desde cualquier hilo:  set_playing(), modulation(), instrument_level(), bow_hand(), feedback().
class Engine {
public:
    static constexpr std::size_t kMaxLayers = kLayerCount;
    static constexpr std::size_t kMaxVoices = 24;
    static constexpr double kMinBpm = 20.0, kMaxBpm = 300.0;
    // Cada cuántas muestras se recalculan los coeficientes del SVF y se mira dónde está el arco. Se cuenta
    // en muestras absolutas para no depender del tamaño de bloque.
    static constexpr std::uint32_t kControlInterval = 16;

    // Reserva toda la memoria y vuelve al beat 0.
    void prepare(double sample_rate = 48000.0, double bpm = 120.0);
    // En marcha, la capa entra con un fundido y a mitad de patrón: retoma las notas que
    // ya deberían estar sonando, sin esperar al siguiente evento. Si el sitio aún está
    // ocupado, espera a que la capa anterior termine de apagarse.
    bool set_layer(std::size_t index, const LayerConfig& config) noexcept;
    void clear_layer(std::size_t index) noexcept; // Con un fundido de salida
    // Respuesta inmediata a un trazo que se suma: si la capa descansaba, vuelve a sonar.
    void touch_layer(std::size_t index) noexcept;
    // Forma del trazo que abrió la capa (gesture.h), acotada a su instrumento. Un registro o
    // una velocidad nuevos entran en la siguiente corchea; la densidad, poco a poco, con las
    // notas que quedan por decidir. Sin variación no hace nada: se toca lo escrito.
    void set_gesture(std::size_t index, const LayerGesture& gesture) noexcept;
    // Qué tramos del ciclo de la capa suenan: 32, del bit 0 en adelante. El ciclo es el de su
    // motivo o, sin él, una vuelta de la progresión; también con una nota pedal. Con dos secciones
    // cuenta desde el principio de la que suena, y una vuelta es una sección. En un tramo
    // apagado no ataca nada, lo sostenido se suelta y lo pulsado muere solo; al salir, lo
    // sostenido vuelve en rampa con el acorde de ese instante. No mueve el reloj ni las
    // decisiones de la capa. Con 0 equivale a clear_layer().
    void set_phase_mask(std::size_t index, std::uint32_t mask) noexcept;
    // Apaga una capa entera, o la enciende, sin tocar su máscara ni liberar su sitio. Se cierra como en un tramo apagado; al
    // encenderla vuelve en rampa y, si descansaba, suena en el acto.
    void set_layer_muted(std::size_t index, bool muted) noexcept;
    // Respiración de las capas con papel (breath.h), activa por defecto. La misma semilla da
    // el mismo render; sin variación, cada parte se repite tal como está escrita.
    void set_variation(bool enabled, std::uint32_t seed = 1) noexcept;
    // Si un papel hace caso a sus tramos (RoleCues), como al empezar. Sin ellos improvisa siempre. Vale para todas sus capas
    // y dura hasta que se cambie, también con otra escena.
    void set_cues(int role, bool enabled) noexcept {
        if (role >= 0 && role < kRoleCount) heeds_cues_[static_cast<std::size_t>(role)] = enabled; // follow_mask() se entera antes de la próxima muestra
    }
    // Cambia el tempo sin saltar de beat; las notas ya iniciadas conservan su duración.
    bool set_bpm(double bpm) noexcept;
    // Cambia armonía, tempo y patrones a la vez, en la siguiente frontera de compás; en
    // pausa, en el acto, y si trae notas escritas el reloj salta a la primera. Si ya había una escena en espera, la sustituye.
    bool set_scene(const Scene& scene) noexcept;
    HarmonyEngine& harmony() noexcept { return harmony_; }

    // --- Trazos de arco (bow.h), en una capa con LayerConfig::bowed. Hay kMaxBowStrokes sitios, que elige quien llama. Quitar
    // la capa quita también los suyos.

    // Un gesto ya grabado, nuevo o en lugar del que hubiera. Si el reloj está a mitad del trazo, entra en rampa; si se acaba de
    // tocar en vivo en ese mismo sitio, calla la vuelta en la que se tocó, y solo esa. En pausa no hay nada que repetir: al dar a Play
    // suena desde donde esté el reloj, que en lo pintado ahí es su principio.
    bool set_bow(std::size_t slot, std::size_t layer, const BowStroke& stroke) noexcept;
    // Lo que la goma deja de él (BowStroke::phase_mask), sin cortar la nota ni empezarla de nuevo. Con 0, como clear_bow().
    bool set_bow_mask(std::size_t slot, std::uint32_t mask) noexcept;
    // Lo apaga, sin quitarlo de su sitio, o lo enciende. Apagado suelta la cuerda, o deja de pulsar: lo que resuena se apaga solo.
    // Si se enciende a mitad del trazo, entra en rampa; en una gota, con las cuerdas que falten.
    bool set_bow_muted(std::size_t slot, bool muted) noexcept;
    void clear_bow(std::size_t slot) noexcept; // Suelta la cuerda
    // El lápiz toca la cuerda y, hasta lift_bow(), manda bow_hand(). Solo hay una mano: si ya había un trazo en vivo, se levanta.
    // Suena también en pausa. Al levantarlo, el sitio queda en silencio hasta que llegue el gesto grabado con set_bow().
    // `at`, dónde se ha apoyado; sin él, donde diga bow_hand().
    bool lower_bow(std::size_t slot, std::size_t layer, Tone tone) noexcept { return lower_bow(slot, layer, tone, read_hand()); }
    bool lower_bow(std::size_t slot, std::size_t layer, Tone tone, const BowPoint& at) noexcept;
    void lift_bow() noexcept { lift_bow(hand_.peak.load(std::memory_order_relaxed)); }
    void lift_bow(float peak) noexcept; // Lo más que se ha apretado: solo importa en las gotas sueltas
    BowHand& bow_hand() noexcept { return hand_; }

    // --- Gotas sueltas (pluck.h): las mismas órdenes, en una capa de arpa o celesta (pluck_layer). El lápiz pulsa en lugar de
    // frotar, y levantarlo no corta la nota: se apaga sola, o cuando entra un acorde que no es el suyo. Lo grabado vuelve en
    // su beat; a mitad de un trazo solo suenan las cuerdas que falten por cruzar.

    void set_pluck_feel(const PluckFeel& feel) noexcept { feel_ = limit_feel(feel); } // Solo para ajustarlo

    void set_playing(bool playing) noexcept { playing_.store(playing, std::memory_order_relaxed); }
    // Nivel del instrumento en todas sus capas (modulation.h).
    std::atomic<float>& instrument_level(Instrument instrument) noexcept { return levels_[static_cast<std::size_t>(instrument)]; }
    LayerModulation& modulation(std::size_t layer) noexcept { return modulation_[layer]; }
    const EngineFeedback& feedback() const noexcept { return feedback_; }

    void process(float* interleaved_stereo, std::uint32_t frames) noexcept;

    // Para renderizar sin tiempo real: muestras que faltan para ese beat del reloj, al tempo actual.
    std::uint64_t samples_until(double beat) const noexcept;
    // Final de la pieza: el reloj se para y no ataca nada más. Lo sostenido se suelta; lo pulsado
    // y los buses se apagan solos. Hasta el siguiente prepare().
    void let_ring() noexcept { ringing_ = true; }

private:
    // Slots extra para que las voces robadas terminen su fundido de 5 ms. Uno por voz:
    // aunque las 12 capas ataquen a la vez, ninguna nota nueva se queda sin sitio.
    static constexpr std::size_t kFadeSlots = kMaxVoices;
    static_assert(kControlInterval <= BodyFilter::kMaxFrames);

    enum class LayerState : std::uint8_t { Off, On, FadingOut };
    // Cada lado de una capa abierta. Todo es lineal, así que dos cadenas iguales suenan como una;
    // la segunda solo trabaja mientras tenga algo que decir.
    struct Side {
        BodyFilter body;
        Svf filter;
        ModDelay wobble_line;
        OnePoleSmoother left, right;

        void clear() noexcept {
            body.clear();
            filter.reset();
            wobble_line.clear();
        }
    };
    struct Layer {
        LayerState state = LayerState::Off;
        LayerConfig config;
        LayerConfig pending; // Sustituta que espera al final del fundido
        bool has_pending = false;
        bool join = false;             // Debe retomar las notas ya empezadas
        bool muted = false;            // Callada: en un tramo apagado de su máscara o de su papel, o entera (LayerConfig::muted)
        bool wakes = false;            // La acaban de encender
        bool replaces = false;         // La próxima nota sustituye a las que aún suenan
        std::uint32_t fade_left = 0;   // Muestras que quedan de fundido
        std::uint32_t fade_length = 1;
        std::size_t next_event = 0;
        std::uint64_t loop = 0;
        std::uint64_t next_sample = 0;
        LayerBreath breath;            // Sustituye a next_event y loop si la capa respira
        float agitation = 0.0f;        // [0, 1]; cuánto la está moviendo el gesto
        float travel = 0.0f, last_expression = 0.0f, last_cutoff = 0.0f;
        float level = 0.0f;            // Pico de su salida, que decae solo
        std::array<Side, 2> sides;     // Cerrada, solo suena por la primera
        bool open = false;             // Reparte las notas entre las dos
        std::size_t next_side = 0;
        OnsetCrowd crowd;                   // Lo seguidas que van sus notas
        std::uint32_t tail = 0;        // Muestras que le quedan a la segunda tras su última nota
        bool has_body = false;
        std::array<Svf, 2> low_modes;           // Resonancias que la IR no resuelve
        std::array<float, 2> low_mode_gain{};   // 0 = sin modo
        std::array<Svf, 2> far_low_modes;       // Los del otro lado: solo en una capa de arco
        OnePoleSmoother stack;                  // Y cuánto cede cada trazo al apilarse con otros
        Lfo tremolo_lfo, wobble_lfo;
        OnePoleSmoother cutoff, send, expression, tremolo, wobble;
        SendSmoother water, echo, breeze;    // Envíos a los buses globales (send_fx.h)
        LevelSmoother gain;                  // El nivel de su instrumento
    };
    // Cada slot tiene ya creados los cinco instrumentos; `synth` apunta al que suena.
    struct Voice {
        BowedStringVoice viola;
        CelloVoice cello;
        HarpVoice harp;
        ClarinetVoice clarinet;
        CelestaVoice celesta;
        BowVoice bow;
        BlownVoice blown;
        IInstrumentVoice* synth = &viola;
        IHandVoice* hand = &bow; // El que sigue a un trazo de arco, mientras `stroke` diga cuál

        Voice() = default;
        Voice(const Voice&) = delete; // `synth` y `hand` apuntan al propio slot
        Voice& operator=(const Voice&) = delete;
        IInstrumentVoice& of(Instrument instrument) noexcept;
        std::size_t layer = 0;
        std::size_t side = 0;
        int midi = 0;
        bool mirror = false; // Es el reflejo de otra
        std::uint64_t order = 0;
        std::size_t stroke = kNoBow;                 // El trazo de arco que la mueve, mientras no se suelte
        int asked = 0;                               // La nota a la que apunta su altura
        std::uint32_t dwell = 0;                     // Pasos de control que le faltan para llegar a ella
        std::array<OnePoleSmoother, 2> toward_side;  // En una capa de arco, cada voz tiene su sitio
        bool plucked = false;                        // Es de una gota suelta
        float shine = 0.0f;                          // Y este es su timbre, que no depende de la capa
        double settled = 0.0;                        // Beat de la escena desde el que la apaga un acorde ajeno
        Tone tone = Tone::Natural;
    };

    // Un trazo de arco. Se toca una vez en cada vuelta de su ciclo (BowCycle): `pass` dice cuál fue la última.
    struct Bow {
        BowStroke stroke;
        bool used = false;   // Tiene un gesto grabado
        bool lifted = false; // Se acaba de tocar en vivo: esta vuelta ya ha sonado
        std::size_t layer = 0;
        std::uint64_t pass = kNoPass;
        double start = 0.0;       // Beat de la escena en el que empezó esa vuelta
        std::uint64_t next = 0;   // Muestra en la que hay que volver a mirarlo
        double touched = 0.0;     // Beat del reloj en el que se apoyó el lápiz
        double rate = 2.0;        // Beats por segundo al empezar la vuelta: si cambia el tempo a mitad, un barrido no se atropella
    };
    // El lápiz que pulsa cuerdas. Al levantarlo aún puede quedarle la nota del toque o un final de barrido.
    struct PluckingHand {
        PluckHand hand;
        bool active = false, struck = false, lifted = false;
        std::size_t layer = 0;
        Tone tone = Tone::Natural;
        BowPoint at;
        float peak = 0.0f;
        double beat = 0.0;       // De la escena, al apoyarlo
        std::uint32_t steps = 0; // De control, desde entonces: en pausa el reloj no avanza y ella sí
    };
    static constexpr std::size_t kNoBow = ~std::size_t{0};
    static constexpr std::uint64_t kNoPass = ~std::uint64_t{0};

    // Quién suena, para decidir quién deja sitio a una nota nueva.
    struct Census {
        int held = 0;                  // En la capa que pregunta
        std::size_t sounding = 0;
        Voice* oldest_in_layer = nullptr;
        Voice* victim = nullptr;       // La que cede si están las 24
        bool silenced = false;         // Y nadie nota que se vaya
    };

    // Una vuelta del patrón de una capa sin respiración. Con dos secciones, cada una es una vuelta.
    struct Turn {
        const MidiPattern& pattern;
        double start; // Beats desde el principio de la escena
    };

    float master_gain(float left, float right) noexcept;
    void read_modulation(std::size_t layer_index, bool snap) noexcept;
    void configure_body(Layer& layer) const noexcept;
    void start_layer(std::size_t index, const LayerConfig& config) noexcept;
    void finish_fade(std::size_t index) noexcept;
    void join_pattern(std::size_t layer_index, float ramp = 0.0f) noexcept;
    bool breathes(const Layer& layer) const noexcept;
    bool is_written(const Layer& layer) const noexcept { return has_scene_ && has_role(layer) && scene_.written[static_cast<std::size_t>(layer.config.role)]; }
    bool has_role(const Layer& layer) const noexcept { return layer.config.role >= 0 && layer.config.role < kRoleCount; }
    bool follows_sections(const Layer& layer) const noexcept { return harmony_.has_sections() && has_role(layer); }
    Turn turn_of(const Layer& layer, std::uint64_t loop) const noexcept;
    LayerBreath::Context breath_context(const Layer& layer) const noexcept;
    void measure_agitation(Layer& layer) const noexcept;
    void adopt_part(LayerConfig& config) const noexcept;
    void locate(Layer& layer) const noexcept;
    void schedule(Layer& layer) const noexcept;
    double bar_from_now() const noexcept;
    double scene_beat() const noexcept; // Beats desde que entró la escena
    void enter_scene(double bar) noexcept;
    void trigger_due_events(std::size_t layer_index) noexcept;
    void start_note(std::size_t layer_index, int midi, float velocity, std::uint64_t gate, float ramp = 0.0f) noexcept;
    Census census(std::size_t layer_index) noexcept;
    float touch_amount(std::size_t layer_index, bool counts) noexcept;
    bool is_bowed(std::size_t layer_index) const noexcept { return layers_[layer_index].state == LayerState::On && layers_[layer_index].config.bowed; }
    bool is_live(const Voice& voice) const noexcept { return voice.stroke != kNoBow && voice.stroke == live_; }
    std::uint64_t follow_bows(std::size_t layer_index) noexcept;
    void start_bow(std::size_t slot, std::size_t layer_index, const BowPoint& at, Tone tone, float ramp) noexcept;
    void steer(Voice& voice, const BowPoint& at, Tone tone, bool snap) noexcept;
    void steer_bows() noexcept;
    void release_bow(std::size_t slot) noexcept;
    void rewind_bows(std::size_t layer_index, bool replay) noexcept;
    PluckRun::Score run_score(const Bow& bow) const noexcept;
    void start_run(std::size_t slot, std::int64_t late) noexcept;
    void follow_runs() noexcept;
    void follow_hands() noexcept;
    void start_pluck(std::size_t layer_index, const Pluck& pluck, Tone tone, double beat) noexcept;
    void damp_plucks() noexcept;
    BowPoint read_hand() const noexcept;
    void start_mirror(std::size_t layer_index, const BreathNote& note) noexcept;
    std::uint64_t follow_mask(std::size_t layer_index) noexcept;
    bool in_cue(const Layer& layer, std::uint64_t& change) const noexcept;
    void skip_opening_silence() noexcept;
    void release_held(std::size_t layer_index) noexcept;
    void update_filter(Layer& layer) const noexcept;
    float arc_now() const noexcept;
    void render(float* out, std::uint32_t frames) noexcept;

    double sample_rate_ = 48000.0;
    MasterClock clock_;
    HarmonyEngine harmony_;
    Scene scene_, next_scene_;
    bool has_scene_ = false;      // Sin escena, cada capa toca el patrón con el que llegó
    bool has_next_scene_ = false;
    double origin_ = 0.0;         // Beat en el que empezó la escena: progresión y patrones cuentan desde él
    Room room_;
    StereoStage stage_;
    OnePoleSmoother arc_; // Intensidad del momento de la pieza (arc.h), en [0, 1]
    WaterBus water_; // Desemboca en la cola de la sala
    EchoBus echo_;
    BreezeBus breeze_;
    // Respuestas de caja adaptadas al sample_rate, por instrumento; vacía si no tiene.
    std::array<std::vector<float>, kInstrumentCount> body_irs_;
    std::array<Layer, kMaxLayers> layers_{};
    std::array<Voice, kMaxVoices + kFadeSlots> voices_{};
    std::array<Bow, kMaxBowStrokes> bows_{};
    std::array<std::uint64_t, kMaxLayers> bows_change_{}; // El menor de los Bow::next de cada capa: hasta entonces no hay que mirarlos
    std::array<PluckRun, kMaxBowStrokes> runs_{};         // Los de gotas sueltas que están sonando
    std::array<bool, kMaxBowStrokes> running_{};          // Cuáles, sin recorrerlos
    std::array<PluckingHand, 2> hands_{};                 // La del lápiz y la que acaba de levantarse
    PluckFeel feel_;
    BowHand hand_;
    std::size_t live_ = kNoBow;    // El trazo que se está dibujando
    std::size_t live_layer_ = 0;
    Tone live_tone_ = Tone::Natural;
    bool live_waits_ = false;      // Aún no ha sonado
    std::uint64_t note_counter_ = 0;
    OnsetCrowd crowd_; // Entre todas las capas
    std::uint32_t mirror_counter_ = 0; // Aparte: un reflejo no cambia el azar de las demás notas
    bool variation_ = true;
    std::array<bool, kRoleCount> heeds_cues_{true, true, true, true, true};
    std::uint32_t seed_ = 1;
    std::uint32_t births_ = 0;    // Capas creadas: cada una tiene su propia semilla
    float travel_decay_ = 1.0f, agitation_decay_ = 1.0f;
    float level_decay_ = 1.0f;    // Por muestra
    std::uint32_t control_phase_ = 0;
    std::uint32_t fade_in_samples_ = 1, fade_out_samples_ = 1, side_tail_samples_ = 1, bow_tail_samples_ = 1;
    std::uint32_t bow_dwell_ = 0;  // Pasos de control
    float wobble_range_ = 0.0f; // Muestras
    bool was_playing_ = false;
    bool ringing_ = false; // let_ring()
    float limiter_level_ = 0.0f, limiter_attack_ = 1.0f, limiter_release_ = 1.0f;
    float limiter_gain_ = 1.0f, limiter_smoothing_ = 1.0f;

    std::atomic<bool> playing_{false};
    std::array<LayerModulation, kMaxLayers> modulation_{};
    std::array<std::atomic<float>, kInstrumentCount> levels_{1.0f, 1.0f, 1.0f, 1.0f, 1.0f};
    EngineFeedback feedback_;
};

} // namespace chroma
