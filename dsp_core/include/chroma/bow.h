#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>

#include "chroma/gesture.h"
#include "chroma/harmony_engine.h"
#include "chroma/instrument_voice.h"

namespace chroma {

// Trazos de arco: el lápiz frota la cuerda. Suenan mientras se dibujan, callan al levantarlo y vuelven cada 1, 2 o 4 compases,
// en el mismo punto en el que se tocaron (BowCycle), con su presión y su duración. Un trazo es una voz, así que varios
// apilados hacen un acorde. Todos los de un papel comparten una sola capa (LayerConfig::bowed).
//
// La altura elige la nota y el color, entre cuáles. Nunca se guarda una nota, solo la altura: se resuelve con el acorde
// que esté sonando.

// Por dónde va el lápiz en un instante.
struct BowPoint {
    float beat = 0.0f;     // Desde que empezó el trazo
    float height = 0.5f;   // [0, 1]: 0 = la nota más grave del instrumento
    float pressure = 0.0f; // [0, 1]: 0 = el arco no toca la cuerda
    float pan = 0.0f;      // [-1, 1]
};

struct BowStroke {
    static constexpr std::size_t kMaxPoints = 128;

    std::array<BowPoint, kMaxPoints> points{};
    std::uint32_t count = 0;
    int section = 0;         // En la que se dibujó: 0 = A, 1 = B. Solo dice desde dónde se cuenta `start_beat`
    double start_beat = 0.0; // Desde la primera vez que empieza esa sección. Puede pasar de lo que dura
    Tone tone = Tone::Natural;
    // 32 tramos del trazo, del bit 0 en adelante. En uno borrado el arco se levanta, sin mover los demás.
    std::uint32_t phase_mask = 0xFFFFFFFFu;
    bool muted = false; // Apagado: sigue contando sus vueltas, en silencio

    double length() const noexcept { return count > 0 ? points[count - 1].beat : 0.0; }
    // Un punto más, posterior al último. Si ya no cabe, se olvida antes el que menos se echa en falta: un trazo largo guarda
    // su forma, no todas sus muestras. No reserva memoria. Devuelve el sitio que deja libre el olvidado, o kMaxPoints; los de
    // detrás bajan uno.
    std::size_t add(const BowPoint& point) noexcept;
    BowPoint at(double beat) const noexcept;    // Entre dos puntos, en línea recta
    bool is_open(double beat) const noexcept;   // ¿Sigue pintado ese tramo?
};

// Cada cuánto vuelve un gesto: el menor de 1, 2, 4, 8… compases en el que cabe; en las gotas sueltas, 4 como poco, para que una
// melodía hecha a toques no se amontone en un compás. Suena en A y en B, en el punto del compás en el
// que se tocó, y el resto del ciclo calla. La rejilla empieza con cada vuelta de la pieza o, si el ciclo no cabe en una, cada
// tantas como hagan falta. Bow.since_start(), en Godot, hace la misma cuenta para dibujarlo: si cambia una, cambian las dos.
inline constexpr double kPluckCycle = 16.0; // Beats: el menor ciclo de un gesto de gotas sueltas. Como PLUCK_CYCLE, en bow.gd
inline constexpr double kBowOverrun = 0.25; // Beats que un arco puede pasarse de su ciclo sin ir al siguiente: esa cola se suelta

struct BowCycle {
    // Un barrido de gotas no tiene ese margen: perdería la última nota.
    BowCycle(const BowStroke& stroke, const HarmonyEngine& harmony, bool plucked) noexcept;

    double cycle = 4.0; // Beats
    double block = 4.0; // Lo que tarda la rejilla en volver a empezar
    double phase = 0.0; // Dónde suena por primera vez
    std::int64_t passes = 1; // En cada bloque

    // Las vueltas se numeran desde el principio de la escena.
    double start(std::int64_t pass) const noexcept { return static_cast<double>(pass / passes) * block + phase + static_cast<double>(pass % passes) * cycle; }
    std::int64_t last_at(double beat) const noexcept; // La última que ha empezado, o -1
};

// Lo que el motor puede tocar de `stroke`: valores en su rango y puntos en orden. false si no queda nada. Un arco sin duración
// no suena; una cuerda pulsada sí (`tap`): le basta un punto.
bool limit_bow(BowStroke& stroke, bool tap = false) noexcept;

inline constexpr std::size_t kMaxBowStrokes = 128; // Entre todas las capas, con las gotas sueltas (pluck.h)

// Instrumentos que saben tocar trazos de arco: los de cuerda los frotan (bow_voice.h) y el clarinete los sopla (blown_voice.h). El
// gesto es el mismo, y todo lo demás de este archivo también.
constexpr bool can_bow(Instrument instrument) noexcept {
    return instrument == Instrument::Cello || instrument == Instrument::Viola || instrument == Instrument::Clarinet;
}

// Los que suenan a la vez en la capa de cada uno; con uno más, se suelta el más antiguo. Son los últimos que se roban: entre
// todos los instrumentos no pasan de la mitad de las 24 voces.
constexpr int bows_at_once(Instrument instrument) noexcept { return instrument == Instrument::Cello ? 6 : instrument == Instrument::Clarinet ? 2 : 4; }

// El lápiz en vivo. La UI escribe el último valor, como en LayerModulation.
struct BowHand {
    std::atomic<float> height{0.5f}, pressure{0.0f}, pan{0.0f};
    std::atomic<float> peak{0.0f}; // Lo más que se ha apretado desde que se apoyó: la fuerza de una gota (pluck.h)
};

// La nota que pide una altura: la más cercana de las que da el color, siempre dentro de `gesture_range(instrument)`.
//   Tierras: fundamental y quinta. Cuerpo: la tríada. Luces: el acorde con sus tensiones; si es una tríada, también la
//   séptima y la novena de su escala.
// `current` es la que ya suena (-1 = ninguna). Se queda en ella mientras siga en el acorde y la altura no se aleje de
// verdad (kBowStickiness): el pulso de la mano no la hace temblar entre dos.
int bow_note(const Chord& chord, Tone tone, Instrument instrument, float height, int current) noexcept;

inline constexpr float kBowStickiness = 0.6f; // Semitonos que hay que pasar de la mitad entre dos notas
// Lo que hay que quedarse en una nota para que suene: así un salto rápido no toca todas las que cruza.
inline constexpr double kBowDwellSeconds = 0.030;

// ¿Es `midi` una de las notas que da el color sobre ese acorde?
bool bow_allows(const Chord& chord, Tone tone, Instrument instrument, int midi) noexcept;

} // namespace chroma
