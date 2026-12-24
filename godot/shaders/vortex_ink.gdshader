shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Un remolino en papel: la misma espiral de vortex_marker, dibujada a lápiz.
#include "res://shaders/noise.gdshaderinc"

instance uniform float spin = 0.0;    // rad
instance uniform float tightness = 0.0; // [0, 1]
instance uniform float level = 1.0;
instance uniform float radius = 170.0; // px

const vec3 INK = vec3(0.041, 0.028, 0.060); // En lineal

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float arms = 0.5 + 0.5 * cos(2.0 * (atan(p.y, p.x) - spin + (3.0 + 2.5 * tightness) * r));
	float line = smoothstep(0.93, 0.995, arms) * smoothstep(0.05, 0.20, r) * max(1.0 - r, 0.0);
	float wash = pow(arms, 5.0) * smoothstep(0.05, 0.25, r) * max(1.0 - r, 0.0) * 0.16;
	float core = smoothstep(7.5, 6.0, r * radius) * 0.55 + smoothstep(1.6, 0.6, abs(r * radius - 8.5)) * 0.6;
	float a = clamp(max(line * (0.45 + 0.4 * tooth(p * radius)), core) + wash, 0.0, 1.0) * level;
	COLOR = vec4(INK * a, a);
}
