// Base común de los fondos. Cada uno la incluye, define
//   vec3 paint(vec2 p)   color en sRGB, tal como se ve
// y termina con `void fragment() { COLOR = finish(paint(place(UV))); }`.
//
// `p` va de 0 a 1 en vertical, con la Y hacia arriba, y de 0 a `aspect` en horizontal.
// Regla de contraste: oscuro y lento. Nada de esto debe llegar al umbral del Bloom, y casi todo
// se queda por debajo del 20 % de brillo. La viñeta y el grano los pone background_mix. Las líneas a
// tiza son lo único dibujado: enlazan la noche con los fondos de papel.

#include "res://shaders/noise.gdshaderinc"

uniform float aspect = 1.78;
uniform float clock = 0.0; // s
uniform float beat_pulse = 0.0;
uniform vec3 body; // Los de la criatura, en sRGB; solo los usa flower
uniform vec3 shade;
uniform vec3 sky_top;
uniform vec3 sky_bottom;

uniform float height = 720.0; // px de la pantalla: los trazos de tiza no se encogen con ella

// Línea a tiza: grosor desigual y grano. `d`, en fracción de la altura.
float chalk(float d, vec2 p) {
	float a = (1.2 + 1.7 * noise(p * height * 0.03)) / height;
	return smoothstep(a, a * 0.25, abs(d)) * smoothstep(0.0, 0.5, tooth(p * height));
}

vec2 place(vec2 uv) {
	return vec2(uv.x * aspect, 1.0 - uv.y);
}

vec4 finish(vec3 c) {
	return vec4(to_linear(clamp(c, 0.0, 1.0)), 1.0);
}
