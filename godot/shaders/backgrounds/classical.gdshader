shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Clásica: claro de bosque de noche. Rayos que se filtran entre las hojas y polen quieto.
#include "res://shaders/backgrounds/background_base.gdshaderinc"

vec3 paint(vec2 p) {
	vec3 color = mix(vec3(0.012, 0.040, 0.034), vec3(0.018, 0.066, 0.050), p.y);
	vec2 origin = p - vec2(0.30 * aspect, 1.35); // Los rayos salen de fuera del lienzo
	float angle = atan(origin.x, -origin.y);
	float rays = noise(vec2(angle * 7.0 + clock * 0.018, 1.0)) * 0.62 + noise(vec2(angle * 17.0 - clock * 0.026, 5.0)) * 0.38;
	color += vec3(0.090, 0.180, 0.085) * pow(rays, 2.4) * smoothstep(1.85, 0.35, length(origin)) * 1.55;
	for (int i = 0; i < 2; i++) { // Hojas en sombra: manchas redondas que se mecen
		float f = float(i);
		vec2 q = p * (2.3 + 1.5 * f) + vec2(0.10 * sin(clock * 0.17 + f + p.y * 2.0), 0.05 * sin(clock * 0.13 + p.x));
		float leaves = smoothstep(0.50, 0.62, fbm(q * 1.5 + f * 9.0));
		float frame = smoothstep(0.32, 1.05, length((p / vec2(aspect, 1.0) - vec2(0.5, 0.42)) * vec2(1.5, 1.7)));
		color *= 1.0 - 0.62 * leaves * frame;
	}
	for (int i = 0; i < 2; i++) { // Polen
		float f = float(i);
		vec2 q = vec2(p.x + 0.020 * sin(clock * 0.19 + p.y * 5.0), p.y + clock * (0.006 - 0.003 * f)) * (6.0 + 5.0 * f) + f * 23.0;
		vec2 cell = floor(q);
		if (hash(cell) > 0.72) {
			float d = length(fract(q) - vec2(0.2 + 0.6 * hash(cell + 3.0), 0.2 + 0.6 * hash(cell + 7.0)));
			float glow = pow(0.5 + 0.5 * sin(clock * 0.42 + hash(cell + 1.0) * 40.0), 2.0);
			color += vec3(0.40, 0.42, 0.17) * (exp(-d * d * 900.0) + 0.14 * exp(-d * d * 60.0)) * glow * (0.85 - 0.25 * f);
		}
	}
	return color;
}

void fragment() {
	COLOR = finish(paint(place(UV)));
}
