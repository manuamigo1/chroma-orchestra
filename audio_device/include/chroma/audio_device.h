#pragma once

#include <cstdint>
#include <memory>
#include <string>

#include "chroma/audio_meter.h"
#include "chroma/engine.h"
#include "chroma/offline_render.h"
#include "chroma/replay_sound.h"

namespace chroma {

enum class AudioBackend : std::uint8_t {
    System, // El del sistema operativo (WASAPI en Windows)
    Null,   // Sin hardware: para tests
};

struct AudioDeviceInfo {
    std::string name;
    std::string backend;
    std::uint32_t sample_rate = 0;        // El del motor
    std::uint32_t device_sample_rate = 0; // Si difiere, miniaudio remuestrea
    std::uint32_t period_frames = 0;      // En muestras de device_sample_rate
    std::uint32_t periods = 0;
};

// Conecta Engine con la salida de audio. Un único hilo de control (el principal de
// Godot) llama a todo menos a render(), que es del hilo de audio.
//
// Los eventos discretos viajan por una cola SPSC y se aplican al empezar el
// siguiente bloque; con el dispositivo cerrado se aplican en el acto.
class AudioDevice {
public:
    AudioDevice();
    ~AudioDevice();
    AudioDevice(const AudioDevice&) = delete;
    AudioDevice& operator=(const AudioDevice&) = delete;

    // Respiración de las capas (breath.h), activa y con una semilla distinta en cada
    // AudioDevice. Solo con el dispositivo cerrado; fija la semilla o la desactiva.
    bool set_variation(bool enabled, std::uint32_t seed);
    std::uint32_t variation_seed() const;
    // Lo mismo en marcha, para seguir una obra guardada con su semilla: va por la cola. Antes de añadir sus capas.
    bool set_variation_seed(std::uint32_t seed);

    // Abre el dispositivo y pone el reloj en el beat 0. Los trazos se conservan.
    bool start(AudioBackend backend = AudioBackend::System);
    // Funde a silencio, cierra el dispositivo y deja el transporte en Stop.
    void stop();
    bool is_running() const;
    const AudioDeviceInfo& info() const;
    const std::string& last_error() const;

    // Eventos discretos. Fallan sin efecto si los datos no son válidos o la cola está llena.
    bool set_playing(bool playing);
    bool set_bpm(double bpm);
    // Calla la salida con una rampa; el reloj, las capas y sus niveles siguen. No pasa por la
    // cola: solo importa el último valor.
    void set_muted(bool muted);
    // Armonía, tempo y patrones nuevos en la siguiente frontera de compás; en pausa, en
    // el acto. Los trazos siguen vivos.
    bool set_scene(const Scene& scene);
    // La capa empieza con la modulación por defecto y el paneo indicado. Falla si está
    // ocupada; una recién borrada ya se puede reutilizar aunque aún se esté apagando.
    bool add_stroke(int layer, const LayerConfig& config, float pan = 0.0f);
    // Igual, en la primera capa libre. Devuelve la asignada, o -1 si no hay sitio.
    int add_stroke(const LayerConfig& config);
    bool remove_stroke(int layer);
    // Otro trazo se suma a la capa: si descansaba, vuelve a sonar en el acto.
    bool touch_layer(int layer);
    // Lo que marcan la forma y el color del trazo (gesture.h). El motor lo acota a lo que
    // admite cada instrumento.
    bool set_layer_gesture(int layer, const LayerGesture& gesture);
    // Los 32 tramos del ciclo de la capa que siguen sonando (Engine::set_phase_mask). Con 0 no
    // queda nada: equivale a remove_stroke() y la capa queda libre.
    bool set_layer_mask(int layer, std::uint32_t mask);
    // La apaga entera, o la enciende, sin liberarla (Engine::set_layer_muted). La que deba nacer apagada lo lleva en su LayerConfig.
    bool set_layer_muted(int layer, bool muted);
    bool clear_strokes();
    // Si un papel hace caso a los tramos de la escena (Engine::set_cues). Antes de añadir la capa que deba nacer sonando.
    bool set_cues(int role, bool enabled);

    // Trazos de arco (bow.h), en una capa añadida con bow_layer(). Hay kMaxBowStrokes sitios, que elige quien llama; quitar la
    // capa los libera todos. Lo que hace cada uno está en Engine. En una capa de pluck_layer() son gotas sueltas (pluck.h).
    bool lower_bow(int slot, int layer, Tone tone, float height, float pressure, float pan);
    void move_bow(float height, float pressure, float pan); // Por atomics: solo importa el último valor
    bool lift_bow();
    bool set_bow(int slot, int layer, const BowStroke& stroke); // El gesto ya medido (bow_take.h)
    bool set_bow_mask(int slot, std::uint32_t mask); // Con 0, como clear_bow()
    bool set_bow_muted(int slot, bool muted); // Lo apaga sin quitarlo; el que nazca apagado lo lleva en su BowStroke
    bool clear_bow(int slot);
    bool set_pluck_feel(const PluckFeel& feel); // El tacto de las gotas sueltas, solo para ajustarlo. No sale en la foto

    // Parámetros continuos y canal de vuelta: atomics, nunca la cola.
    LayerModulation* modulation(int layer); // nullptr si la capa no existe
    void set_instrument_level(Instrument instrument, float level); // [0, kMaxLevel]; 1 = natural
    const EngineFeedback& feedback() const;

    // Lo que cuesta el audio, para probarlo en otras máquinas. Apagado no hace nada; encendido, solo mira el reloj en cada bloque.
    void set_metering(bool on);
    AudioMeterReading read_meter(); // Desde la lectura anterior
    // En Android, el búfer de salida se ajusta solo a lo que cuesta el audio (buffer_tuner.h). A false, el del sistema, para comparar.
    void set_buffer_tuning(bool on);

    // Foto fija de lo que hay ahora, para exportarla: `scene` entera desde su principio, con las capas, sus
    // gestos, su máscara, sus trazos de arco, su modulación y los niveles. set_muted() no cuenta. No molesta al hilo de audio: sale
    // de lo que este objeto ya le ha enviado.
    Score snapshot(const Scene& scene) const;

    // Repetición: en lugar del motor se oye `sound`, desde el principio y en pausa hasta play_replay(). El motor se
    // queda congelado en la muestra en la que estaba, y ahí sigue al cerrarla. Todos los saltos llevan un fundido
    // cruzado de kReplayFadeSeconds. set_muted() también la calla. Sin dispositivo abierto no avanza.
    static constexpr double kReplayFadeSeconds = 0.008;
    void open_replay(std::shared_ptr<const ReplaySound> sound); // Con otra abierta, la sustituye sin que se oiga el motor
    void close_replay(); // Espera a que el hilo de audio la suelte: un par de bloques
    bool in_replay() const;
    void play_replay(bool playing);
    void seek_replay(double seconds);
    double replay_seconds() const; // Por dónde va o, si acaba de saltar, adónde

    // Cuerpo del callback de audio. Público para probarlo sin dispositivo.
    void render(float* interleaved_stereo, std::uint32_t frames) noexcept;

    std::uint32_t sample_rate() const; // La del motor, también con el dispositivo cerrado

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace chroma
