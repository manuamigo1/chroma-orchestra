shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// La portada, pintada aparte en sRGB. Al elegir, una mancha de agua crece desde la criatura y deja ver su lienzo.
#include "res://shaders/noise.gdshaderinc"

uniform sampler2D stage : filter_linear, repeat_disable;
uniform vec2 size = vec2(1152.0, 648.0); // px
uniform vec2 center = vec2(0.0); // px
uniform float reach = 0.0; // px que lleva abiertos
uniform float fade = 1.0;

void fragment() {
	float a = fade;
	if (reach > 0.0) {
		vec2 d = UV * size - center;
		vec2 way = normalize(d + vec2(0.001, 0.0));
		float edge = reach * (0.80 + 0.26 * noise(way * 1.6 + 40.0) + 0.13 * noise(way * 4.5 + 20.0) + 0.05 * noise(d * 0.03));
		a *= smoothstep(0.94, 1.10, length(d) / max(edge, 1.0));
	}
	COLOR = vec4(to_linear(texture(stage, UV).rgb) * a, a);
}
