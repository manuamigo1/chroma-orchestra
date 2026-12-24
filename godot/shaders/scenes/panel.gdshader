shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Fondo de la tira: cristal oscuro con las esquinas muy redondas.
#include "res://shaders/scenes/card_base.gdshaderinc"

void fragment() {
	vec2 v = (UV - 0.5) * quad_size;
	float d = rounded_box(v, quad_size * 0.5 - 2.0, 34.0);
	float inside = smoothstep(0.7, -0.7, d);
	float alpha = 0.88 * inside;
	vec3 color = mix(vec3(0.0085, 0.0095, 0.0195), vec3(0.0035, 0.0040, 0.0080), UV.y); // Ya en lineal
	color += vec3(0.022, 0.030, 0.060) * exp(-0.5 * (d + 1.5) * (d + 1.5));
	COLOR = vec4(color * inside, alpha) * fade;
}
