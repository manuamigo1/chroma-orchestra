extends RefCounted
## Parámetros continuos de una capa, todos en [0, 1]. Reflejo de LayerModulation en C++.

var opening := 0.0 ## Del filtro, de su reposo a su tope; role_sound.gd lo pasa a cutoff
var reverb := 0.0
var expression := 0.0
var tremolo := 0.0
var wobble := 0.0
var sends := Vector3.ZERO ## Agua, eco y brisa: lo que llevan pintado sus trazos
