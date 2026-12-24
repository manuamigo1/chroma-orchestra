shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Brasas: una llama gordita sobre el rescoldo.
#include "res://shaders/scenes/card_base.gdshaderinc"

const float HERO_DEPTH = 0.36;
const vec2 FACE = vec2(0.0, -0.10);
const float EYE_GAP = 0.16;
const float SHINE = 0.80;

float hero(vec2 p) {
	float w = 0.045 * sin(clock * 2.1); // La punta va con retraso
	float v = 0.045 * sin(clock * 2.1 - 0.9);
	float d = ball(p, 0.0, -0.14, 0.43);
	d = blend(d, ball(p, -0.05 + w * 0.4, 0.14, 0.31), 0.22);
	d = blend(d, ball(p, -0.02 + w, 0.38, 0.19), 0.30);
	d = blend(d, ball(p, 0.06 + w * 1.4 + v, 0.55, 0.105), 0.26);
	d = blend(d, ball(p, 0.14 + w * 1.6 + v * 2.0, 0.67, 0.04), 0.22);
	float lick = blend(ball(p, 0.36 - v, 0.12, 0.11), ball(p, 0.44 - v * 1.8, 0.27, 0.045), 0.22);
	return blend(d, lick, 0.20);
}

vec3 paint(vec2 p, vec3 color, float px) {
	float heart = length((p - vec2(0.0, -0.20)) * vec2(0.95, 1.05));
	return mix(color, vec3(1.0, 0.86, 0.38), 0.80 * smoothstep(0.36, 0.06, heart));
}

vec3 back(vec2 p, float px) {
	vec3 color = mix(sky_bottom, sky_top, smoothstep(-1.0, 1.0, p.y));
	vec2 c = p + vec2(0.0, 0.05);
	color += body * exp(-2.4 * dot(c, c)) * (0.22 + 0.16 * max(active, hover));
	for (int i = 0; i < 9; i++) { // Pavesas
		float f = float(i);
		float life = fract(clock * (0.07 + 0.06 * hash(f + 2.0)) + spread(f));
		vec2 q = vec2((fract(f * 0.618 + 0.2) * 2.0 - 1.0) * 0.85 + 0.1 * sin(clock * 0.9 + f * 2.0) * life,
				-0.8 + life * 2.0);
		float r = (0.030 + 0.030 * hash(f)) * (1.0 - life * 0.8);
		color = mix(color, vec3(1.0, 0.82, 0.42), dot_at(p, q, r, px) * (1.0 - life * life));
		color += vec3(1.0, 0.35, 0.08) * exp(-length(p - q) * 13.0) * 0.35 * (1.0 - life);
	}
	return color;
}

vec4 front(vec2 p, float px) {
	float d = min(min(ball(p, -0.62, -1.12, 0.42), ball(p, 0.02, -1.24, 0.48)), ball(p, 0.66, -1.14, 0.44));
	vec3 color = mix(vec3(0.30, 0.05, 0.09), vec3(1.0, 0.42, 0.12),
			smoothstep(-0.16, 0.0, d) * (0.62 + 0.14 * sin(clock * 1.3 + p.x * 4.0)));
	color = mix(color, vec3(1.0, 0.78, 0.40), smoothstep(-0.035, -0.008, d) * 0.8);
	return vec4(color, fill(d, px));
}

#include "res://shaders/scenes/card_body.gdshaderinc"
