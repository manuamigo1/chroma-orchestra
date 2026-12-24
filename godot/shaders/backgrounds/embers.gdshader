shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Gospel: rescoldo que respira abajo y pavesas que suben a tres distancias.
#include "res://shaders/backgrounds/background_base.gdshaderinc"

vec3 paint(vec2 p) {
	float heat = fbm(vec2(p.x * 1.7, p.y * 1.5 - clock * 0.045) + fbm(p * 2.0 + clock * 0.02));
	vec3 color = mix(vec3(0.060, 0.018, 0.040), vec3(0.030, 0.010, 0.032), p.y);
	color += vec3(0.30, 0.075, 0.045) * exp(-2.6 * p.y) * (0.35 + 0.9 * heat) * (0.85 + 0.15 * sin(clock * 0.5));
	color += vec3(0.078, 0.018, 0.030) * smoothstep(0.45, 0.85, heat);
	for (int i = 0; i < 2; i++) { // Lomas
		float f = float(i);
		float under = 0.17 - 0.08 * f + 0.045 * sin(p.x * (2.4 + f) + f * 2.0) - p.y;
		color *= 1.0 - 0.45 * smoothstep(0.0, 0.003, under);
		color += vec3(0.34, 0.12, 0.06) * chalk(under, p) * 0.8;
	}
	for (int i = 0; i < 3; i++) {
		float f = float(i);
		vec2 q = vec2(p.x + 0.025 * sin(p.y * 5.0 + clock * 0.3 + f * 2.0), p.y - clock * (0.030 - 0.007 * f))
				* (5.0 + 4.0 * f) + f * 17.0;
		vec2 cell = floor(q);
		float h = hash(cell);
		if (h < 0.62) {
			continue;
		}
		float d = length(fract(q) - vec2(0.2 + 0.6 * hash(cell + 3.1), 0.2 + 0.6 * hash(cell + 9.7)));
		float r = (0.035 + 0.035 * h) * (1.0 + 0.15 * f);
		float life = smoothstep(1.05, 0.15, p.y) * (0.55 + 0.45 * sin(clock * (0.6 + h) + h * 40.0));
		color += life * (1.0 - 0.22 * f) * (vec3(0.62, 0.27, 0.09) * smoothstep(r, r * 0.25, d)
				+ vec3(0.135, 0.032, 0.009) * exp(-d * 9.0) * smoothstep(0.5, 0.2, d));
	}
	return color;
}

void fragment() {
	COLOR = finish(paint(place(UV)));
}
