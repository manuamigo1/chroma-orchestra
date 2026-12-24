shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Jazz: un club a media luz. Humo que se riza en un foco cálido y lámparas desenfocadas al fondo.
#include "res://shaders/backgrounds/background_base.gdshaderinc"

vec3 paint(vec2 p) {
	vec3 color = mix(vec3(0.062, 0.022, 0.062), vec3(0.030, 0.020, 0.078), p.y);
	for (int i = 0; i < 7; i++) { // Lámparas
		float f = float(i);
		vec2 at = vec2((0.08 + 0.14 * f) * aspect, 0.64 + 0.17 * (hash(vec2(f, 3.0)) - 0.5) + 0.006 * sin(clock * 0.2 + f));
		float d = length(p - at);
		float r = 0.035 + 0.030 * hash(vec2(f, 8.0));
		vec3 lamp = mix(vec3(0.30, 0.15, 0.05), vec3(0.17, 0.10, 0.27), step(0.5, hash(vec2(f, 5.0))));
		float glow = 0.75 + 0.25 * sin(clock * (0.23 + 0.05 * f) + f * 2.0);
		color += lamp * (0.32 * smoothstep(r, r * 0.62, d) + 0.42 * exp(-d * 11.0)) * glow;
	}
	vec2 beam = p - vec2(0.62 * aspect, 1.15); // El foco, de arriba abajo
	float spot = exp(-pow(beam.x / (0.10 + 0.34 * max(-beam.y, 0.0)), 2.0)) * smoothstep(1.30, 0.25, -beam.y);
	vec2 q = vec2(p.x * 1.5, p.y * 1.1 - clock * 0.022);
	vec2 curl = vec2(fbm(q + clock * 0.010), fbm(q + vec2(5.2, 1.3) - clock * 0.008));
	float smoke = smoothstep(0.30, 0.72, fbm(q * 1.2 + 2.6 * curl));
	color += vec3(0.125, 0.068, 0.082) * smoke * (0.40 + 0.75 * spot);
	color += vec3(0.070, 0.036, 0.028) * spot;
	return color;
}

void fragment() {
	COLOR = finish(paint(place(UV)));
}
