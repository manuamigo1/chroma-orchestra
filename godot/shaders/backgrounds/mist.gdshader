shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Ambient: velos de niebla que se pliegan muy despacio.
#include "res://shaders/backgrounds/background_base.gdshaderinc"

vec3 paint(vec2 p) {
	vec3 veils = vec3(0.0);
	vec3 color = mix(vec3(0.020, 0.050, 0.070), vec3(0.030, 0.085, 0.105), p.y);
	for (int i = 0; i < 3; i++) {
		float f = float(i);
		vec2 q = vec2(p.x * (0.9 + 0.35 * f) + clock * (0.010 + 0.006 * f) * (i == 1 ? -1.0 : 1.0),
				p.y * 0.55 + f * 7.3);
		float bend = fbm(q * 1.3 + vec2(0.0, clock * 0.012));
		float fold = noise(vec2(q.x * 3.2 + bend * 3.4, q.y * 0.9 + clock * 0.02 + f));
		float reach = smoothstep(0.05, 0.55, p.y + 0.25 * bend) * smoothstep(1.25, 0.55, p.y - 0.15 * f);
		veils += mix(vec3(0.10, 0.22, 0.27), vec3(0.17, 0.18, 0.30), f * 0.5) * pow(fold, 2.2) * reach * 0.55;
	}
	return color + veils / (1.0 + 3.2 * veils.b); // Donde se juntan varios no llegan a deslumbrar
}

void fragment() {
	COLOR = finish(paint(place(UV)));
}
