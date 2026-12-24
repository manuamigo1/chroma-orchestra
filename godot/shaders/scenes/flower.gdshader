shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Escena importada: una flor con sus propios pétalos y colores.
#include "res://shaders/scenes/card_base.gdshaderinc"

const float HERO_DEPTH = 0.17;
const vec2 FACE = vec2(0.0, 0.05);
const float EYE_GAP = 0.115;
const float SHINE = 0.80;
const vec2 HEART = vec2(0.0, 0.06);

float hero(vec2 p) {
	p -= HEART;
	float r = length(p);
	float wedge = TAU / petals;
	float a = atan(p.x, p.y + 1e-5) + 0.10 * sin(clock * 0.6 + flower_seed);
	a = mod(a + wedge * 0.5, wedge) - wedge * 0.5;
	float petal = length(vec2(sin(a), cos(a)) * r - vec2(0.0, 0.40)) - min(0.215, 0.39 * sin(wedge * 0.5));
	return blend(petal, r - 0.34, 0.05);
}

vec3 paint(vec2 p, vec3 color, float px) {
	float d = length(p - HEART) - 0.285;
	color *= 1.0 - 0.28 * smoothstep(0.07, 0.0, d); // Sombra del centro sobre los pétalos
	vec3 heart = mix(vec3(1.0, 0.93, 0.72), vec3(1.0), smoothstep(-0.3, 0.4, p.y - p.x) * 0.6);
	heart = mix(heart, heart * vec3(0.95, 0.74, 0.55), smoothstep(-0.12, 0.0, d) * 0.6);
	return mix(color, heart, fill(d, px));
}

vec3 back(vec2 p, float px) {
	vec3 color = mix(sky_bottom, sky_top, smoothstep(-1.0, 1.0, p.y));
	vec2 c = p + vec2(0.0, 0.05);
	color += body * exp(-2.4 * dot(c, c)) * (0.22 + 0.16 * max(active, hover));
	float r = length(p - HEART);
	color += body * smoothstep(0.0, 1.0, cos(r * 17.0 - clock * 0.9)) * exp(-r * 1.9) * 0.12;
	for (int i = 0; i < 7; i++) { // Polen
		float f = float(i);
		float w = clock * (0.10 + 0.05 * hash(f + flower_seed)) + f * 0.9;
		vec2 q = vec2(cos(w), sin(w) * 1.15) * (0.74 + 0.12 * hash(f + flower_seed + 4.0));
		color = mix(color, mix(body, vec3(1.0), 0.55), dot_at(p, q, 0.022 + 0.02 * hash(f + flower_seed + 8.0), px));
		color += body * exp(-length(p - q) * 14.0) * 0.25;
	}
	return color;
}

vec4 front(vec2 p, float px) {
	return vec4(0.0);
}

#include "res://shaders/scenes/card_body.gdshaderinc"
