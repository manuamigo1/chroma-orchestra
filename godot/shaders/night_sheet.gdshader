shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// La hoja de noche: el mundo luminoso, con su Bloom, que canvas_background.gd calcula aparte. Entre el
// día y la noche solo tapa la parte que le toca.
#include "res://shaders/noise.gdshaderinc"
#include "res://shaders/reveal.gdshaderinc"

uniform sampler2D stage : filter_nearest, repeat_disable;
uniform float night_before = 1.0;
uniform float night_after = 1.0;

void fragment() {
	float n = mix(night_before, night_after, front(UV));
	COLOR = vec4(texture(stage, UV).rgb * n, n);
}
