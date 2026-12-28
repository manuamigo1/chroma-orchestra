shader_type canvas_item;
render_mode unshaded, blend_mul;
// Acuarela y seda: la luz atraviesa el pigmento, así que multiplica lo que hay debajo.
#include "res://shaders/strokes/ink.gdshaderinc"

void fragment() {
	vec2 m = watercolour(UV.x, UV.y, 0.0);
	COLOR = vec4(pow(tempered(), vec3(m.x * m.y * 1.02 * brightness)), 1.0);
}
