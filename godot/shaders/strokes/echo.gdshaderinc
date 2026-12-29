// Eco en papel: la misma pasada, repetida al lado y cada vez más tenue. Es la cinta del propio trazo, movida de sitio.
#define ECHOED 1
#define GRAIN_ASIDE (ghost * 61.0) // Otro grano: no es un sello
#include "res://shaders/strokes/ink.gdshaderinc"

// Lo que pinta el material, con la fuerza que le queda a esta repetición.
vec2 repeated(vec2 m) {
	return vec2(m.x * ghost_strength * smoothstep(0.02, 0.45, echoed) * same.w, m.y);
}
