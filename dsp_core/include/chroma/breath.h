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

    double end() const noexcept { return start + duration; }
};

// Respiración de una capa: convierte su parte, que es un bucle, en una interpretación que
// no se repite. Decide las notas por ventanas consecutivas:
//   cello y viola   un compás: lo escrito, con dinámica y pequeños respiros
//   arpa            un compás: corcheas que callan y dibujos que se alternan
//   clarinete       una frase de 2 a 4 compases; después, otros 2 a 4 de silencio
//   celesta         un pulso: suena o no
//
// El gesto del trazo (gesture.h) lo cambia de tres maneras:
//   registro    sube o baja las notas por la escalera de cada acorde
//   velocidad   estira o encoge las figuras; la armonía sigue a su paso, así que una nota
//               larga solo cruza un cambio de acorde si también pertenece al siguiente
//   densidad    cuántas de las notas posibles suenan, y cuántas se subdividen
// Y una nota pedal (`held`) lo sustituye todo por una sola nota durante kHeldCycles vueltas.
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
    };

    void reset(std::uint32_t seed) noexcept;

    // Empieza a tocar en `beat`, siempre en fase activa. Con `at_once` se oye desde ese
    // mismo instante; sin él, entra como está escrito (principio de una escena).
    void begin(const Context& context, double beat, bool at_once) noexcept;
    // El usuario ha tocado la capa: si descansaba, vuelve ahora mismo.
    void touch(const Context& context, double beat) noexcept;
    // Escribe la ventana siguiente. `agitation`, en [0, 1], acorta los descansos.
    void advance(const Context& context, float agitation) noexcept;

    // Próxima nota de la ventana, o nullptr si ya no quedan.
    const BreathNote* next() const noexcept { return next_ < count_ ? &notes_[next_] : nullptr; }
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

    int shape_ = 0;           // Arpa: último dibujo
    bool owed_ = false;       // Celesta: aún no ha sonado desde begin()
    bool struck_ = false;     // Celesta: ha sonado en el pulso anterior
    bool resting_ = false;    // Clarinete
    double rest_beats_ = 0.0, rested_ = 0.0;
    int contour_ = -1;
    std::array<std::uint32_t, 8> phrases_{}; // Huellas de las últimas frases
    std::size_t phrase_count_ = 0;
};

} // namespace chroma
