shader_type canvas_item;
render_mode unshaded, blend_mul;
#define MEDIUM 1
#include "res://shaders/strokes/echo.gdshaderinc"

void fragment() {
	vec2 m = echoed <= 0.02 ? vec2(0.0, 1.0) : repeated(watercolour(UV.x, UV.y, GRAIN_ASIDE));
	COLOR = m.x <= 0.0 ? vec4(1.0) : vec4(pow(tint, vec3(0.75 * m.x * m.y * 1.02)), 1.0);
}
