shader_type canvas_item;
render_mode unshaded, blend_add;

// Deben coincidir con force_field.gd: MAX_FIELDS y falloff().
const int MAX_FIELDS = 12;
const int FLAMES = 6;

uniform vec4 field_shape[MAX_FIELDS]; // xy = centro, z = radio, w = fuerza [0, 1]
uniform vec2 field_drag[MAX_FIELDS];  // Desplazamiento en el centro, en píxeles
uniform float beat_pulse = 0.0;       // 1 en cada beat y decae hasta el siguiente

uniform float hdr_gain = 2.2;

// Propios de cada trazo; todos comparten el material y, con él, los campos.
instance uniform vec3 flame_color : source_color = vec3(1.0, 0.52, 0.20);
instance uniform vec3 edge_color : source_color = vec3(0.85, 0.22, 0.50);
instance uniform float brightness = 1.0;

varying float half_width;
varying float pressure;
varying float heat; // Cercanía a los campos activos

float falloff(float distance_to_field, float radius) {
	return 1.0 - smoothstep(0.0, radius, distance_to_field);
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
	vec2 center = rest;
	vec2 bent = tangent;
	heat = 0.0;
	for (int i = 0; i < MAX_FIELDS; i++) {
		float strength = field_shape[i].w;
		if (strength > 0.0) {
			float radius = field_shape[i].z;
			vec2 from_field = rest - field_shape[i].xy;
			float d = length(from_field);
			float weight = falloff(d, radius) * strength;
			center += field_drag[i] * weight;
			heat += weight;
			curvature += length(field_drag[i]) * 6.0 / (radius * radius) * weight; // Cota
			// Derivada de falloff() a lo largo del trazo.
			float t = min(d / radius, 1.0);
			float slope = -6.0 * t * (1.0 - t) / radius * strength;
			bent += field_drag[i] * slope * dot(from_field / max(d, 0.001), tangent);
		}
	}
	heat = min(heat, 1.0);
	// Mínimo suave entre el semiancho y el radio de curvatura: sin él la cinta se
	// pliega sobre sí misma en las curvas cerradas.
	half_width = length(offset);
	half_width *= pow(1.0 + pow(1.1 * half_width * curvature, 4.0), -0.25);
	VERTEX = center + normalize(vec2(bent.y, -bent.x)) * side * half_width;
	UV.y = side * half_width;
	pressure = CUSTOM0.w;
}

void fragment() {
	// UV en píxeles: x = longitud recorrida, y = distancia al eje.
	float u = UV.x;
	float v = clamp(UV.y / max(half_width, 0.01), -1.0, 1.0);
	float envelope = (1.0 - v * v) * (1.0 - v * v); // Llega a cero en el borde

	float core = filament(v, 0.0, 0.10);
	// Hebras de llama: cada una ondula y se aviva a su ritmo a lo largo del trazo.
	float flames = 0.0;
	for (int i = 0; i < FLAMES; i++) {
		float k = float(i);
		float phase = k * 2.4;
		float center = (0.28 + 0.07 * k) * sin(u * (0.009 + 0.0035 * k) + phase + TIME * (0.35 + 0.1 * k));
		float glow = 0.55 + 0.45 * sin(u * (0.017 - 0.002 * k) - phase - TIME * 0.6);
		flames += filament(v, center, 0.07 + 0.025 * k) * glow;
	}
	float haze = exp(-4.0 * v * v);

	vec3 core_color = mix(flame_color, vec3(1.0, 0.95, 0.88), 0.62); // Casi blanco, teñido
	vec3 light = core_color * core + flame_color * flames * 0.30 + edge_color * haze * 0.16;
	float energy = mix(0.35, 1.0, pressure) * (1.0 + 0.30 * beat_pulse + 0.60 * heat);
	energy *= smoothstep(0.0, 9.0, half_width); // Las puntas se apagan además de afinarse
	COLOR = vec4(light * hdr_gain * brightness * energy * envelope, 1.0);
}
