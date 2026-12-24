shader_type canvas_item;
render_mode unshaded, blend_add;

// Deben coincidir con force_field.gd: MAX_FIELDS y falloff().
const int MAX_FIELDS = 12;
const float REACH = 1.45; // La cinta sobresale del cuerpo del trazo: ahí se deshilacha el borde

uniform vec4 field_shape[MAX_FIELDS]; // xy = centro, z = radio, w = fuerza [0, 1]
uniform vec2 field_drag[MAX_FIELDS];  // Desplazamiento en el centro, en píxeles
uniform float field_twist[MAX_FIELDS]; // Giro en el centro, en radianes
uniform float beat_pulse = 0.0;       // 1 en cada beat y decae hasta el siguiente

uniform float hdr_gain = 2.2;
uniform float wander = 1.0; // Con 0, solo el nervio y justo en el eje: así miden los tests la deformación
// De qué está hecho en este bioma, en [0, 1]: borde difuso, aspereza, chispas y nitidez.
uniform vec4 matter = vec4(0.35, 1.0, 0.7, 0.5);

// Propios de cada trazo; todos comparten el material y, con él, los campos.
instance uniform vec3 flame_color : source_color = vec3(1.0, 0.52, 0.20);
instance uniform vec3 edge_color : source_color = vec3(0.85, 0.22, 0.50);
instance uniform float brightness = 1.0;
instance uniform float vortex_influence = 1.0; // 0 mientras se dibuja
instance uniform float seed = 0.0;
instance uniform float activity = 0.6; // Lo que suena su capa, en [0, 1]
instance uniform float spark = 0.0; // Se enciende al atacar una nota y decae
instance uniform float strike = 0.0; // Cambia en cada ataque: reparte las chispas

varying float half_width;
varying float pressure;
varying float heat; // Cercanía a los campos activos
// Lo que solo cambia a lo largo del trazo, y despacio, se calcula por vértice: por píxel
// costaría el doble y no se notaría.
varying float sway; // Vaivén del cuerpo
varying vec2 ragged; // Deshilachado de cada borde
varying vec3 vein; // Nervio: desvío, brillo y brillo del segundo

float falloff(float distance_to_field, float radius) {
	return 1.0 - smoothstep(0.0, radius, distance_to_field);
}

// Derivada de falloff() respecto a la distancia.
float falloff_slope(float distance_to_field, float radius) {
	float t = min(distance_to_field / radius, 1.0);
	return -6.0 * t * (1.0 - t) / radius;
}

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

// Hebras a lo ancho del trazo. Donde serían más finas que un píxel se funden en su media: si
// no, los tramos estrechos salen punteados.
float strands(float u, float across, float count) {
	return mix(0.5, noise(vec2(u, across * count)), smoothstep(1.2, 3.0, half_width / count));
}

float filament(float v, float center, float width) {
	float d = (v - center) / width;
	return exp(-d * d);
}

void vertex() {
	// Se deforma el eje del trazo (la misma referencia que usa la CPU) y la cinta se
	// reconstruye perpendicular a él: así conserva su grosor en las curvas.
	vec2 offset = CUSTOM0.xy;
	vec2 rest = VERTEX - offset;
	float side = sign(UV.y);
	float curvature = CUSTOM0.z;
	vec2 tangent = vec2(-offset.y, offset.x) * side;
	vec2 center = rest; // Los giros se encadenan: sumados, plegarían el trazo
	vec2 bent = tangent;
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
					* dot(from_field / max(d, 0.001), tangent);
			curvature += length(field_drag[i]) * 6.0 / (radius * radius) * weight; // Cota
			if (field_twist[i] != 0.0) {
				// Cada punto gira alrededor del centro, menos cuanto más lejos.
				vec2 arm = center - field_shape[i].xy;
				d = length(arm);
				float angle = field_twist[i] * strength * falloff(d, radius);
				float wind = field_twist[i] * strength * falloff_slope(d, radius); // rad/px
				mat2 turn = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle)));
				vec2 turned = turn * arm;
				bent = turn * bent
						+ vec2(-turned.y, turned.x) * wind * dot(arm / max(d, 0.001), bent);
				center = field_shape[i].xy + turned;
				// Curvatura de un radio al enrollarse, el caso más cerrado. Pasado el borde
				// se desvanece poco a poco para que la cinta no cambie de ancho de golpe.
				float t = d / radius;
				float bend = t < 1.0 ? t * abs(24.0 * t - 18.0) : 6.0 * (1.0 - smoothstep(1.0, 1.4, t));
				curvature += abs(field_twist[i]) * strength * bend / radius + wind * wind * d;
			}
		}
	}
	center += pull;
	bent += pull_bend;
	heat = min(heat, 1.0);
	// Mínimo suave entre el semiancho y el radio de curvatura: sin él la cinta se
	// pliega sobre sí misma en las curvas cerradas.
	half_width = length(offset);
	half_width *= pow(1.0 + pow(1.1 * half_width * curvature, 4.0), -0.25);
	VERTEX = center + normalize(vec2(bent.y, -bent.x)) * side * half_width * REACH;
	UV.y = side * half_width * REACH;
	pressure = CUSTOM0.w;

	float u = UV.x;
	float s = seed * 13.0;
	sway = wander * 0.34 * (noise(vec2(u * 0.011 + s, TIME * 0.16)) - 0.5);
	ragged = vec2(noise(vec2(u * 0.045 + s, TIME * 0.12 - 4.0)), noise(vec2(u * 0.045 + s, TIME * 0.12 + 4.0))) - 0.5;
	vein = vec3(wander * 0.30 * (noise(vec2(u * 0.013 + s, 3.0 + TIME * 0.09)) - 0.5),
			0.45 + 0.60 * noise(vec2(u * 0.021 - TIME * 0.22, s)),
			wander * noise(vec2(u * 0.017 + TIME * 0.14, s + 5.0)));
}

void fragment() {
	// UV en píxeles: x = longitud recorrida, y = distancia al eje.
	float u = UV.x;
	float v = UV.y / max(half_width, 0.01); // El cuerpo llega a 1; la cinta, a REACH
	float s = seed * 13.0;
	float time = TIME;

	// El cuerpo se mece despacio y el borde no es una línea: respira y se deshilacha.
	float w = v + sway * smoothstep(1.4, 0.6, abs(v));
	float fray = (v < 0.0 ? ragged.x : ragged.y)
			+ 0.6 * (noise(vec2(u * 0.16, sign(v) * 9.0 + s)) - 0.5);
	float body = 1.0 - smoothstep(mix(0.78, 0.30, matter.x), mix(1.0, 1.25, matter.x),
			abs(w) + fray * mix(0.16, 0.34, matter.y));
	// Cerdas: vetas largas. Con poca presión el pincel va seco y se abren.
	float count = mix(4.0, 9.0, matter.w);
	float fine = strands(u * 0.010 + s, w + (0.8 * sin(u * 0.006 + time * 0.10)) / count, count);
	count = mix(8.0, 19.0, matter.w);
	float hair = strands(u * 0.028 - time * 0.10, w + s / count, count);
	float bristle = smoothstep(mix(0.62, 0.34, pressure), 0.92, 0.55 * (fine + hair));
	float tooth = mix(1.0, 0.45 + 0.95 * noise(vec2(u, UV.y) * 0.42), matter.y * (1.0 - 0.7 * pressure) * 0.7);
	// Nervio: engorda con la presión y serpentea dentro del cuerpo.
	float nerve = filament(w, vein.x, mix(0.13, 0.055, pressure) * mix(1.6, 0.9, matter.w) + 0.8 / max(half_width, 1.0)) * vein.y;
	float second = filament(w, 0.16 - vein.x * 2.1, 0.07) * smoothstep(0.35, 0.9, pressure) * vein.z;

	vec3 pure = flame_color / max(max(flame_color.r, flame_color.g), max(flame_color.b, 0.05));
	vec3 core_color = mix(flame_color, mix(pure, vec3(1.0, 0.96, 0.90), 0.42), 0.50); // Claro, pero de su color
	vec3 light = core_color * (nerve + 0.45 * second) + flame_color * bristle * body * tooth * wander * 0.60
			+ edge_color * exp(-2.3 * w * w) * mix(0.16, 0.34, matter.x);

	// Lo que toca su capa: atenuado si calla, vivo si suena y con chispas al atacar.
	light *= mix(0.42, 1.0, pressure) * mix(0.42, 1.0, activity)
			* (1.0 + 0.12 * beat_pulse * activity + 0.60 * heat);
	if (spark > 0.01) {
		vec2 cell = vec2(floor(u / 21.0), strike);
		vec2 d = abs(vec2(u - (cell.x + 0.2 + 0.6 * hash(cell)) * 21.0,
				UV.y - (hash(cell + 7.0) - 0.5) * half_width * 1.3));
		float star = exp(-dot(d, d) / 5.0) + 0.55 * (exp(-d.x / 1.1 - d.y / 4.5) + exp(-d.y / 1.1 - d.x / 4.5));
		light += mix(flame_color, vec3(1.0), 0.7) * step(0.52, hash(cell + 2.0)) * star * spark * matter.z * 1.6;
	}
	// Las puntas se afinan hasta desaparecer, y nada llega al borde de la cinta.
	light *= smoothstep(0.0, 2.6, half_width) * smoothstep(REACH, 1.05, abs(v));
	COLOR = vec4(light * hdr_gain * brightness, 1.0);
}
