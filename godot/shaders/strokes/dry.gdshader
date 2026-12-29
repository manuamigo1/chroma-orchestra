shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Carboncillo, plumilla, lápiz, gouache, gotas y soplo: tapan lo que hay debajo.
#define MEDIUM 0
#define GRAIN_ASIDE 0.0
#include "res://shaders/strokes/ink.gdshaderinc"

void fragment() {
#if MEDIUM == 6
	if (pulse.w > 0.5) {
		COLOR = struck_drop(spot) * same.w;
	} else
#endif
	{
		vec2 m = drawn(UV.x, UV.y, 0.0);
		float a = max(m.x, splash(UV.x, UV.y)) * same.w;
		COLOR = a <= 0.0 ? vec4(0.0) : vec4(pow(tint, vec3(m.y)) * a, a);
	}
}
