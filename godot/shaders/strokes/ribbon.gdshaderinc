// La cinta de un trazo y los campos que la deforman. Es común a las dos pieles: en papel y de noche, el
// mismo trazo se dobla igual, y la CPU usa las mismas fórmulas para el sonido.
// Deben coincidir con force_field.gd: MAX_FIELDS y falloff().
#include "res://shaders/noise.gdshaderinc"

const int MAX_FIELDS = 41;

uniform vec4 field_shape[MAX_FIELDS]; // xy = centro, z = radio, w = fuerza [0, 1]
uniform vec2 field_drag[MAX_FIELDS];  // Desplazamiento en el centro, en píxeles

// Propios de cada trazo; todos comparten el material y, con él, los campos.
instance uniform vec2 field_span = vec2(0.0, 1.0); // Los de su simetría (field_group.gd): el primero y cuántos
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
	vec2 along = tangent;
	vec2 pull = vec2(0.0);
	vec2 bow = vec2(0.0);
	vec2 swerve = vec2(0.0); // Segunda derivada de `pull` a lo largo del trazo
	float scale = max(length(along), 0.001);
	bool mirrored = field_span.y > 1.5;
	heat = 0.0;
	int first = int(field_span.x);
	for (int i = first; i < min(first + int(field_span.y), MAX_FIELDS); i++) {
		float strength = field_shape[i].w;
		if (strength > 0.0) {
			float radius = field_shape[i].z;
			vec2 from_field = rest - field_shape[i].xy;
			float d = length(from_field);
			float weight = falloff(d, radius) * strength;
			heat += weight;
			pull += field_drag[i] * weight;
			tangent += field_drag[i] * falloff_slope(d, radius) * strength * dot(from_field / max(d, 0.001), along);
			bow += field_drag[i] * 6.0 / (radius * radius) * weight;
			if (mirrored && d < radius) {
				float ahead = dot(from_field / max(d, 0.001), along) / scale;
				float slope2 = -6.0 * (1.0 - 2.0 * d / radius) / (radius * radius);
				swerve += field_drag[i] * strength * (slope2 * ahead * ahead
						+ falloff_slope(d, radius) / max(d, 0.001) * (1.0 - ahead * ahead));
			}
		}
	}
	float bend = length(bow); // Cota, que con un solo campo basta
	if (mirrored) {
		// Entre dos reflejos la cinta se encoge a la vez que gira, y la cota se queda corta: la curvatura exacta.
		vec2 heading = tangent / scale;
		bend = max(bend, abs(heading.x * swerve.y - heading.y * swerve.x) / pow(max(length(heading), 0.05), 3.0));
	}
	curvature += bend;
	heat = min(heat, 1.0);
	return rest + pull;
}

// Mínimo suave entre el semiancho y el radio de curvatura: sin él la cinta se pliega sobre sí misma en
// las curvas cerradas. Devuelve la parte del ancho que queda.
float fit(float half_width, float curvature) {
	return pow(1.0 + pow(1.1 * half_width * curvature, 4.0), -0.25);
}
