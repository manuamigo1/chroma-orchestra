shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Alba: el sol asoma tras las colinas.
#include "res://shaders/scenes/card_base.gdshaderinc"

const float HERO_DEPTH = 0.40;
const vec2 FACE = vec2(0.0, 0.16);
const float EYE_GAP = 0.16;
const float SHINE = 0.80;

float hero(vec2 p) {
	return length(p - vec2(0.0, 0.06)) - 0.50;
}

vec3 paint(vec2 p, vec3 color, float px) {
	return color;
}

vec3 back(vec2 p, float px) {
	vec3 color = mix(sky_bottom, sky_top, smoothstep(-1.0, 1.0, p.y));
	vec2 c = p + vec2(0.0, 0.05);
	color += body * exp(-2.4 * dot(c, c)) * (0.22 + 0.16 * max(active, hover));
	vec2 q = p - vec2(0.0, 0.06);
	float r = length(q);
	float rays = cos((atan(q.y, q.x) + clock * 0.12) * 10.0);
	color = mix(color, vec3(1.0, 0.80, 0.58), smoothstep(-0.1, 0.35, rays)
			* smoothstep(0.56, 0.62, r) * smoothstep(1.5, 0.6, r) * 0.26);
	for (int i = 0; i < 5; i++) { // Últimas estrellas
		float f = float(i);
		vec2 at = vec2(-0.72 + f * 0.36, 0.88 + 0.13 * sin(f * 2.6));
		color = mix(color, vec3(1.0, 0.93, 0.95), dot_at(p, at, 0.020 + 0.014 * hash(f), px)
				* (0.55 + 0.35 * sin(clock * 1.2 + f * 2.0)));
	}
	return color;
}

vec4 front(vec2 p, float px) {
	float far = p.y + 0.36 - 0.13 * cos((p.x + 0.30) * 2.7);
	float near = p.y + 0.66 - 0.14 * cos((p.x - 0.45) * 2.9);
	vec3 far_color = mix(vec3(0.60, 0.25, 0.62), vec3(1.0, 0.58, 0.60), smoothstep(-0.30, 0.0, far));
	vec3 near_color = mix(vec3(0.22, 0.12, 0.42), vec3(0.52, 0.28, 0.70), smoothstep(-0.42, 0.0, near));
	return vec4(mix(far_color, near_color, fill(near, px)), fill(min(far, near), px));
}

#include "res://shaders/scenes/card_body.gdshaderinc"
