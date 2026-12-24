shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Niebla: sierras a la aguada que se pierden unas detrás de otras, con un sol pálido.
#include "res://shaders/papers/paper_base.gdshaderinc"

vec3 paint(vec2 p, vec2 px) {
	float aspect = size.x / size.y;
	vec3 c = vec3(0.955, 0.960, 0.945);
	float cloud = fbm(p * vec2(1.1, 2.0) + vec2(0.48, 0.0));
	c = stain(c, vec3(0.70, 0.85, 0.92), smoothstep(0.35, 1.1, p.y) * (0.35 + 1.1 * smoothstep(0.35, 0.65, cloud)));
	c = stain(c, vec3(1.0, 0.86, 0.80), exp(-pow((p.y - 0.50) * 4.5, 2.0)) * 0.55);
	float sun = length(p - vec2(0.74 * aspect, 0.73));
	c = mix(c, vec3(1.0, 0.985, 0.94), smoothstep(0.085, 0.080, sun) * 0.9);
	c = stain(c, vec3(0.93, 0.72, 0.60), pencil((sun - 0.083) * size.y, 1.3, px) * 0.6);
	for (int i = 0; i < 4; i++) {
		float f = float(i);
		float h = 0.50 - 0.115 * f + (0.30 - 0.05 * f) * (fbm(vec2(p.x * (1.0 + 0.35 * f) + 7.0 * f, 3.0 * f)) - 0.47);
		float under = h - p.y;
		float inside = smoothstep(0.0, 0.003, under);
		float drift = 0.6 + 0.8 * fbm(vec2(p.x * 1.6 + 0.40 * (1.0 + f), p.y * 3.0 + f));
		c = mix(c, vec3(0.955, 0.965, 0.955), inside * 0.55);
		c = stain(c, mix(vec3(0.68, 0.82, 0.88), vec3(0.55, 0.70, 0.78), f / 3.0),
				inside * (exp(-under * 5.5) * drift * (0.6 + 0.6 * blot(px)) + 0.30 * exp(-under * 130.0)));
		c = stain(c, vec3(0.42, 0.52, 0.62), pencil(under * size.y, 1.2, px) * (0.25 + 0.13 * f));
	}
	return c;
}

void fragment() {
	COLOR = finish(paint(place(UV), UV * size), UV);
}
