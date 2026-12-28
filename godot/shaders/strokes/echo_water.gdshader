shader_type canvas_item;
render_mode unshaded, blend_mul;
#include "res://shaders/strokes/echo.gdshaderinc"

void fragment() {
	vec2 m = repeated(watercolour(UV.x, UV.y, ghost * 61.0)); // Otro grano: no es un sello
	COLOR = vec4(pow(tempered(), vec3(0.75 * m.x * m.y * 1.02)), 1.0);
}
