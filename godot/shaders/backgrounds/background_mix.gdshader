shader_type canvas_item;
render_mode unshaded, blend_disabled;
// El fondo de noche que se ve: los dos biomas, que llegan a baja resolución, el paisaje pintado y, encima,
// la viñeta y el sustrato a resolución completa.
#include "res://shaders/noise.gdshaderinc"
#include "res://shaders/reveal.gdshaderinc"

uniform sampler2D before : filter_linear, repeat_disable; // En lineal
uniform sampler2D after : filter_linear, repeat_disable;
uniform sampler2D land_before : filter_linear, repeat_disable; // En sRGB, premultiplicado
uniform sampler2D land_after : filter_linear, repeat_disable;
uniform sampler2D land_live : filter_linear, repeat_disable; // La forma que se está dibujando
uniform float live = 0.0;
uniform float shown = 1.0; // Como en canvas_day
uniform float clock = 0.0;
uniform float hour = 0.0; // 0, la luz de siempre; 1, la de la sección B: el mismo sitio a otra hora
const vec3 MOONLIGHT = vec3(0.84, 0.98, 1.16);

vec3 over(vec3 c, vec4 paint) {
	return paint.a > 0.0 ? to_linear(clamp(paint.rgb + to_srgb(c) * (1.0 - paint.a), 0.0, 1.0)) : c;
}

void fragment() {
	vec2 px = UV * size;
	vec2 lean = UV + (vec2(noise(px * 0.0042 + vec2(clock * 0.17, 0.0)), noise(px * 0.0042 + vec2(40.0, clock * 0.14))) - 0.5) * 3.2 / size;
	float f = shown < 0.5 ? 0.0 : (shown > 1.5 ? 1.0 : front(UV));
	vec3 color = vec3(0.0);
	if (f > 0.0) {
		color = over(texture(after, UV).rgb, texture(land_after, lean));
		if (live > 0.5) {
			color = over(color, texture(land_live, lean));
		}
	}
	if (f < 1.0) {
		color = mix(over(texture(before, UV).rgb, texture(land_before, lean)), color, f);
	}
	vec2 q = UV - 0.5;
	float light = 1.0 - 0.75 * dot(q, q);
	// Sustrato: fibra y grano fijos, como un papel oscuro.
	float fibre = noise(px * mat2(vec2(0.10, 0.31), vec2(-0.42, 0.13)))
			+ noise(px * mat2(vec2(0.26, -0.07), vec2(0.10, 0.32)));
	light *= 1.0 + 0.09 * (fibre - 1.0) + 0.15 * (hash(floor(px)) - 0.5);
	vec3 moon = mix(vec3(1.0), MOONLIGHT, hour * mix(0.65, 1.0, UV.x)); // Entra por un lado
	COLOR = vec4(color * pow(light * moon, vec3(2.2)), 1.0); // Las proporciones son de sRGB; esto es lineal
}
