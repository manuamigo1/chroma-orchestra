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
// Un arco que suena solo (MusicalStroke.follow_bow): el lápiz que lo pintó vuelve a pasar.
instance uniform vec4 trail = vec4(-1.0); // Dónde estaba, en longitud recorrida, hace `ages` beats: el primero, ahora
instance uniform vec4 trail_before = vec4(-10000.0); // En su vuelta anterior, que puede seguir secándose
// Lo que aprieta ahora, los beats que hace que se levantó, cuánto se ve, en [0, 1], y los que hace que se levantó en la anterior.
instance uniform vec4 passing = vec4(0.0);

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

// Lo que queda en `u` de una vuelta: `path`, por dónde iba (trail), y `lifted`, los beats que hace que acabó.
float left_by(vec4 path, float lifted, float u, float wide, vec4 ages) {
	float soft = 3.0 + 0.30 * wide;
	float age = u > path.y ? ages.y * (path.x - u) / max(path.x - path.y, 0.01)
			: (u > path.z ? mix(ages.y, ages.z, (path.y - u) / max(path.y - path.z, 0.01))
			: mix(ages.z, ages.w, clamp((path.z - u) / max(path.z - path.w, 0.01), 0.0, 1.0)));
	age = max(age, lifted);
	float gone = clamp(age / ages.w, 0.0, 1.0);
	return exp(-3.2 * gone) * (1.0 - smoothstep(0.55, 1.0, gone)) * smoothstep(path.x + 0.4 * soft, path.x - soft, u);
}

// Lo que queda en `u` del paso del lápiz: 1 donde acaba de estar, 0 por delante de él y donde ya hace `ages.w` beats.
// Va por tiempo, no por distancia: con el lápiz quieto, detrás se apaga igual. `ages` es LIGHT_AGES o INK_AGES de bow.gd.
// `y` y `wide`, en px: distancia al eje y medio ancho. El frente es redondo, como la punta que lo empuja, y no un corte de lado a lado.
// Por delante puede seguir secándose la vuelta anterior: manda la más reciente de las dos.
float left_behind(float u, float y, float wide, vec4 ages) {
	float v = y / max(wide, 1.0);
	u += 0.75 * wide * v * v;
	return max(left_by(trail, passing.y, u, wide, ages), left_by(trail_before, passing.w, u, wide, ages)) * passing.z;
}

// Una vuelta de la onda de la viola: como left_by(), pero con el frente largo, que sube despacio en lugar de empujar.
float swept_by(vec4 path, float lifted, float u, float wide, vec4 ages) {
	return left_by(path, lifted, u, wide, ages) * smoothstep(path.x + 4.0, path.x - 12.0 - 1.9 * wide, u);
}

// El vaho de un soplo de clarinete. Sale solo de por dónde iba el lápiz y de cuánto hace.
// Los beats que hace que pasó por `u`; negativo si aún no ha llegado. Es la cuenta de left_by(), sin su apagado. `path` viene prolongado
// hacia atrás (Bow.run_up): si no, el principio de la cinta tendría siempre la edad del rastro entero.
float since(vec4 path, float lifted, float u, vec4 ages) {
	if (u > path.x) {
		return -1.0;
	}
	float age = u > path.y ? ages.y * (path.x - u) / max(path.x - path.y, 0.01)
			: (u > path.z ? mix(ages.y, ages.z, (path.y - u) / max(path.y - path.z, 0.01))
			: mix(ages.z, ages.w, clamp((path.z - u) / max(path.z - path.w, 0.01), 0.0, 1.0)));
	return max(age, lifted);
}

// x: por dónde va su vida, de 0 a 1; y: cuánto vaho hay; z: lo que sale por la punta ahora mismo. Con más aire (`press`) dura más.
vec3 breath(float u, float y, float wide, float press, vec4 ages, float rise) {
	if (passing.z <= 0.0) {
		return vec3(1.0, 0.0, 0.0);
	}
	float life = ages.w * mix(0.42, 1.0, press);
	float age = since(trail, passing.y, u, ages);
	if (age < 0.0 || age > life) {
		age = since(trail_before, passing.w, u, ages);
	}
	float t = age < 0.0 ? 1.0 : clamp(age / life, 0.0, 1.0);
	float there = age < 0.0 ? 0.0 : smoothstep(0.0, rise, age) * pow(1.0 - t, 1.35);
	float ahead = u - trail.x;
	float r = 5.0 + 0.62 * wide;
	float tip = exp(-(ahead * ahead * (ahead > 0.0 ? 2.6 : 0.7) + 0.8 * y * y) / (r * r)) * passing.x;
	return vec3(t, there * passing.z, tip * passing.z);
}

// El vaho no sabe que la cinta se cierra en las puntas: conserva su ancho (este) y se deshace antes de llegar al contorno. Así una nota
// corta es redonda. `whole`, 0 en la punta de la cinta y 1 donde ya tiene todo su ancho.
float open_room(float wide, float whole) {
	return wide / max(whole, 0.05);
}

float melt(float y, float wide, float whole) {
	return whole * whole * smoothstep(0.42, 0.0, abs(y) / max(wide, 0.5) - 1.0);
}

// En papel, una nube pegada a la línea, y en las dos pieles, lo que queda en reposo: cuánto cubre en `y` si está abierta `open`. El borde
// ondula, distinto a cada lado; con `calm` a 0, no.
float cloud(float u, float y, float room, float open, float s, float calm) {
	float side = sign(y) * 3.0 + 8.0;
	float reach = room * mix(0.30, 1.10, open) * (1.03 + calm * (0.40 * (noise(vec2(u * 0.019 + s, side)) - 0.5) + 0.18 * (noise(vec2(u * 0.061 + s, side)) - 0.5)));
	float r = y / max(reach, 1.0);
	return exp(-1.9 * r * r);
}

// De noche, jirones que se despegan de la línea: `off`, hasta dónde han llegado, en veces `room`, y `t`, su vida. La figura se estira con ellos.
float curls(float u, float y, float room, float off, float t, float s) {
	float far = abs(y) / max(room, 1.0) / max(off, 0.05);
	float side = sign(y) * 5.0 + 11.0;
	float lean = u + 0.80 * abs(y); // Quedan atrás, como el humo de algo que se mueve
	float swirl = noise(vec2(lean * 0.018 + s, side + far)) - 0.5;
	float fold = noise(vec2(lean * 0.021 + 1.9 * swirl + s, side + 1.7 * far - 0.9 * t + 1.6 * swirl));
	float wisp = smoothstep(0.45, 1.0, 1.0 - abs(2.0 * fold - 1.0));
	return smoothstep(1.25, 0.40, far) * smoothstep(0.02, 0.40, far) * 1.25 * (0.22 + 1.05 * wisp);
}

// Las cerdas de un trazo de arco: hebras paralelas a lo largo de toda la cinta, que la presión junta y engorda. `y` y `wide`,
// en px: distancia al eje y medio ancho; `full`, lo que engorda a fondo. Devuelve cuánto hay de hebra ahí y su azar. Lo bastante ancho, siempre hay varias; en
// las puntas, donde la cinta se cierra, solo queda la del eje.
vec2 comb(float u, float y, float wide, float press, float full, float s) {
	float gap = mix(5.8, 3.1, smoothstep(0.1, 0.9, press));
	float lane = y / gap;
	float k = floor(lane + 0.5);
	float own = hash(vec2(k + 0.5, s));
	float off = 0.42 * (noise(vec2(u * 0.012 + k * 7.3, s)) - 0.5);
	float thick = mix(0.55, full, press) * mix(0.62, 1.25, own);
	float line = 1.0 - smoothstep(thick - 0.6, thick + 0.8, abs(lane - k - off) * gap);
	// Rozando, cada una se levanta a ratos; la del eje no, para que la línea no se corte.
	float lifted = abs(k) < 0.5 ? 0.0 : (1.0 - smoothstep(0.20, 0.42, noise(vec2(u * 0.016 + k * 3.1, s + 4.0)))) * (1.0 - 0.75 * press);
	float inside = abs(k) < 0.5 ? 1.0 : 1.0 - smoothstep(wide - gap, wide, abs(k) * gap);
	return vec2(line * inside * (1.0 - lifted), own);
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
