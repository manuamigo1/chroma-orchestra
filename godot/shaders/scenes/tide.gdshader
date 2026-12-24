shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Marea: una medusa luminosa sobre dos olas.
#include "res://shaders/scenes/card_base.gdshaderinc"

const float HERO_DEPTH = 0.40;
const vec2 FACE = vec2(0.0, 0.10);
const float EYE_GAP = 0.16;
const float SHINE = 0.80;

float hero(vec2 p) {
	float dome = length(p * vec2(0.94, 1.0) - vec2(0.0, 0.08)) - 0.47;
	float hem = p.y + 0.13 + 0.045 * cos(p.x * 15.0 + sin(clock) * 0.3);
	return -blend(-dome, hem, 0.10);
}

vec3 paint(vec2 p, vec3 color, float px) {
	return color;
}

vec3 back(vec2 p, float px) {
	vec3 color = mix(sky_bottom, sky_top, smoothstep(-1.0, 1.0, p.y));
	vec2 c = p + vec2(0.0, 0.05);
	color += body * exp(-2.4 * dot(c, c)) * (0.22 + 0.16 * max(active, hover));
	for (int i = 0; i < 6; i++) { // Burbujas
		float f = float(i);
		float life = fract(clock * (0.06 + 0.03 * hash(f)) + spread(f));
		vec2 q = vec2((fract(f * 0.618 + 0.4) * 2.0 - 1.0) * 0.82 + 0.04 * sin(clock + f), -1.0 + life * 1.7);
		float r = 0.035 + 0.045 * hash(f + 3.0);
		color = mix(color, vec3(0.72, 1.0, 1.0), fill(abs(length(p - q) - r) - 0.008, px) * 0.6 * (1.0 - life));
		color += dot_at(p, q + vec2(-0.35, 0.35) * r, r * 0.22, px) * 0.6 * (1.0 - life);
	}
	for (int i = 0; i < 5; i++) { // Tentáculos, desde debajo de la campana
		float f = float(i) - 2.0;
		float x = f * 0.15 + 0.055 * sin(p.y * 7.0 + clock * 1.8 + f) * smoothstep(0.0, -0.7, p.y + jump);
		float d = abs(p.x - x) - 0.030 * smoothstep(-0.95, -0.1, p.y);
		float reach = step(p.y, 0.06 + jump + 0.10 * active)
				* smoothstep(-0.92 + 0.12 * abs(f), -0.72 + 0.12 * abs(f), p.y);
		color = mix(color, mix(body, vec3(1.0), 0.25), fill(d, px) * reach * 0.85);
		color += body * exp(-max(d, 0.0) * 20.0) * reach * 0.16;
	}
	return color;
}

vec4 front(vec2 p, float px) {
	float far = p.y + 0.70 - 0.055 * sin(p.x * 6.0 + clock * 1.3);
	float near = p.y + 0.90 - 0.055 * sin(p.x * 5.0 - clock * 1.1 + 1.0);
	vec3 far_color = mix(vec3(0.03, 0.34, 0.66), vec3(0.10, 0.70, 0.90), smoothstep(-0.25, 0.0, far));
	far_color = mix(far_color, vec3(0.72, 1.0, 0.98), smoothstep(-0.055, -0.035, far));
	vec3 near_color = mix(vec3(0.02, 0.20, 0.50), vec3(0.04, 0.46, 0.78), smoothstep(-0.25, 0.0, near));
	near_color = mix(near_color, vec3(0.50, 0.96, 1.0), smoothstep(-0.050, -0.032, near));
	float w = fill(near, px);
	return vec4(mix(far_color, near_color, w), fill(far, px) * mix(0.80, 1.0, w));
}

#include "res://shaders/scenes/card_body.gdshaderinc"
