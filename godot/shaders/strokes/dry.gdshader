shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Carboncillo, plumilla, lápiz, gouache y gotas: tapan lo que hay debajo.
#include "res://shaders/strokes/ink.gdshaderinc"

void fragment() {
	if (pulse.w > 0.5) {
		COLOR = struck_drop(spot) * brightness;
	} else {
		vec2 m = material(int(medium), UV.x, UV.y, wetness(UV.x, UV.y));
		float a = max(m.x, splash(UV.x, UV.y)) * brightness;
		COLOR = vec4(pow(tempered(), vec3(m.y)) * a, a);
	}
}
