shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Jardín: dos ramas de hojas en esquinas opuestas y un pentagrama a lápiz que cruza la hoja.
#include "res://shaders/papers/paper_base.gdshaderinc"

vec3 paint(vec2 p, vec2 px) {
	float aspect = size.x / size.y;
	vec3 c = vec3(0.980, 0.962, 0.905);
	c = stain(c, vec3(0.90, 0.95, 0.80), smoothstep(0.45, 0.8, fbm(p * 1.4 + 3.0)) * 0.7);
	for (int j = 0; j < 5; j++) {
		float y = 0.55 + 0.055 * sin(p.x * 2.1 + 2.4) + 0.02 * sin(p.x * 5.0 - 2.8) + (float(j) - 2.0) * 0.026;
		c = stain(c, vec3(0.62, 0.55, 0.48), pencil((p.y - y) * size.y, 1.1, px) * 0.42);
	}
	for (int s = 0; s < 2; s++) {
		vec2 q = s == 0 ? p : vec2(aspect - p.x, 1.0 - p.y);
		float bough = float(s);
		for (int i = 0; i < 11; i++) {
			float f = float(i);
			float along = f / 10.0;
			float side = mod(f, 2.0) * 2.0 - 1.0;
			vec2 at = vec2(-0.02 + 0.80 * along, 0.02 + 0.13 * sin(along * 2.6 + 0.3) - 0.02 * bough);
			float a = 0.35 - 0.5 * along + side * (0.95 - 0.25 * along) + 0.05 * sin(14.0 + f * 1.7);
			float len = (0.21 - 0.10 * along) * (0.85 + 0.35 * hash(vec2(f, bough)));
			vec2 l = mat2(vec2(cos(a), -sin(a)), vec2(sin(a), cos(a))) * (q - at);
			float x = l.x / len;
			if (x < 0.0 || x > 1.0) {
				continue;
			}
			float w = 0.30 * len * pow(max(sin(PI * pow(x, 0.75)), 0.0), 0.8) * (1.0 + 0.10 * (noise(vec2(x * 9.0, f)) - 0.5));
			float d = abs(l.y) - w;
			float inside = smoothstep(0.0015, -0.0015, d);
			vec3 green = mix(vec3(0.66, 0.82, 0.52), vec3(0.52, 0.74, 0.62), hash(vec2(f, bough + 3.0)));
			c = stain(c, green, inside * (0.42 + 0.45 * blot(px + f * 90.0) + 0.45 * exp(min(d, 0.0) * 130.0)));
			float vein = smoothstep(0.0022, 0.0008, abs(l.y))
					+ 0.6 * smoothstep(0.80, 0.97, sin((x * 11.0 - abs(l.y) / len * 16.0) * PI)) * step(d, -0.002);
			c = stain(c, vec3(0.40, 0.56, 0.40), inside * vein * 0.32);
			c = stain(c, vec3(0.32, 0.45, 0.34), pencil(d * size.y, 1.3, px) * 0.55);
		}
	}
	return c;
}

void fragment() {
	COLOR = finish(paint(place(UV), UV * size), UV);
}
