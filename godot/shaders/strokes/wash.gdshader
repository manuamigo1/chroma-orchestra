shader_type canvas_item;
render_mode unshaded, blend_mul;
// Agua en papel: un cerco de aguada que se ha corrido alrededor del trazo y se ha secado con su borde.
#include "res://shaders/strokes/halo.gdshaderinc"

const vec3 AQUA = vec3(0.25, 0.66, 0.86);

instance uniform vec3 pigment : source_color = vec3(0.17, 0.30, 0.44);

// Cuánto pigmento queda ahí.
float washed() {
	float m = effect.x;
	vec2 px = place + seed * vec2(977.0, 331.0);
	float edge = room_of(17.0, 36.0) * m + 0.9 * swell * activity;
	if (m <= 0.03 || apart >= max(edge + 0.9, 0.52 * edge + 9.5) + 10.0 * m + 2.5) { // La rejilla llega a 64 px y el cerco se queda mucho antes
		return 0.0;
	}
	float d = apart + (noise(px * 0.020) - 0.5) * 20.0 * m + (noise(px * 0.075) - 0.5) * 5.0;
	float b = blot(px);
	float inside = 1.0 - smoothstep(edge - 1.6, edge + 0.9, d);
	float rim = smoothstep(edge - 7.0, edge - 0.8, d) * inside;
	float tide = edge * 0.52 + (noise(px * 0.034 + 60.0) - 0.5) * 16.0; // Otra marea, más adentro
	float second = smoothstep(tide - 5.0, tide - 0.5, d) * (1.0 - smoothstep(tide - 0.5, tide + 1.5, d))
			* smoothstep(0.42, 0.62, noise(px * 0.012 + 9.0));
	float free = smoothstep(-0.45 * wide - 3.0, 0.0, d); // Bajo el propio trazo, apenas nada: no lo ensucia
	float wash = inside * mix(0.02, 1.0, free)
			* (0.075 + 0.16 * (b - 0.35) + 0.04 * (tooth(px) - 0.5) + 0.13 * exp(-max(d, 0.0) / 8.0));
	return max(wash + 0.15 * rim * (0.6 + 0.8 * b) + 0.07 * second, 0.0) * smoothstep(0.03, 0.22, m) * brightness;
}

void fragment() {
	float k = washed();
	COLOR = vec4(pow(max(pigment, vec3(0.05)), vec3(k)) * pow(AQUA, vec3(0.28 * k)), 1.0);
}
