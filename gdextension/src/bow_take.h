#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

#include "chroma/bow_take.h"

// Mide un trazo de arco mientras se dibuja, a cadencia fija (chroma/bow_take.h). Lo que da es lo que se guarda con el trazo
// y lo que se pasa a set_bow(), sin volver a medirlo nunca.
class BowTake : public godot::RefCounted {
    GDCLASS(BowTake, godot::RefCounted)

public:
    // Al apoyar, con el tempo de la escena. Los segundos, de cualquier reloj que no retroceda. `height`, `pressure` y `pan`,
    // como en AudioBridge::lower_bow(); `place`, el sitio en la pincelada, en la unidad que se quiera.
    void begin(double bpm, double seconds, float height, float pressure, float pan, float place);
    void add(double seconds, float height, float pressure, float pan, float place); // La última, al levantar
    godot::PackedFloat32Array finish(); // Los puntos: 5 números por cada uno (layer_orders.h)

protected:
    static void _bind_methods();

private:
    chroma::BowTake take_;
};
