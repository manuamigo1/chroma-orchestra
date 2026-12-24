shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Clásica: un caracol cuya concha es la voluta de un violín.
#include "res://shaders/scenes/card_base.gdshaderinc"

const float HERO_DEPTH = 0.30;
const vec2 FACE = vec2(-0.30, -0.12);
const float EYE_GAP = 0.125;
const float SHINE = 0.80;
const vec2 SHELL = vec2(0.20, 0.16);
const float SHELL_R = 0.47;

float head(vec2 p) {
	float w = 0.030 * sin(clock * 1.5);
	float d = ball(p, -0.30, -0.13, 0.32);
	for (int i = 0; i < 2; i++) { // Cuernecitos, con la punta redonda
		float f = float(i) * 2.0 - 1.0;
		vec2 tip = vec2(-0.32 + f * 0.17 + w * (1.0 + 0.4 * f), 0.37 + 0.03 * f);
		vec2 root = vec2(-0.31 + f * 0.10, 0.08);
		vec2 t = tip - root;
		float along = clamp(dot(p - root, t) / dot(t, t), 0.0, 1.0);
		d = blend(d, length(p - root - t * along) - 0.036, 0.08);
		d = blend(d, length(p - tip) - 0.066, 0.05);
	}
	return d;
}

float foot(vec2 p) {
	vec2 t = vec2(1.04, -0.10); // Se afina hacia la cola
	vec2 q = p - vec2(-0.34, -0.38);
	float along = clamp(dot(q, t) / dot(t, t), 0.0, 1.0);
	float ripple = 0.012 * sin(p.x * 11.0 - clock * 1.5);
	return length(q - t * along + vec2(0.0, ripple)) - mix(0.165, 0.055, along * along);
}

float hero(vec2 p) {
	return min(blend(head(p), foot(p), 0.22), length(p - SHELL) - SHELL_R);
}

vec3 paint(vec2 p, vec3 color, float px) {
	vec2 q = p - SHELL;
	float r = length(q) + 1e-4;
	float skin = blend(head(p), foot(p), 0.22);
	// La concha queda detrás del cuerpo y recibe su sombra.
	float light = dot(normalize(vec3(q / SHELL_R, sqrt(max(1.0 - r * r / (SHELL_R * SHELL_R), 0.0)) + 0.15)),
			normalize(vec3(-0.40, 0.72, 0.62)));
	vec3 shell = mix(vec3(0.66, 0.27, 0.13), vec3(1.0, 0.77, 0.40), smoothstep(-0.30, 0.65, light));
	shell = mix(shell, vec3(1.0, 0.95, 0.80), smoothstep(0.55, 1.0, light) * 0.75);
	const float GROWTH = 0.62; // Espiral logarítmica: cada vuelta crece lo mismo
	float turn = fract(log(r / SHELL_R) / GROWTH + atan(q.y, q.x) / TAU + 0.02 * sin(clock * 0.8));
	float groove = min(turn, 1.0 - turn) * GROWTH * r;
	float eye = r - 0.062;
	shell = mix(shell, shell * vec3(0.52, 0.34, 0.34), fill(groove - 0.013 - 0.020 * r, px * 1.5) * step(0.0, eye));
	shell += vec3(0.30, 0.24, 0.14) * smoothstep(0.075, 0.02, abs(turn - 0.24) * GROWTH * r) * smoothstep(0.0, 0.7, light);
	shell = mix(shell, vec3(1.0, 0.88, 0.60), fill(eye, px));
	shell *= 1.0 - 0.42 * smoothstep(0.12, 0.0, skin);
	return mix(color, shell, fill(-skin, px) * fill(r - SHELL_R - 0.01, px));
}

vec3 back(vec2 p, float px) {
	vec3 color = mix(sky_bottom, sky_top, smoothstep(-1.0, 1.0, p.y));
	vec2 c = p + vec2(0.0, 0.05);
	color += body * exp(-2.4 * dot(c, c)) * (0.20 + 0.14 * max(active, hover));
	for (int i = 0; i < 5; i++) { // Cinco hebras al viento, como un pentagrama
		float f = float(i) - 2.0;
		float y = 0.52 + f * 0.105 + 0.16 * sin(p.x * 2.1 + clock * 0.45) + 0.02 * f * sin(p.x * 3.0 - clock * 0.3);
		color = mix(color, vec3(0.92, 1.0, 0.78), fill(abs(p.y - y) - 0.007, px) * 0.42);
	}
	for (int i = 0; i < 6; i++) { // Gotas de luz que las recorren
		float f = float(i);
		float x = fract(clock * (0.030 + 0.012 * hash(f)) + spread(f)) * 2.4 - 1.2;
		float line = floor(hash(f + 5.0) * 5.0) - 2.0;
		float y = 0.52 + line * 0.105 + 0.16 * sin(x * 2.1 + clock * 0.45) + 0.02 * line * sin(x * 3.0 - clock * 0.3);
		color = mix(color, vec3(1.0, 0.90, 0.58), dot_at(p, vec2(x, y), 0.040, px));
		color += vec3(1.0, 0.78, 0.36) * exp(-length(p - vec2(x, y)) * 13.0) * 0.40;
	}
	return color;
}

vec4 front(vec2 p, float px) {
	float far = p.y + 0.66 - 0.07 * cos((p.x - 0.35) * 3.0);
	float near = p.y + 0.90 - 0.09 * cos((p.x + 0.45) * 2.6);
	vec3 far_color = mix(vec3(0.04, 0.30, 0.24), vec3(0.42, 0.76, 0.34), smoothstep(-0.28, 0.0, far));
	vec3 near_color = mix(vec3(0.02, 0.16, 0.17), vec3(0.14, 0.50, 0.32), smoothstep(-0.26, 0.0, near));
	return vec4(mix(far_color, near_color, fill(near, px)), fill(min(far, near), px));
}

#include "res://shaders/scenes/card_body.gdshaderinc"
