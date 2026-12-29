shader_type canvas_item;
render_mode unshaded, blend_mul;
// Acuarela y seda: la luz atraviesa el pigmento, así que multiplica lo que hay debajo.
#define MEDIUM 1
#define GRAIN_ASIDE 0.0
#include "res://shaders/strokes/ink.gdshaderinc"

void fragment() {
	vec2 m = watercolour(UV.x, UV.y, 0.0);
	COLOR = m.x <= 0.0 ? vec4(1.0) : vec4(pow(tint, vec3(m.x * m.y * 1.02 * same.w)), 1.0);
}
