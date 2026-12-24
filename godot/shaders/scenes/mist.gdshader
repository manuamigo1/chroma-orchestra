shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Bruma: una nube entre bancos de niebla que derivan.
#include "res://shaders/scenes/card_base.gdshaderinc"

const float HERO_DEPTH = 0.40;
const vec2 FACE = vec2(0.0, 0.02);
const float EYE_GAP = 0.16;
const float SHINE = 0.35;

float hero(vec2 p) {
	float b = 0.015 * sin(clock * 1.6);
	float d = ball(p, 0.0, 0.14 + b, 0.40);
	d = blend(d, ball(p, -0.40, -0.10 - b, 0.27), 0.10);
	d = blend(d, ball(p, 0.42, -0.08 + b, 0.29), 0.10);
	return blend(d, rounded_box(p - vec2(0.0, -0.18), vec2(0.62, 0.19), 0.19), 0.24);
}

vec3 paint(vec2 p, vec3 color, float px) {
	return color;
}

// Banco de niebla: una fila de bultos redondos sobre una base llena.
float bank(vec2 p, float width, float radius) {
	float u = (fract(p.x / width) - 0.5) * width;
	return min(length(vec2(u, p.y)) - radius, p.y);
}

vec3 back(vec2 p, float px) {
	vec3 color = mix(sky_bottom, sky_top, smoothstep(-1.0, 1.0, p.y));
	vec2 c = p + vec2(0.0, 0.05);
	color += body * exp(-2.4 * dot(c, c)) * (0.22 + 0.16 * max(active, hover));
	color = mix(color, vec3(0.82, 0.94, 0.98), dot_at(p, vec2(0.52, 0.66), 0.17, px * 2.0) * 0.55);
	for (int j = 0; j < 2; j++) {
		float f = float(j);
		vec2 q = vec2(p.x + clock * (0.05 + 0.03 * f) * (f * 2.0 - 1.0) + f * 0.3,
				p.y + 0.09 + 0.50 * f - 0.05 * sin(clock * 0.5 + f));
		color = mix(color, vec3(0.52, 0.72, 0.80), smoothstep(0.05, -0.05, bank(q, 0.62, 0.33)) * (0.30 + 0.12 * f));
	}
	return color;
}

vec4 front(vec2 p, float px) {
	float d = bank(p + vec2(-clock * 0.07, 0.91), 0.50, 0.27);
	vec3 color = mix(vec3(0.66, 0.83, 0.90), vec3(0.90, 0.98, 1.0), smoothstep(-0.12, 0.0, d));
	return vec4(color, fill(d, px * 2.0) * 0.80);
}

#include "res://shaders/scenes/card_body.gdshaderinc"
