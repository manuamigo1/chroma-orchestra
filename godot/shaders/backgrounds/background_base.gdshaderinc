// Base común de los fondos. Cada uno la incluye, define
//   vec3 paint(vec2 p)   color en sRGB, tal como se ve
// y termina con `void fragment() { COLOR = finish(paint(place(UV))); }`.
//
// `p` va de 0 a 1 en vertical, con la Y hacia arriba, y de 0 a `aspect` en horizontal.
// Regla de contraste: oscuro y lento. Nada de esto debe llegar al umbral del Bloom, y casi todo
// se queda por debajo del 20 % de brillo. La viñeta y el grano los pone background_mix.

uniform float aspect = 1.78;
uniform float clock = 0.0; // s
uniform float beat_pulse = 0.0;
uniform vec3 body; // Los de la criatura, en sRGB; solo los usa flower
uniform vec3 shade;
uniform vec3 sky_top;
uniform vec3 sky_bottom;

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
			mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
	float sum = 0.0;
	float weight = 0.5;
	for (int i = 0; i < 4; i++) {
		sum += weight * noise(p);
		p = mat2(vec2(1.6, 1.2), vec2(-1.2, 1.6)) * p;
		weight *= 0.5;
	}
	return sum;
}

vec2 place(vec2 uv) {
	return vec2(uv.x * aspect, 1.0 - uv.y);
}

vec4 finish(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	return vec4(mix(pow((c + 0.055) / 1.055, vec3(2.4)), c / 12.92, lessThan(c, vec3(0.04045))), 1.0);
}
