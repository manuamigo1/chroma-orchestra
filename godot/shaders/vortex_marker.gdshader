shader_type canvas_item;
render_mode unshaded, blend_add;

// Dibujo tenue de un remolino: dos brazos en espiral y un núcleo que se puede agarrar.
instance uniform float spin = 0.0;    // rad
instance uniform float tightness = 0.0; // [0, 1]
instance uniform float level = 1.0;
instance uniform float radius = 170.0; // px

const vec3 ARM_COLOR = vec3(0.55, 0.62, 1.0);
const vec3 CORE_COLOR = vec3(1.0, 0.86, 0.66);
const float CORE_RADIUS = 7.0; // px

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float arms = 0.5 + 0.5 * cos(2.0 * (atan(p.y, p.x) - spin + (3.0 + 2.5 * tightness) * r));
	arms = pow(arms, 6.0) * smoothstep(0.05, 0.25, r) * max(1.0 - r, 0.0);
	float core = exp(-pow(r * radius / CORE_RADIUS, 2.0));
	vec3 light = ARM_COLOR * arms * 0.40 + CORE_COLOR * core * (0.7 + 0.6 * tightness);
	COLOR = vec4(light * level, 1.0);
}
