shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Pop: una palomita de maíz que asoma de su cubilete.
#include "res://shaders/scenes/card_base.gdshaderinc"

const float HERO_DEPTH = 0.24;
const vec2 FACE = vec2(0.0, 0.08);
const float EYE_GAP = 0.15;
const float SHINE = 0.70;

float hero(vec2 p) {
	float b = 0.012 * sin(clock * 1.9);
	float d = ball(p, 0.0, 0.06, 0.36);
	d = blend(d, ball(p, -0.38, 0.13 + b, 0.215), 0.07);
	d = blend(d, ball(p, 0.39, 0.10 - b, 0.225), 0.07);
	d = blend(d, ball(p, -0.24, 0.42 - b, 0.215), 0.07);
	d = blend(d, ball(p, 0.23, 0.44 + b, 0.235), 0.07);
	d = blend(d, ball(p, -0.01, 0.58 + b, 0.165), 0.07);
	return blend(d, rounded_box(p - vec2(0.0, -0.38), vec2(0.42, 0.34), 0.20), 0.10);
}

vec3 paint(vec2 p, vec3 color, float px) {
	// Pliegues entre los copos y un toque de caramelo.
	float fold = 0.0;
	fold = max(fold, smoothstep(0.050, 0.0, abs(length(p - vec2(-0.24, 0.42)) - 0.215)) * smoothstep(0.42, 0.24, p.y));
	fold = max(fold, smoothstep(0.050, 0.0, abs(length(p - vec2(0.23, 0.44)) - 0.235)) * smoothstep(0.44, 0.24, p.y));
	fold = max(fold, smoothstep(0.045, 0.0, abs(length(p - vec2(-0.38, 0.13)) - 0.215)) * smoothstep(-0.34, -0.20, p.x));
	fold = max(fold, smoothstep(0.045, 0.0, abs(length(p - vec2(0.39, 0.10)) - 0.225)) * smoothstep(0.34, 0.20, p.x));
	color = mix(color, mix(shade, body, 0.35), fold * 0.42);
	return mix(color, vec3(1.0, 0.80, 0.36), exp(-dot(p - vec2(0.05, 0.60), p - vec2(0.05, 0.60)) * 34.0) * 0.55);
}

float flake(vec2 p, float r) {
	float d = length(p) - r * 0.72;
	for (int i = 0; i < 4; i++) {
		float a = float(i) * TAU / 4.0 + 0.4;
		d = min(d, length(p - vec2(cos(a), sin(a)) * r * 0.70) - r * 0.56);
	}
	return d;
}

vec3 back(vec2 p, float px) {
	vec3 color = mix(sky_bottom, sky_top, smoothstep(-1.0, 1.0, p.y));
	vec2 c = p + vec2(0.0, 0.05);
	float ray = cos((atan(p.x, p.y + 0.55) + clock * 0.05) * 14.0); // Rayos de cartel
	color = mix(color, color * 1.45 + 0.03, smoothstep(-0.12, 0.12, ray) * smoothstep(-0.9, 0.6, p.y) * 0.55);
	color += body * exp(-2.4 * dot(c, c)) * (0.16 + 0.14 * max(active, hover));
	for (int i = 0; i < 7; i++) { // Palomitas que saltan
		float f = float(i);
		float life = fract(clock * (0.11 + 0.05 * hash(f + 1.0)) + spread(f));
		float side = (fract(f * 0.618 + 0.12) * 2.0 - 1.0);
		vec2 q = p - vec2(side * (0.35 + 0.62 * life), -0.55 + 5.6 * life * (1.0 - life) * (0.82 + 0.36 * hash(f + 4.0)));
		float a = clock * (hash(f) * 2.0 - 1.0) * 1.6 + f;
		q = vec2(cos(a) * q.x - sin(a) * q.y, sin(a) * q.x + cos(a) * q.y);
		float size = 0.070 + 0.030 * hash(f + 7.0);
		vec3 corn = mix(vec3(1.0, 0.72, 0.30), vec3(1.0, 0.97, 0.88), smoothstep(-size, size * 0.6, q.y + q.x * 0.4));
		color = mix(color, corn, fill(flake(q, size), px));
	}
	return color;
}

vec4 front(vec2 p, float px) {
	float y = p.y + 0.36;
	float half_width = 0.60 + 0.16 * y; // Más estrecho abajo
	float u = p.x / half_width;
	float scallop = 0.035 * abs(cos(u * PI * 3.5));
	float d = max(y - scallop, abs(p.x) - half_width);
	float band = cos(u * PI * 7.0);
	vec3 color = mix(vec3(1.0, 0.97, 0.94), vec3(0.96, 0.10, 0.42), smoothstep(-0.10, 0.10, band));
	color *= 1.0 - 0.42 * pow(abs(u), 3.0); // Redondez
	color *= 0.80 + 0.20 * smoothstep(-0.75, 0.0, y);
	color = mix(color, vec3(1.0), smoothstep(0.030, 0.0, abs(y - scallop + 0.030) - 0.012) * 0.65);
	color += 0.10 * exp(-pow((u + 0.45) * 5.0, 2.0));
	return vec4(clamp(color, 0.0, 1.0), fill(d, px));
}

#include "res://shaders/scenes/card_body.gdshaderinc"
