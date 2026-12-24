shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Folk: el último resplandor tras las colinas, con semillas que se lleva el aire.
#include "res://shaders/backgrounds/background_base.gdshaderinc"

vec3 paint(vec2 p) {
	float air = fbm(vec2(p.x * 0.9 - clock * 0.010, p.y * 3.2 + clock * 0.004));
	vec3 color = mix(vec3(0.160, 0.060, 0.090), vec3(0.042, 0.026, 0.098), smoothstep(0.05, 0.85, p.y + 0.16 * (air - 0.5)));
	vec2 sun = (p - vec2(0.68 * aspect, 0.20)) * vec2(0.62, 1.0);
	color += vec3(0.200, 0.085, 0.050) * exp(-dot(sun, sun) * 7.0) * (0.90 + 0.10 * sin(clock * 0.21));
	color += vec3(0.115, 0.045, 0.066) * smoothstep(0.42, 0.80, air) * smoothstep(1.0, 0.25, p.y);
	for (int i = 0; i < 3; i++) { // Colinas, de lejos a cerca
		float f = float(i);
		float x = p.x + clock * 0.0012 * (f + 1.0);
		float hill = 0.25 - 0.075 * f + 0.045 * sin(x * (1.6 + 0.7 * f) + f * 2.4) + 0.020 * sin(x * (3.9 + f) + f);
		color = mix(color, mix(vec3(0.100, 0.038, 0.078), vec3(0.030, 0.014, 0.042), f * 0.5),
				smoothstep(0.006, -0.006, p.y - hill) * 0.92);
	}
	for (int i = 0; i < 2; i++) { // Semillas
		float f = float(i);
		vec2 q = vec2(p.x - clock * (0.014 + 0.006 * f), p.y + 0.030 * sin(p.x * 3.0 + clock * 0.22 + f * 3.0)) * (4.5 + 3.5 * f) + f * 19.0;
		vec2 cell = floor(q);
		if (hash(cell) > 0.70) {
			float d = length(fract(q) - vec2(0.25 + 0.5 * hash(cell + 3.0), 0.25 + 0.5 * hash(cell + 7.0)));
			float glow = 0.55 + 0.45 * sin(clock * 0.5 + hash(cell + 1.0) * 30.0);
			color += vec3(0.50, 0.33, 0.21) * (exp(-d * d * 1100.0) + 0.16 * exp(-d * d * 60.0)) * glow * (0.75 - 0.2 * f);
		}
	}
	return color;
}

void fragment() {
	COLOR = finish(paint(place(UV)));
}
