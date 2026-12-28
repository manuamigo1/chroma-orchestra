shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
#include "res://shaders/strokes/echo.gdshaderinc"

void fragment() {
	vec2 m = repeated(material(int(medium), UV.x + ghost * 61.0, UV.y, wetness(UV.x, UV.y))); // Otro grano: no es un sello
	COLOR = vec4(pow(tempered(), vec3(m.y)) * m.x, m.x);
}
