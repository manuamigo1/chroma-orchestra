shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Papel: una hoja prensada en frío, limpia. Solo grano fino, igual en todas direcciones, y las barbas del
// borde. Nada de fibras: parecen pelillos.
#include "res://shaders/papers/paper_base.gdshaderinc"

float pressed(vec2 px) {
	mat2 turn = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));
	return 0.36 * noise(px * 0.17) + 0.34 * noise(turn * px * 0.31 + 9.0) + 0.30 * noise(turn * turn * px * 0.58 + 31.0);
}

vec3 paint(vec2 p, vec2 px) {
	float h = pressed(px);
	float lit = pressed(px - vec2(1.2, 1.2)) - pressed(px + vec2(1.2, 1.2)); // Luz suave de lado
	vec3 c = tint * 1.03 * (1.0 - 0.085 * lit) * (1.0 - 0.03 * smoothstep(0.50, 0.22, h))
			* (0.990 + 0.030 * (blot(px * 0.7) - 0.5));
	vec2 e = min(px, size - px);
	float along = px.x + px.y;
	float d = min(e.x, e.y) - (7.0 + 11.0 * noise(vec2(along * 0.018, 3.0)) + 5.0 * noise(vec2(along * 0.11, 8.0))
			+ 2.0 * noise(vec2(along * 0.5, 1.0)));
	// La hoja de debajo asoma por el borde, en sombra.
	vec3 under = tint * vec3(0.86, 0.84, 0.82) * (1.0 - 0.16 * exp(min(d, 0.0) * 0.16)) * (1.0 - 0.10 * lit);
	c = mix(c, min(tint * 1.04 + 0.02, vec3(1.0)), smoothstep(5.0, 0.0, d) * 0.65);
	return mix(under, c, smoothstep(-0.8, 0.8, d));
}

void fragment() {
	COLOR = finish(paint(place(UV), UV * size), UV);
}
