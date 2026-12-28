#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>

#include "chroma/gesture.h"
#include "chroma/harmony_engine.h"
#include "chroma/instrument_voice.h"

namespace chroma {

// Trazos de arco: el lápiz frota la cuerda. Suenan mientras se dibujan, callan al levantarlo y vuelven en su mismo beat cada
// vez que vuelve su sección, con la presión y la duración con las que se tocaron. Un trazo es una voz, así que varios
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
    int section = 0;         // En la que se dibujó: 0 = A, 1 = B. Si la escena no la tiene, suena en la que haya
    double start_beat = 0.0; // Desde el principio de su sección
    Tone tone = Tone::Natural;
    // 32 tramos del trazo, del bit 0 en adelante. En uno borrado el arco se levanta, sin mover los demás.
    std::uint32_t phase_mask = 0xFFFFFFFFu;

    double length() const noexcept { return count > 0 ? points[count - 1].beat : 0.0; }
    // Un punto más, posterior al último. Si ya no cabe, se olvida antes el que menos se echa en falta: un trazo largo guarda
    // su forma, no todas sus muestras. No reserva memoria. Devuelve el sitio que deja libre el olvidado, o kMaxPoints; los de
    // detrás bajan uno.
    std::size_t add(const BowPoint& point) noexcept;
    BowPoint at(double beat) const noexcept;    // Entre dos puntos, en línea recta
    bool is_open(double beat) const noexcept;   // ¿Sigue pintado ese tramo?
};

// Lo que el motor puede tocar de `stroke`: valores en su rango y puntos en orden. false si no queda nada. Un arco sin duración
// no suena; una cuerda pulsada sí (`tap`): le basta un punto.
bool limit_bow(BowStroke& stroke, bool tap = false) noexcept;

inline constexpr std::size_t kMaxBowStrokes = 128; // Entre todas las capas, con las gotas sueltas (pluck.h)
inline constexpr int kMaxBowsPerLayer = 6;        // Sonando a la vez; con uno más, se suelta el más antiguo

// Instrumentos que saben tocar trazos de arco (bow_voice.h).
constexpr bool can_bow(Instrument instrument) noexcept { return instrument == Instrument::Cello; }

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
