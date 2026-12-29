shader_type canvas_item;
render_mode unshaded, blend_disabled;
// El fondo de día, en cada fotograma: leer lo ya pintado, moverlo un poco y poner encima el grano, que
// está quieto. No calcula ningún ruido nuevo.
#define STILL 0 // 1, la hoja quieta: ni transición ni forma en curso, que es casi siempre (canvas_background.gd)
#include "res://shaders/noise.gdshaderinc"
#include "res://shaders/reveal.gdshaderinc"

uniform sampler2D before : filter_linear, repeat_disable; // Todos en sRGB; el alfa, dónde hay cielo
uniform sampler2D after : filter_linear, repeat_disable;
uniform sampler2D land_before : filter_linear, repeat_disable; // Paisaje pintado, premultiplicado
uniform sampler2D land_after : filter_linear, repeat_disable;
uniform sampler2D land_live : filter_linear, repeat_disable; // La forma que se está dibujando
uniform float live = 0.0;
uniform float has_land = 1.0; // Con la hoja quieta, si hay paisaje pintado
uniform sampler2D clouds : filter_linear, repeat_enable;
uniform vec3 air_before = vec3(0.0); // Vaivén en px, velo de luz y nubes
uniform vec3 air_after = vec3(0.0);
uniform vec3 veil_before = vec3(1.0);
uniform vec3 veil_after = vec3(1.0);
uniform float shown = 1.0; // Qué parte de la mezcla le toca: 0, solo el anterior; 1, la ola; 2, solo el nuevo
uniform float clock = 0.0; // s
uniform float hour = 0.0; // 0, la luz de siempre; 1, la de la sección B: el mismo sitio a otra hora
const vec3 AFTERNOON = vec3(1.0, 0.93, 0.80);

vec3 over(vec3 c, vec4 paint) {
	return paint.rgb + c * (1.0 - paint.a);
}

vec3 world(sampler2D back, vec3 air, vec3 veil, vec2 uv, vec2 px, vec2 sway) {
	vec4 b = texture(back, uv + sway * air.x);
	vec3 c = b.rgb;
	if (air.z > 0.5) {
		vec2 box = vec2(textureSize(clouds, 0)) * size.y / 1440.0;
		for (int i = 0; i < 2; i++) {
			float f = float(i);
			vec2 q = vec2(px.x - clock * (5.0 + 5.0 * f) + 700.0 * f, px.y * (1.0 + 0.25 * f) - 26.0 * f) / box;
			if (q.y > 0.0 && q.y < 1.0) {
				vec4 cloud = texture(clouds, q);
				c = mix(c, cloud.rgb, cloud.a * b.a * (0.70 + 0.25 * f));
			}
		}
	}
	if (air.y > 0.0) {
		float light = 0.62 * noise(px * vec2(0.0026, 0.0046) + vec2(clock * 0.045, 0.0))
				+ 0.38 * noise(px * 0.0085 - vec2(clock * 0.06, clock * 0.02));
		c *= mix(vec3(1.0), veil, air.y * smoothstep(0.36, 0.72, light) * mix(0.45, 1.0, b.a));
	}
	return c;
}

void fragment() {
	vec2 px = UV * size;
	vec2 sway = (vec2(noise(px * 0.0042 + vec2(clock * 0.17, 0.0)), noise(px * 0.0042 + vec2(40.0, clock * 0.14))) - 0.5) * 2.0 / size;
	vec2 lean = UV + sway * 1.6; // El paisaje pintado también respira
#if STILL == 1
	vec3 c = world(after, air_after, veil_after, UV, px, sway);
	if (has_land > 0.5) {
		c = over(c, texture(land_after, lean));
	}
#else
	float f = shown < 0.5 ? 0.0 : (shown > 1.5 ? 1.0 : front(UV));
	vec3 c = vec3(0.0);
	if (f > 0.0) {
		c = over(world(after, air_after, veil_after, UV, px, sway), texture(land_after, lean));
		if (live > 0.5) {
			c = over(c, texture(land_live, lean));
		}
	}
	if (f < 1.0) {
		c = mix(over(world(before, air_before, veil_before, UV, px, sway), texture(land_before, lean)), c, f);
	}
#endif
	c *= mix(vec3(1.0), AFTERNOON, hour * mix(0.65, 1.0, UV.x)); // Entra por un lado
	c *= 1.0 + 0.055 * (0.5 * tooth(px) + 0.5 * tooth(px * 1.9) - 0.55);
	COLOR = vec4(to_linear(clamp(c, 0.0, 1.0)), 1.0);
}
