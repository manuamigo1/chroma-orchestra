// Eco en papel: la misma pasada, repetida al lado y cada vez más tenue. Es la cinta del propio trazo, movida de sitio.
#include "res://shaders/strokes/ink.gdshaderinc"

uniform float turn = 0.0; // La vuelta de `swell`, en [0, 1)

instance uniform float ghost = 1.0; // Cuál de las tres repeticiones

// Como material(), con la fuerza que le queda a esta repetición.
vec2 repeated(int kind, vec2 at) {
	vec2 m = material(kind, at.x + ghost * 61.0, at.y, wetness(at.x, at.y)); // Otro grano: no es un sello
	float strength = ghost < 1.5 ? 0.44 : (ghost < 2.5 ? 0.24 : 0.13);
	// La música las recorre, de la más cercana a la más lejana.
	strength *= 1.0 + 0.16 * activity * pow(max(cos(TAU * (turn - ghost * 0.19)), 0.0), 6.0);
	return vec2(m.x * strength * smoothstep(0.02, 0.45, echoed) * brightness, m.y);
}
