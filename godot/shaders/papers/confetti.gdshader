shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Confeti: discos de acuarela, tramas de puntos en las esquinas y serpentinas a cera.
#include "res://shaders/papers/paper_base.gdshaderinc"

vec3 paint(vec2 p, vec2 px) {
	float aspect = size.x / size.y;
	vec3 c = vec3(0.990, 0.962, 0.945);
	for (int i = 0; i < 8; i++) {
		float f = float(i);
		float r = 0.11 + 0.17 * hash(vec2(f, 2.0));
		vec2 at = vec2(aspect * fract(f * 0.618 + 0.09), 0.10 + 0.80 * hash(vec2(f, 5.0)))
				+ 0.02 * vec2(sin(5.2 + f), cos(4.4 + f * 2.0));
		vec2 q = p - at;
		float d = length(q) + 0.012 * (noise(q * 14.0 + f) - 0.5) - r;
		int kind = i % 3;
		vec3 paint_color = kind == 0 ? vec3(1.0, 0.76, 0.86) : (kind == 1 ? vec3(0.72, 0.91, 0.98) : vec3(1.0, 0.92, 0.62));
		c = stain(c, paint_color, smoothstep(0.002, -0.002, d)
				* (0.50 + 0.5 * (blot(px + f * 130.0) - 0.4) + 0.45 * exp(min(d, 0.0) * 60.0)));
	}
	vec2 g = mat2(vec2(0.866, 0.5), vec2(-0.5, 0.866)) * px / 17.0;
	float corner = smoothstep(0.75, 0.0, length((p - vec2(aspect, 0.0)) * vec2(0.8, 1.0)))
			+ smoothstep(0.60, 0.0, length((p - vec2(0.0, 1.0)) * vec2(0.8, 1.0)));
	c = stain(c, vec3(1.0, 0.66, 0.80), smoothstep(0.05, -0.05, length(fract(g) - 0.5) - 0.40 * corner) * 0.65);
	vec2 k = p * 6.0;
	vec2 cell = floor(k);
	if (hash(cell + 4.0) > 0.66) {
		float a = hash(cell) * TAU;
		vec2 l = mat2(vec2(cos(a), -sin(a)), vec2(sin(a), cos(a))) * (fract(k) - 0.5);
		float d = max(abs(l.y - 0.05 * sin(l.x * 26.0)), abs(l.x) - 0.20) * size.y / 6.0;
		float pick = hash(cell + 9.0);
		vec3 wax = pick > 0.66 ? vec3(0.95, 0.45, 0.62) : (pick > 0.33 ? vec3(0.40, 0.72, 0.88) : vec3(0.95, 0.72, 0.30));
		c = stain(c, wax, smoothstep(2.4, 1.2, d) * tooth(px) * 1.1);
	}
	return c;
}

void fragment() {
	COLOR = finish(paint(place(UV), UV * size), UV);
}
