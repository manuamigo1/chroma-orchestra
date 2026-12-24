#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

// La malla sobre la que se pintan los matices (Agua, Eco y Brisa): una rejilla alrededor del trazo.
//
// Cada nudo guarda su distancia al cuerpo y lo que lee de los tramos que tiene cerca. No es una cinta, así que no se
// pliega en los giros, y un trazo que se cruza consigo mismo lleva un solo halo, sin costuras. Es solo dibujo: está aquí
// y no en GDScript porque se rehace en cada fotograma mientras se pinta.
class StrokeHalo : public godot::RefCounted {
    GDCLASS(StrokeHalo, godot::RefCounted)

public:
    // Arrays de malla (Mesh.ARRAY_*), o vacío si no queda ningún matiz a la vista. Todo va por punto del trazo; `until_cut`
    // son los puntos que faltan hasta el corte de goma más próximo (0 = borrado). Por vértice:
    //   CUSTOM0  hacia el eje del trazo (xy), distancia al borde del cuerpo (negativa dentro) y lado del viento, en [-1, 1]
    //   CUSTOM1  carga, medio ancho de la zona, agua y eco
    //   UV.x     brisa
    static godot::Array build(const godot::PackedVector2Array& points, const godot::PackedFloat32Array& half_widths,
                              const godot::PackedFloat32Array& loads, const godot::PackedFloat32Array& until_cut,
                              const godot::PackedFloat32Array& water, const godot::PackedFloat32Array& echo,
                              const godot::PackedFloat32Array& breeze);

protected:
    static void _bind_methods();
};
