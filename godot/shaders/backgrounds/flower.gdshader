shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Los géneros sin criatura: pétalos del color de su flor que caen despacio.
#include "res://shaders/backgrounds/background_base.gdshaderinc"

vec3 paint(vec2 p) {
	float mist = fbm(p * 1.5 + vec2(clock * 0.014, clock * 0.006));
	vec3 color = mix(sky_bottom * 0.26, sky_top * 0.34, smoothstep(0.0, 0.95, p.y + 0.3 * (mist - 0.5)));
	color += shade * 0.13 * smoothstep(0.42, 0.85, mist);
	for (int i = 0; i < 3; i++) {
		float f = float(i);
		vec2 q = vec2(p.x + 0.05 * sin(clock * 0.21 + p.y * 2.6 + f * 2.0), p.y + clock * (0.016 - 0.004 * f)) * (3.0 + 2.2 * f) + f * 15.0;
		vec2 cell = floor(q);
		float h = hash(cell);
		if (h < 0.62) {
			continue;
		}
		vec2 v = fract(q) - vec2(0.3 + 0.4 * hash(cell + 3.0), 0.3 + 0.4 * hash(cell + 7.0));
		float turn = h * 40.0 + clock * 0.16 * (hash(cell + 9.0) - 0.5);
		v = mat2(vec2(cos(turn), sin(turn)), vec2(-sin(turn), cos(turn))) * v;
		v.x += 0.9 * v.y * v.y; // Curvado y con las dos puntas afiladas, como un pétalo de verdad
		float along = v.y / 0.17;
		float d = abs(v.x) - 0.070 * (1.0 - along * along);
		color += mix(shade, body, 0.45) * (0.20 - 0.05 * f) * smoothstep(0.012, -0.045, d) * step(abs(along), 1.0)
				* (0.75 + 0.35 * along);
	}
	return color;
}

void fragment() {
	COLOR = finish(paint(place(UV)));
}
