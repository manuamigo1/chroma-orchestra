shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Constelación: una estrella de cuatro puntas rodeada por sus compañeras.
#include "res://shaders/scenes/card_base.gdshaderinc"

const float HERO_DEPTH = 0.29;
const vec2 FACE = vec2(0.0, 0.05);
const float EYE_GAP = 0.13;
const float SHINE = 0.80;

const vec2 STARS[5] = { vec2(-0.74, 0.42), vec2(-0.60, -0.50), vec2(0.10, -0.84), vec2(0.70, -0.42), vec2(0.72, 0.62) };

float hero(vec2 p) {
	p -= vec2(0.0, 0.05);
	float r = length(p);
	float a = atan(p.x, p.y + 1e-5) + 0.06 * sin(clock * 0.8);
	float points = pow(0.5 + 0.5 * cos(a * 4.0), 1.5);
	return blend((r - (0.33 + 0.31 * points)) * 0.80, r - 0.38, 0.20);
}

vec3 paint(vec2 p, vec3 color, float px) {
	return color;
}

vec3 back(vec2 p, float px) {
	vec3 color = mix(sky_bottom, sky_top, smoothstep(-1.0, 1.0, p.y));
	vec2 c = p + vec2(0.0, 0.05);
	color += body * exp(-2.4 * dot(c, c)) * (0.22 + 0.16 * max(active, hover));
	for (int i = 0; i < 10; i++) { // Polvo
		float f = float(i) + 20.0;
		vec2 at = vec2(hash(f), hash(f + 31.0) * 1.2) * 2.0 - vec2(1.0, 1.2);
		color = mix(color, vec3(0.85, 0.85, 1.0), dot_at(p, at, 0.013, px) * 0.5);
	}
	float thread = 9.0;
	for (int i = 0; i < 4; i++) {
		vec2 w = STARS[i + 1] - STARS[i];
		float t = clamp(dot(p - STARS[i], w) / dot(w, w), 0.0, 1.0);
		thread = min(thread, length(p - STARS[i] - w * t));
	}
	color = mix(color, vec3(0.70, 0.62, 1.0), fill(thread - 0.010, px) * 0.55);
	for (int i = 0; i < 5; i++) {
		vec2 q = abs(p - STARS[i]) + 1e-5;
		float size = 0.050 + 0.022 * sin(clock * 1.6 + float(i) * 1.9);
		float d = pow(pow(q.x, 0.62) + pow(q.y, 0.62), 1.0 / 0.62) - size * 2.3;
		color = mix(color, vec3(1.0, 0.95, 0.80), fill(d, px * 2.0));
		color += vec3(1.0, 0.80, 0.45) * exp(-length(q) * 11.0) * 0.45;
	}
	return color;
}

vec4 front(vec2 p, float px) {
	return vec4(0.0);
}

#include "res://shaders/scenes/card_body.gdshaderinc"
