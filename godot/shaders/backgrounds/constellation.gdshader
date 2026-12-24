shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Techno: polvo de estrellas que titila a destiempo sobre una franja de nebulosa.
#include "res://shaders/backgrounds/background_base.gdshaderinc"

vec3 paint(vec2 p) {
	vec2 s = p - vec2(0.5 * aspect, 0.5);
	float across = s.y + s.x * 0.28 + 0.16 * (fbm(p * 1.6 + clock * 0.012) - 0.5);
	float cloud = fbm(p * 2.4 + vec2(clock * 0.014, -clock * 0.006));
	vec3 color = mix(vec3(0.030, 0.016, 0.075), vec3(0.018, 0.012, 0.050), p.y);
	color += mix(vec3(0.13, 0.06, 0.30), vec3(0.05, 0.09, 0.30), smoothstep(0.3, 0.7, noise(p * 1.7 + 4.0)))
			* exp(-7.0 * across * across) * pow(cloud, 1.4);
	for (int i = 0; i < 3; i++) {
		float f = float(i);
		vec2 q = (p + vec2(clock * 0.0022 * (3.0 - f), 0.0)) * (9.0 + 9.0 * f) + f * 31.0;
		vec2 cell = floor(q);
		float h = hash(cell);
		if (h < 0.66) {
			continue;
		}
		vec2 d = abs(fract(q) - vec2(0.2 + 0.6 * hash(cell + 2.3), 0.2 + 0.6 * hash(cell + 5.9)));
		float twinkle = pow(0.5 + 0.5 * sin(clock * (0.35 + 0.8 * h) + h * 90.0), 5.0);
		float star = exp(-dot(d, d) * 900.0)
				+ 0.5 * twinkle * (exp(-d.x * 60.0 - d.y * 9.0) + exp(-d.y * 60.0 - d.x * 9.0));
		color += star * (0.13 + 0.42 * twinkle + 0.06 * beat_pulse) * (0.85 - 0.2 * f)
				* mix(vec3(0.50, 0.42, 0.85), vec3(0.42, 0.62, 0.90), hash(cell + 1.0));
	}
	vec2 last = vec2(0.0); // Tres constelaciones a tiza
	for (int i = 0; i < 9; i++) {
		float f = float(i);
		vec2 at = vec2((0.06 + 0.11 * f) * aspect, 0.22 + 0.58 * hash(vec2(f, 61.0)));
		if (i % 3 != 0) {
			vec2 w = at - last;
			color += vec3(0.20, 0.17, 0.38) * chalk(length(p - last - w * clamp(dot(p - last, w) / dot(w, w), 0.0, 1.0)), p) * 0.55;
		}
		last = at;
		color += vec3(0.40, 0.36, 0.62) * smoothstep(3.4, 1.6, length(p - at) * height);
	}
	return color;
}

void fragment() {
	COLOR = finish(paint(place(UV)));
}
