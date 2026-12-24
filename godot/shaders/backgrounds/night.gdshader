shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Noche: una hoja oscura y vacía, para quien la quiera sin nada detrás.
#include "res://shaders/backgrounds/background_base.gdshaderinc"

vec3 paint(vec2 p) {
	return mix(vec3(0.075, 0.070, 0.165), vec3(0.045, 0.045, 0.115), p.y) * (0.8 + 0.45 * blot(p * height));
}

void fragment() {
	COLOR = finish(paint(place(UV)));
}
