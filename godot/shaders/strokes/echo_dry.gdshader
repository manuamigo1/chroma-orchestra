shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
#define MEDIUM 0
#include "res://shaders/strokes/echo.gdshaderinc"

void fragment() {
	vec2 m = echoed <= 0.02 ? vec2(0.0, 1.0) : repeated(drawn(UV.x, UV.y, GRAIN_ASIDE));
	COLOR = m.x <= 0.0 ? vec4(0.0) : vec4(pow(tint, vec3(m.y)) * m.x, m.x);
}
