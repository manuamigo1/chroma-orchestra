#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

#include "chroma/harmony_engine.h"
#include "chroma/layer_config.h"

namespace chroma {

// Nota ya decidida. Lleva la altura real porque solo vale para su ventana, que se escribe
// con la armonía vigente; los patrones siguen siendo relativos.
struct BreathNote {
    double start = 0.0, duration = 0.0; // Beats desde el principio de la escena
    int midi = 60;
    float velocity = 0.5f;
    float ramp = 0.0f; // Segundos de entrada suave al salir de un hueco; 0 = su ataque

    double end() const noexcept { return start + duration; }
};

// Respiración de una capa: convierte su parte, que es un bucle, en una interpretación que
// no se repite. Decide las notas por ventanas consecutivas:
//   cello y viola   un compás: lo escrito, con dinámica y pequeños respiros
//   arpa            un compás: corcheas que callan y dibujos que se alternan
//   clarinete       una frase de 2 a 4 compases; después, otros 2 a 4 de silencio
//   celesta         un pulso: suena o no
//
// El gesto del trazo (gesture.h) lo cambia de varias maneras:
//   registro    sube o baja las notas por la escalera de cada acorde
//   velocidad   estira o encoge las figuras; la armonía sigue a su paso, así que una nota
//               larga solo cruza un cambio de acorde si también pertenece al siguiente
//   densidad    cuántas de las notas posibles suenan, y cuántas se subdividen
//   motivo      con `cycle_beats`, una figura corta que se repite y se adapta a cada acorde
//   color       qué notas del acorde se prefieren
//   voces       cuántas notas del acorde lleva la viola
// Y una nota pedal (`held`) lo sustituye todo por una sola nota durante kHeldCycles vueltas.
//
// Si la escena tiene dos secciones, los motivos vuelven a empezar con cada una, el clarinete
// cierra su frase antes de que entre la otra y la nota pedal cambia cuando cambia la sección.
//
// Sin memoria dinámica: vale en el hilo de audio. Cada decisión sale de la semilla, la
// vuelta y la nota; nunca del tamaño de bloque ni de cuántas veces se haya llamado.
class LayerBreath {
public:
    static constexpr std::size_t kMaxNotes = 96;
    static constexpr int kHeldCycles = 4; // Vueltas de la progresión que dura una nota pedal

    struct Context {
        const LayerConfig& part;
        const HarmonyEngine& harmony;
        double beats_per_second = 2.0;
        int chord_voices = 4; // Las de un acorde completo: menos si hay varios a la vez
        const MidiPattern* part_b = nullptr; // La parte en la sección B, si la hay

        const MidiPattern& pattern_in(int section) const noexcept { return section == 1 && part_b ? *part_b : part.pattern; }
    };

    void reset(std::uint32_t seed) noexcept;

    // Empieza a tocar en `beat`, siempre en fase activa. Con `at_once` se oye desde ese
    // mismo instante; sin él, entra como está escrito (principio de una escena).
    void begin(const Context& context, double beat, bool at_once) noexcept;
    // El usuario ha tocado la capa: si descansaba, vuelve ahora mismo.
    void touch(const Context& context, double beat) noexcept;
    // Escribe la ventana siguiente. `agitation`, en [0, 1], acorta los descansos.
    void advance(const Context& context, float agitation) noexcept;
    // La capa sale de un hueco de su máscara: las notas sostenidas que seguirían sonando vuelven
    // a entrar en `beat`, en rampa y siempre con el acorde de ese instante.
    void resume(const Context& context, double beat) noexcept;

    // Próxima nota de la ventana, o nullptr si ya no quedan.
    const BreathNote* next() const noexcept { return next_ < count_ ? &notes_[next_] : nullptr; }
    // Las que van detrás de ella en la ventana: 1, la siguiente.
    const BreathNote* peek(std::size_t ahead) const noexcept { return next_ + ahead < count_ ? &notes_[next_ + ahead] : nullptr; }
    void pop() noexcept;
    // Beat en el que hay algo que hacer: tocar la próxima nota o llamar a advance().
    double next_beat() const noexcept { return next_ < count_ ? notes_[next_].start : window_end_; }
    bool resting() const noexcept { return resting_; }

private:
    struct Slot; // Hueco rítmico de una frase, aún sin nota
    static constexpr std::size_t kMaxSlots = 96;
    using Slots = std::array<Slot, kMaxSlots>;

    float roll(std::uint32_t item) const noexcept; // [0, 1), propio de esta vuelta
    int pick(int count, int previous, std::uint32_t item) const noexcept; // Distinto de `previous`
    void open_window(double end) noexcept;
    bool push(const BreathNote& note) noexcept;
    void copy_part(const Context& context, double from, double to) noexcept;
    void write_bar(const Context& context, double bar) noexcept;
    void shift_register(const Context& context) noexcept;
    void join_repeats(const Context& context) noexcept;
    void split_long_notes(const Context& context) noexcept;
    void erase(std::size_t index) noexcept;
    void write_sustained(const Context& context) noexcept;
    void write_harp(const Context& context) noexcept;
    void write_held(const Context& context, double beat) noexcept;
    void advance_motif(const Context& context, float agitation) noexcept;
    void write_motif(const Context& context, double beat, float agitation = 0.0f) noexcept;
    void write_bass_motif(const Context& context, double cycle) noexcept;
    void write_harp_motif(const Context& context, double cycle) noexcept;
    void write_song_motif(const Context& context, double cycle) noexcept;
    void write_sparkle_motif(const Context& context, double cycle, float agitation) noexcept;
    void write_chords(const Context& context, double step, bool lilt) noexcept;
    void add_bow(const Context& context, double start, double end, bool colour, float velocity) noexcept;
    void recolour(const Context& context) noexcept;
    void recolour_bass(const Context& context) noexcept;
    float fixed(std::uint32_t item) const noexcept; // Como roll(), pero igual en todo un capítulo
    void insert(const BreathNote& note) noexcept;
    void write_first_phrase(const Context& context, double beat) noexcept;
    void write_phrase(const Context& context, double beat) noexcept;
    std::size_t write_rhythm(const Context& context, double beat, int bars, std::uint32_t salt,
                             Slots& slots) noexcept;
    void write_melody(const Context& context, const Slots& slots, std::size_t count, std::uint32_t salt) noexcept;
    void write_sparkle(const Context& context, float agitation) noexcept;
    int sparkle_pitch(const Context& context, const Chord& chord, std::uint32_t item) const noexcept;
    void retake(const Context& context, double beat) noexcept;
    void sound_now(const Context& context, double beat) noexcept;

    std::uint32_t seed_ = 1;
    std::uint32_t turn_ = 0; // Ventanas escritas desde reset()
    std::array<BreathNote, kMaxNotes> notes_{};
    std::size_t count_ = 0, next_ = 0;
    double window_start_ = 0.0, window_end_ = 0.0;
    double fresh_until_ = 0.0; // Recién nacida o tocada: aún no adelgaza
    BreathNote last_;          // La última que ha sonado
    bool has_last_ = false;
    std::array<BreathNote, 8> recent_{}; // Las últimas, por si hay que retomarlas tras un hueco
    std::size_t recent_count_ = 0;

    int shape_ = 0;           // Arpa: último dibujo
    bool owed_ = false;       // Celesta: aún no ha sonado desde begin()
    bool struck_ = false;     // Celesta: ha sonado en el pulso anterior
    bool resting_ = false;    // Clarinete
    double rest_beats_ = 0.0, rested_ = 0.0;
    double sung_ = 0.0;       // Clarinete, con motivo: beats desde el último descanso
    int contour_ = -1;
    std::array<std::uint32_t, 8> phrases_{}; // Huellas de las últimas frases
    std::size_t phrase_count_ = 0;
};

} // namespace chroma
