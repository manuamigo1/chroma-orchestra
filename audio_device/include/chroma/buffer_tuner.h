#pragma once

#include <algorithm>
#include <cmath>

namespace chroma {

// Cuánto búfer de salida hace falta para que no se corte, y no más: es casi todo el retraso entre el lápiz y el sonido.
// Solo la cuenta, sin reloj ni sistema; quien la aplica es OutputTuner, en su propio hilo. Todo en muestras del dispositivo.
//
// Se empieza con el búfer que da el sistema y se baja de ráfaga en ráfaga, solo tras un rato sin necesitar más. Se sube en
// el acto, antes de que se corte, en cuanto un bloque cuesta más. Un corte sube otra ráfaga y ya no se vuelve a bajar de
// ahí. Sin cortes nunca se pasa del búfer del sistema: como mucho, todo queda igual que sin esto.
class BufferTuner {
public:
    static constexpr double kSlack = 1.5;        // Lo que puede empeorar de pronto el bloque más caro de los últimos
    static constexpr double kJitter = 0.003;     // s que puede tardar el sistema en despertar al hilo de audio; una ráfaga, si es más
    static constexpr double kCalm = 3.0;         // s sin necesitar tanto antes de bajar
    static constexpr double kStep = 0.5;         // s entre dos bajadas

    // Lo que pide un bloque: entero, más lo que se tarda en calcularlo.
    static double need_of(double block_frames, double spent_frames) { return block_frames + kSlack * spent_frames; }

    void start(int burst, int usual, int capacity, int cuts, double sample_rate) {
        burst_ = std::max(burst, 1);
        capacity_ = std::max(capacity, usual);
        usual_ = usual;
        size_ = usual;
        floor_ = std::min(2 * burst_, usual);
        cuts_ = cuts;
        spare_ = std::max(static_cast<double>(burst_), kJitter * sample_rate);
        calm_ = 0.0;
    }

    // `need`, el mayor need_of() desde la última vez, o 0 si no ha habido bloques; `cuts`, los que lleva la salida.
    int next(double need, int cuts, double seconds) {
        if (cuts > cuts_) {
            floor_ = std::min(size_ + burst_, capacity_);
            size_ = floor_;
            calm_ = 0.0;
        }
        cuts_ = cuts;
        if (need <= 0.0) return size_; // Parado, no se sabe nada
        const int bursts = static_cast<int>(std::ceil((need + spare_) / burst_));
        const int wanted = std::clamp(bursts * burst_, floor_, std::max(usual_, floor_));
        if (wanted >= size_) {
            size_ = wanted;
            calm_ = 0.0;
            return size_;
        }
        calm_ += seconds;
        if (calm_ >= kCalm) {
            size_ = std::max(size_ - burst_, wanted);
            calm_ -= kStep;
        }
        return size_;
    }

    int usual() const { return usual_; }

private:
    int burst_ = 1, usual_ = 0, capacity_ = 0;
    int size_ = 0;
    int floor_ = 0; // De aquí no se baja
    int cuts_ = 0;
    double spare_ = 0.0;
    double calm_ = 0.0; // s que lleva sobrando
};

} // namespace chroma
