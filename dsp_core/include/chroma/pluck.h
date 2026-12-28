#pragma once

#include <array>
#include <cstdint>
#include <optional>
#include <vector>

#include "chroma/bow.h"
#include "chroma/gesture.h"
#include "chroma/harmony_engine.h"
#include "chroma/instrument_voice.h"

namespace chroma {

// Gotas sueltas: el lápiz pulsa cuerdas. Cada toque es una nota y, al arrastrar, suena cada cuerda que cruza. El gesto es el de
// un arco (BowStroke) y vuelve en su ciclo (BowCycle), pero aquí la mano solo decide cuándo se pulsa cada cuerda: después, la nota se
// apaga sola. Se guarda la altura, nunca la nota: la altura elige la cuerda y el color, cuáles hay (bow_colour).
//
// La cuenta de qué cuerda suena, cuándo y con qué fuerza es una sola, PluckHand: la siguen el lápiz en vivo, lo grabado y quien
// dibuja las gotas (list_plucks).

constexpr bool can_pluck(Instrument instrument) noexcept { return instrument == Instrument::Harp || instrument == Instrument::Celesta; }
inline constexpr int kMaxPlucksPerLayer = 6; // Resonando a la vez; con una más, se apaga la más antigua

// El tacto. Los valores por defecto son los buenos: cambiarlos es solo para ajustarlos con el lápiz.
struct PluckFeel {
    double wait_s = 0.020;    // Al apoyar, lo que se espera a la fuerza; si se levanta antes, suena ya
    double gap_s = 0.012;     // Entre dos cuerdas de un barrido, como poco
    double late_s = 0.100;    // Más retraso que este no se acumula: se saltan cuerdas de en medio
    double rebound_s = 0.060; // Hasta entonces, la misma cuerda no se vuelve a pulsar sin levantar el lápiz
    float curve = 0.6f;       // De la presión a la fuerza: por debajo de 1, lo flojo se oye más
    float pulse = 0.75f;      // Cuánto se acerca el trazo a su semicorchea al volver

    float strength(float pressure) const noexcept; // [0, 1]
};
PluckFeel limit_feel(const PluckFeel& feel) noexcept;

// Beats. Una nota a menos de esto de un cambio de acorde ya es del acorde nuevo: media semicorchea.
inline constexpr double kPluckAhead = 0.125;

// Dónde queda en su sección un trazo tocado en `beat` con la música en marcha. Nunca se va de la sección ni cambia de acorde.
double settle_pluck(double beat, float pulse = PluckFeel{}.pulse) noexcept;

struct Pluck {
    int midi = 0;
    float strength = 0.0f; // [0, 1], ya con la curva
    float pan = 0.0f;
    double at = 0.0;       // Cuándo suena, en segundos desde que se apoyó el lápiz
    double crossed = 0.0;  // Cuándo pasó el lápiz por la cuerda. En un barrido rápido es antes: suenan en abanico
};

// Una mano sobre las cuerdas, desde que se apoya. Quien la usa la llama a pasos cortos; no reserva memoria.
class PluckHand {
public:
    // La nota queda decidida por el sitio en el que se apoya: `chord`, el de kPluckAhead más tarde.
    void begin(Instrument instrument, Tone tone, const PluckFeel& feel, const BowPoint& at, const Chord& chord) noexcept;
    // La nota del toque, con lo más que se haya apretado. `t`, cuándo suena. Hasta que acaba la espera no cuenta ningún cruce.
    Pluck strike(double t, float pressure) noexcept;
    // Lo siguiente que suena en `t`, si es que suena algo. El tiempo no retrocede.
    std::optional<Pluck> step(double t, const BowPoint& at, const Chord& chord) noexcept;
    bool has_pending() const noexcept { return place_ != aim_; } // Cuerdas ya cruzadas que aún no han sonado

private:
    struct Crossing {
        double at = 0.0;
        float pressure = 0.0f, pan = 0.0f;
    };
    static constexpr std::size_t kStrings = 64; // Más que lo que abarca cualquiera (gesture_range)

    bool has(int midi) const noexcept;
    int next(int midi, int way) const noexcept; // La cuerda siguiente hacia `way` (1 o -1), o la misma si no hay más
    int nearest(float pitch) const noexcept;
    void cross(int from, int to, double t, const BowPoint& at) noexcept;
    Crossing& crossing(int midi) noexcept { return crossings_[static_cast<std::size_t>(midi - range_.low)]; }

    PluckFeel feel_;
    PitchRange range_{0, 0};
    Instrument instrument_ = Instrument::Harp;
    Tone tone_ = Tone::Natural;
    std::uint32_t notes_ = 1; // Un bit por intervalo desde `root_`
    int root_ = 0;
    int aim_ = 0;   // La cuerda en la que está el lápiz
    int place_ = 0; // La última atendida: va detrás del lápiz
    int owed_ = 0;  // Tras un acorde nuevo, hacia dónde queda `aim_`, que aún no ha sonado: si el lápiz pasa por encima, suena
    double moved_ = 0.0, last_ = 0.0;
    std::array<Crossing, kStrings> crossings_{};
    std::array<double, kStrings> struck_{}; // Cuándo sonó cada cuerda
};

// Un gesto grabado que se toca solo, a pasos de kPluckStep segundos desde que se apoyó el lápiz. La primera nota suena en el
// acto. Calla las de los tramos borrados, sin mover las demás. Es lo mismo en el motor y en list_plucks().
inline constexpr double kPluckStep = 0.001;

class PluckRun {
public:
    // Dónde está puesto el gesto. `start`, su beat en la escena; `rate`, los beats por segundo.
    struct Score {
        const BowStroke& stroke;
        const HarmonyEngine& harmony;
        Instrument instrument;
        const PluckFeel& feel;
        double start, rate;

        const Chord& chord_at(double beat) const noexcept { return harmony.chord_at(start + beat + kPluckAhead); }
    };

    std::optional<Pluck> begin(const Score& score) noexcept; // Desde el principio, con su primera nota
    void join(const Score& score, double t) noexcept;        // A mitad, sin pulsar nada: solo lo que se cruce desde ahí
    void stop() noexcept { running_ = false; }
    bool is_running() const noexcept { return running_; }
    // Un paso, si le toca antes de `t`; false si no. En `pluck`, lo que suena, si es que suena algo.
    bool advance(const Score& score, double t, std::optional<Pluck>& pluck) noexcept;

private:
    PluckHand hand_;
    std::uint32_t steps_ = 0;
    bool running_ = false;
};

// Todas las notas de un gesto grabado que empieza en ese beat de la escena, en orden. Usa memoria dinámica: SOLO en el hilo de
// control. `bpm`, el de la escena.
std::vector<Pluck> list_plucks(const BowStroke& stroke, Instrument instrument, const HarmonyEngine& harmony, double scene_beat, double bpm, const PluckFeel& feel = {});

// Para el apagado: ¿sigue siendo del acorde una nota que resuena?
bool rings_on(const Chord& chord, Tone tone, Instrument instrument, int midi) noexcept;

} // namespace chroma
