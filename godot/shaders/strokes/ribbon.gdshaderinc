// La cinta de un trazo y los campos que la deforman. Es común a las dos pieles: en papel y de noche, el
// mismo trazo se dobla igual, y la CPU usa las mismas fórmulas para el sonido.
// Deben coincidir con force_field.gd: MAX_FIELDS y falloff().
#include "res://shaders/noise.gdshaderinc"

const int MAX_FIELDS = 12;

uniform vec4 field_shape[MAX_FIELDS]; // xy = centro, z = radio, w = fuerza [0, 1]
uniform vec2 field_drag[MAX_FIELDS];  // Desplazamiento en el centro, en píxeles
uniform float field_twist[MAX_FIELDS]; // Giro en el centro, en radianes

// Propios de cada trazo; todos comparten el material y, con él, los campos.
instance uniform float vortex_influence = 1.0; // 0 mientras se dibuja
instance uniform float seed = 0.0;
instance uniform float activity = 0.6; // Lo que suena su capa, en [0, 1]
instance uniform float spark = 0.0; // Se enciende al atacar una nota y decae
instance uniform float strike = 0.0; // Cambia en cada ataque: reparte las chispas
instance uniform float brightness = 1.0;

float falloff(float distance_to_field, float radius) {
	return 1.0 - smoothstep(0.0, radius, distance_to_field);
}

// Derivada de falloff() respecto a la distancia.
float falloff_slope(float distance_to_field, float radius) {
	float t = min(distance_to_field / radius, 1.0);
	return -6.0 * t * (1.0 - t) / radius;
}

float filament(float v, float center, float width) {
	float d = (v - center) / width;
	return exp(-d * d);
}

// Lleva un punto del eje a donde lo dejan los campos. `tangent` sale girada con él, `curvature` suma
// una cota de lo que se dobla y `heat` dice cuánto le alcanzan.
vec2 bend_axis(vec2 rest, inout vec2 tangent, inout float curvature, out float heat) {
	vec2 center = rest; // Los giros se encadenan: sumados, plegarían el trazo
	vec2 along = tangent;
	vec2 pull = vec2(0.0); // Los arrastres se suman
	vec2 pull_bend = vec2(0.0);
	heat = 0.0;
	for (int i = 0; i < MAX_FIELDS; i++) {
		// El índice 0 es el gesto manual; el resto, remolinos.
		float strength = field_shape[i].w * (i == 0 ? 1.0 : vortex_influence);
		if (strength > 0.0) {
			float radius = field_shape[i].z;
			vec2 from_field = rest - field_shape[i].xy;
			float d = length(from_field);
			float weight = falloff(d, radius) * strength;
			heat += weight;
			pull += field_drag[i] * weight;
			pull_bend += field_drag[i] * falloff_slope(d, radius) * strength
					* dot(from_field / max(d, 0.001), along);
			curvature += length(field_drag[i]) * 6.0 / (radius * radius) * weight; // Cota
			if (field_twist[i] != 0.0) {
				// Cada punto gira alrededor del centro, menos cuanto más lejos.
				vec2 arm = center - field_shape[i].xy;
				d = length(arm);
				float angle = field_twist[i] * strength * falloff(d, radius);
				float wind = field_twist[i] * strength * falloff_slope(d, radius); // rad/px
				mat2 turn = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle)));
				vec2 turned = turn * arm;
				tangent = turn * tangent
						+ vec2(-turned.y, turned.x) * wind * dot(arm / max(d, 0.001), tangent);
				center = field_shape[i].xy + turned;
				// Curvatura de un radio al enrollarse, el caso más cerrado. Pasado el borde
				// se desvanece poco a poco para que la cinta no cambie de ancho de golpe.
				float t = d / radius;
				float bend = t < 1.0 ? t * abs(24.0 * t - 18.0) : 6.0 * (1.0 - smoothstep(1.0, 1.4, t));
				curvature += abs(field_twist[i]) * strength * bend / radius + wind * wind * d;
			}
		}
	}
	tangent += pull_bend;
	heat = min(heat, 1.0);
	return center + pull;
}

// Mínimo suave entre el semiancho y el radio de curvatura: sin él la cinta se pliega sobre sí misma en
// las curvas cerradas. Devuelve la parte del ancho que queda.
float fit(float half_width, float curvature) {
	return pow(1.0 + pow(1.1 * half_width * curvature, 4.0), -0.25);
}
