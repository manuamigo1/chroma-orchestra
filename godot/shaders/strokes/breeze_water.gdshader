shader_type canvas_item;
render_mode unshaded, blend_mul;
#include "res://shaders/strokes/breeze.gdshaderinc"

void fragment() {
	COLOR = vec4(pow(max(pigment, vec3(0.004)), vec3(0.80 * combed())), 1.0);
}
