shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Jazz: un gato trasnochador que asoma tras las teclas, con la luna detrás.
#include "res://shaders/scenes/card_base.gdshaderinc"

const float HERO_DEPTH = 0.36;
const vec2 FACE = vec2(0.0, 0.02);
const float EYE_GAP = 0.18;
const float SHINE = 0.70;

float ear(vec2 p, float grow) {
	float w = 0.020 * sin(clock * 1.3 + sign(p.x) * 0.8);
	p.x = abs(p.x);
	float d = ball(p, 0.29, 0.33, 0.135 + grow);
	return blend(d, ball(p, 0.385 + w, 0.575, 0.040 + grow), 0.42);
}

float limb(vec2 p, vec2 a, vec2 b, float r) {
	vec2 t = b - a;
	return length(p - a - t * clamp(dot(p - a, t) / dot(t, t), 0.0, 1.0)) - r;
}

float hero(vec2 p) {
	float d = length((p - vec2(0.0, 0.03)) * vec2(0.88, 1.0)) - 0.43;
	d = blend(d, ear(p, 0.0), 0.10);
	d = blend(d, rounded_box(p - vec2(0.0, -0.56), vec2(0.40, 0.34), 0.28), 0.16);
	float s = sin(clock * 1.1); // La cola marca el compás a su aire
	vec2 bend = vec2(0.67 + 0.01 * s, -0.40);
	vec2 mid = vec2(0.72 + 0.04 * s, -0.16);
	float tail = blend(limb(p, vec2(0.36, -0.56), bend, 0.072), limb(p, bend, mid, 0.074), 0.06);
	tail = blend(tail, limb(p, mid, vec2(0.62 + 0.09 * s, 0.03), 0.082), 0.06);
	return blend(d, tail, 0.08);
}

vec3 paint(vec2 p, vec3 color, float px) {
	vec2 q = vec2(abs(p.x), p.y);
	color = mix(color, vec3(1.0, 0.60, 0.42), fill(ear(p, -0.062) + 0.01, px * 3.0) * smoothstep(0.32, 0.46, p.y) * 0.85);
	float muzzle = blend(ball(q, 0.062, -0.060, 0.092), ball(p, 0.0, -0.095, 0.080), 0.05); // Hocico claro
	color = mix(color, vec3(1.0, 0.96, 0.95), fill(muzzle, px * 2.0) * 0.92);
	float nose = length((p - vec2(0.0, 0.022)) * vec2(0.80, 1.15)) - 0.028;
	color = mix(color, vec3(1.0, 0.42, 0.50), fill(nose, px));
	float stripes = 1.0; // Tres rayas en la frente
	for (int i = 0; i < 3; i++) {
		float f = float(i) - 1.0;
		stripes = min(stripes, rounded_box(p - vec2(f * 0.095, 0.34 - 0.03 * abs(f)), vec2(0.020, 0.070 - 0.015 * abs(f)), 0.020));
	}
	color = mix(color, shade, fill(stripes, px) * 0.75);
	for (int i = 0; i < 2; i++) { // Bigotes
		float f = float(i);
		float y = -0.085 - 0.065 * f - (q.x - 0.25) * (0.02 + 0.22 * f) + 0.010 * sin(clock * 1.3);
		color = mix(color, vec3(1.0), fill(abs(q.y - y) - 0.007, px) * step(0.255, q.x) * step(q.x, 0.43) * 0.70);
	}
	return color;
}

vec3 back(vec2 p, float px) {
	vec3 color = mix(sky_bottom, sky_top, smoothstep(-1.0, 0.8, p.y));
	vec2 m = p - vec2(-0.30, 0.42);
	color += vec3(1.0, 0.55, 0.15) * exp(-length(m) * 2.6) * (0.50 + 0.20 * max(active, hover));
	vec3 moon = mix(vec3(1.0, 0.60, 0.20), vec3(1.0, 0.88, 0.52), smoothstep(-0.4, 0.5, m.y - m.x));
	color = mix(color, moon, fill(length(m) - 0.47, px));
	for (int i = 0; i < 7; i++) { // Estrellas
		float f = float(i) + 3.0;
		vec2 at = vec2(0.28 + 0.66 * hash(f), 0.25 + 0.80 * hash(f + 11.0));
		color = mix(color, vec3(1.0, 0.92, 0.75), dot_at(p, at, 0.014 + 0.014 * hash(f + 2.0), px)
				* (0.60 + 0.35 * sin(clock * 1.4 + f * 2.1)));
	}
	for (int i = 0; i < 5; i++) { // Tejados con alguna ventana encendida
		float f = float(i);
		vec2 q = p - vec2(-0.84 + f * 0.42, -0.62 + 0.24 * hash(f + 6.0));
		color = mix(color, vec3(0.13, 0.08, 0.27), fill(rounded_box(q, vec2(0.205, 0.44), 0.03), px));
		vec2 w = abs(q - vec2(0.03, 0.27)) - vec2(0.030, 0.042);
		float lit = 0.55 + 0.45 * sin(clock * 0.5 + f * 2.4);
		color = mix(color, vec3(1.0, 0.76, 0.34), fill(max(w.x, w.y), px) * lit);
	}
	return color;
}

vec4 front(vec2 p, float px) {
	float top = -0.70;
	float d = p.y - top;
	float key = fract(p.x * 3.5 + 0.5);
	float n = floor(p.x * 3.5 + 0.5);
	float press = step(0.5, fract(clock * 0.35 + hash(n + 9.0))) * 0.10 * max(active, queued);
	vec3 color = mix(vec3(0.80, 0.70, 0.74), vec3(1.0, 0.96, 0.88), smoothstep(-0.42, 0.0, d)) - press;
	color = mix(color, vec3(0.30, 0.18, 0.36), smoothstep(0.045, 0.020, min(key, 1.0 - key)));
	float slot = mod(n + 7.0, 7.0); // Dos y tres teclas negras, como en un piano
	float next = p.x * 3.5 + 0.5 - floor(p.x * 3.5 + 1.0);
	float edge = mod(floor(p.x * 3.5 + 1.0) + 7.0, 7.0);
	float black = max(abs(next) - 0.27, -(p.y + 0.95) * 3.5);
	black = max(black, step(abs(edge - 3.0), 0.1) + step(abs(edge), 0.1));
	color = mix(color, mix(vec3(0.10, 0.05, 0.18), vec3(0.34, 0.24, 0.50), smoothstep(-0.05, 0.0, d)), fill(black, px * 3.5));
	color = mix(color, vec3(0.42, 0.11, 0.28), smoothstep(-0.055, -0.040, d)); // Fieltro
	float a = fill(d, px);
	vec2 q = vec2(abs(p.x) - 0.25, p.y + 0.69 - 0.03 * sin(clock * 2.4) * sign(p.x) * active);
	float paw = length(q * vec2(0.86, 1.0)) - 0.115; // Patitas sobre las teclas
	vec3 fur = mix(mix(shade, body, 0.75), mix(body, vec3(1.0), 0.45), smoothstep(-0.05, 0.10, q.y));
	fur = mix(fur, shade, fill(max(abs(abs(q.x) - 0.040) - 0.007, q.y + 0.035), px) * 0.7);
	color = mix(color, fur, fill(paw, px));
	return vec4(color, max(a, fill(paw, px)));
}

#include "res://shaders/scenes/card_body.gdshaderinc"
