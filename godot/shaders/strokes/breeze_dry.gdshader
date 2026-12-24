shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
#include "res://shaders/strokes/breeze.gdshaderinc"

void fragment() {
	float k = combed();
	COLOR = vec4(max(pigment, vec3(0.004)) * k, k);
}
