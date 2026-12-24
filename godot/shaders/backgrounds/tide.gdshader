shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Neo-Soul: bajo el agua en calma. Luz que ondula arriba, corrientes anchas y alguna burbuja.
#include "res://shaders/backgrounds/background_base.gdshaderinc"

vec3 paint(vec2 p) {
	vec3 color = mix(vec3(0.010, 0.022, 0.070), vec3(0.012, 0.078, 0.130), p.y * p.y);
	for (int i = 0; i < 4; i++) { // Olas, de lejos a cerca
		float f = float(i);
		float level = 0.80 - 0.21 * f + 0.030 * sin(p.x * (2.1 + 0.5 * f) + clock * (0.16 - 0.02 * f) + f * 2.1)
				+ 0.016 * sin(p.x * (4.7 - 0.6 * f) - clock * 0.11 + f);
		float under = level - p.y;
		color += vec3(0.020, 0.105, 0.150) * exp(-max(under, 0.0) * 9.0) * smoothstep(-0.006, 0.006, under) * (0.80 - 0.12 * f);
		color += vec3(0.060, 0.190, 0.210) * exp(-abs(under) * 45.0) * 0.12;
		color += vec3(0.12, 0.30, 0.32) * chalk(under, p) * 0.45;
	}
	// La luz de la superficie, que baja en haces anchos y se mece.
	float slant = p.x + 0.35 * p.y + 0.03 * sin(p.y * 4.0 + clock * 0.2);
	float shafts = noise(vec2(slant * 3.1 + clock * 0.020, 2.0)) * 0.6 + noise(vec2(slant * 7.3 - clock * 0.028, 6.0)) * 0.4;
	color += vec3(0.055, 0.180, 0.200) * pow(shafts, 2.2) * smoothstep(0.15, 1.10, p.y);
	for (int i = 0; i < 2; i++) {
		float f = float(i);
		vec2 b = vec2(p.x + 0.02 * sin(p.y * 7.0 + clock * 0.4), p.y - clock * (0.018 + 0.008 * f)) * (4.0 + 3.0 * f) + f * 13.0;
		vec2 cell = floor(b);
		float h = hash(cell);
		if (h > 0.84) {
			float d = length(fract(b) - vec2(0.25 + 0.5 * hash(cell + 4.0), 0.25 + 0.5 * hash(cell + 8.0)));
			float r = 0.05 + 0.10 * hash(cell + 2.0);
			color += vec3(0.10, 0.27, 0.29) * (smoothstep(0.030, 0.0, abs(d - r)) + 0.35 * smoothstep(r, 0.0, d)) * 0.40;
		}
	}
	return color;
}

void fragment() {
	COLOR = finish(paint(place(UV)));
}
