#pragma once

#include <array>
#include <cstddef>

#include "chroma/lfo.h"
#include "chroma/send_fx.h"
#include "chroma/svf.h"

namespace chroma {

// La sala, única reverb del motor. Dos partes:
//   - Primeras reflexiones, de 10 a 60 ms: cada capa entra desde su sitio y rebota en las dos paredes.
//     Los tiempos no guardan proporción entre sí y cada rebote sale difuso, así que no peinan el espectro.
//   - Cola: ocho líneas que se realimentan todas con todas (FDN) y pierden antes los agudos.
// Además, el cuerpo de cada instrumento: una difusión de pocos milisegundos que solo existe en la diferencia
// entre los dos lados (L gana lo que R pierde). Al sumar a mono desaparece sin dejar hueco.
// Los graves entran recortados: ni el cello ni una nota pedal embarran. Solo prepare() reserva memoria.
class Room {
public:
    static constexpr std::size_t kLines = 8;

    struct Input {
        float early_left = 0.0f, early_right = 0.0f; // Lo que rebota, desde donde suena cada capa
        float tail = 0.0f;                           // Lo que alimenta la cola
        float body = 0.0f;                           // Lo que ensancha a cada instrumento sin moverlo
    };

    void prepare(double sample_rate);
    // Suma la sala a left y right. `side` multiplica lo que las primeras reflexiones tienen de distinto
    // entre los dos lados, nunca lo que comparten.
    void process_add(const Input& in, float side, float& left, float& right) noexcept;

private:
    static constexpr std::size_t kNearTaps = 7, kFarTaps = 5, kDrifts = 4;

    struct Diffuser {
        DelayTape tape;
        std::size_t delay = 1;
        float process(float in, float amount) noexcept;
    };
    struct Wall {
        DelayTape tape;
        std::array<std::size_t, kNearTaps> near_at{};
        std::array<std::size_t, kFarTaps> far_at{};
        Svf low_cut, air; // El aire y las paredes se quedan con los agudos
        std::array<Diffuser, 2> blur;
    };
    struct Line {
        DelayTape tape;
        Diffuser inner;
        float delay = 1.0f, gain = 0.0f;
        float low = 0.0f; // Estado de la amortiguación
        float damping = 0.0f;
    };

    std::array<Wall, 2> walls_;
    std::array<Diffuser, 3> body_;
    Svf body_low_cut_, body_air_;
    std::array<Diffuser, 4> entry_;
    std::array<Line, kLines> lines_;
    std::array<Lfo, kDrifts> drifts_;
    float drift_depth_ = 0.0f;
    Svf tail_low_cut_;
};

} // namespace chroma
