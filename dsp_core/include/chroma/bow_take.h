#pragma once

#include <array>
#include <cstddef>

#include "chroma/bow.h"

namespace chroma {

// Pasa lo que hace el lápiz a los puntos de un BowStroke, a cadencia fija: el mismo gesto da los mismos puntos con
// cualquier pantalla. Entre dos muestras del lápiz va en línea recta. Además, siempre están el punto de apoyar y el de
// levantar. Es del hilo de control; no reserva memoria.
class BowTake {
public:
    static constexpr double kPointsPerSecond = 30.0;

    struct Sample {
        float height = 0.5f, pressure = 0.0f, pan = 0.0f; // Como en BowPoint
        float place = 0.0f; // Su sitio en la pincelada, en la unidad que quiera quien dibuja. Al sonido no le importa
    };

    // La primera muestra es la de apoyar. Los segundos son de cualquier reloj que no retroceda; el gesto pasa a beats con `bpm`.
    // `strike_s`, solo en las gotas sueltas (PluckFeel::wait_s): al acabar, el primer punto lleva lo más que se haya apretado en
    // ese rato, que es la fuerza con la que ha sonado el toque.
    void begin(double bpm, double seconds, const Sample& sample, double strike_s = 0.0) noexcept;
    void add(double seconds, const Sample& sample) noexcept; // La última, al levantar
    void finish() noexcept; // El punto de levantar. Hasta begin() ya no cambia

    const BowStroke& stroke() const noexcept { return stroke_; }
    float place(std::size_t point) const noexcept { return places_[point]; }

private:
    void put(double seconds, const Sample& sample) noexcept; // Desde que se apoyó

    BowStroke stroke_;
    std::array<float, BowStroke::kMaxPoints> places_{};
    Sample last_;
    double beats_per_second_ = 2.0, from_ = 0.0;
    double last_at_ = 0.0; // Desde que se apoyó
    std::size_t next_ = 1; // El siguiente punto de la rejilla
    double strike_s_ = 0.0;
    float strike_ = 0.0f;
    bool open_ = false;
};

} // namespace chroma
