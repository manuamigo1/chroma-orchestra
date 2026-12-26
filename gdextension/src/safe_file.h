#pragma once

#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/string.hpp>

// Escribe un archivo entero de una vez, o nada. DirAccess.rename de Godot borra antes el destino en Windows: un corte en
// ese instante dejaría la obra solo en el temporal. Se puede llamar desde cualquier hilo.
class SafeFile : public godot::Object {
    GDCLASS(SafeFile, godot::Object)

public:
    // Va a `<path>.parte`, espera a que llegue al disco y sustituye al que hubiera. Si falla, el de antes sigue intacto.
    static bool write(const godot::String& path, const godot::PackedByteArray& bytes);

protected:
    static void _bind_methods();
};
