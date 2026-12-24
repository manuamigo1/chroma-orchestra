shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Pop: globos de luz desenfocados que flotan hacia arriba entre rosa y azul.
#include "res://shaders/backgrounds/background_base.gdshaderinc"

vec3 paint(vec2 p) {
	float drift = noise(p * 1.1 + vec2(clock * 0.022, -clock * 0.013));
	vec3 color = mix(vec3(0.080, 0.020, 0.090), vec3(0.018, 0.042, 0.115), smoothstep(0.15, 0.90, p.y * 0.75 + 0.45 * drift - 0.08));
	for (int i = 0; i < 3; i++) {
		float f = float(i);
		vec2 q = vec2(p.x + 0.035 * sin(clock * 0.14 + p.y * 2.0 + f * 2.0), p.y - clock * (0.010 + 0.005 * f)) * (1.9 + 1.5 * f) + f * 11.0;
		vec2 cell = floor(q);
		float h = hash(cell);
		if (h < 0.42) {
			continue;
		}
		float d = length(fract(q) - vec2(0.36 + 0.28 * hash(cell + 3.0), 0.36 + 0.28 * hash(cell + 7.0)));
		float r = 0.15 + 0.17 * hash(cell + 2.0);
		float pick = hash(cell + 5.0);
		vec3 tint = pick < 0.45 ? vec3(0.250, 0.060, 0.160) : (pick < 0.80 ? vec3(0.050, 0.140, 0.245) : vec3(0.215, 0.165, 0.060));
		float glow = 0.70 + 0.30 * sin(clock * 0.3 + h * 50.0) + 0.10 * beat_pulse;
		color += tint * glow * (0.62 - 0.13 * f)
				* (smoothstep(r, r * 0.72, d) * 0.55 + 0.38 * smoothstep(0.030, 0.0, abs(d - r * 0.88)));
	}
	return color;
}

void fragment() {
	COLOR = finish(paint(place(UV)));
}
