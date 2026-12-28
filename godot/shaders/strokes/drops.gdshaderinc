// Las gotas sueltas (MusicalStroke._drop_arrays): un cuadro por gota y, mientras suena su nota, otro con su pulso, que la eriza como
// un ferrofluido. Es común a las dos pieles: cambia lo que pintan, no la forma. Va después de ribbon.gdshaderinc.
//
// El pulso va en segundos, como el sonido, y sale solo de los que hace que empezó: parado, hacia atrás o en el vídeo se ve igual.

const float DROP_FLAG = 3.0; // Como en musical_stroke.gd, igual que PULSE_FLAG: así se reconocen, en CUSTOM0.w. Va sumada la fuerza
const float PULSE_FLAG = 5.0;
const float LIFE = 3.6; // Lo que dura un pulso, en veces lo que tarda en caer. Igual que en musical_stroke.gd, con FALL
const vec2 FALL = vec2(0.46, 0.27); // s, en el arpa y en la celesta

instance uniform vec2 chime = vec2(0.0); // Los segundos que hace que empezó la vuelta de sus pulsos, y cuánto se ven, en [0, 1]

varying flat float bead; // El azar de una gota, en (0, 1]; en una cinta, 0
varying flat vec4 facing; // Hacia dónde iba el lápiz (coseno y seno), lo que se estira y, en un pulso, hasta dónde llegan las púas, en px
varying flat vec4 pulse; // El vaivén, los segundos que lleva, su caída y cuántas púas; 0 púas es una gota en reposo

// La esquina de su cuadro, en px desde el centro. `spikes`: el largo de las púas, en partes del radio, de la nota más floja a la más
// fuerte, y unos px más. Un pulso que no suena se queda en un punto. `way` y `beat` son `facing` y `pulse`: solo los escribe vertex().
vec2 open_drop(vec2 corner, float radius, vec4 first, vec4 second, vec3 spikes, out vec4 way, out vec4 beat) {
	way = vec4(cos(first.z), sin(first.z), second.w, 0.0);
	beat = vec4(0.0);
	if (first.w < PULSE_FLAG - 0.5) {
		return corner * (1.9 * radius + 10.0); // Caben su halo y sus salpicaduras
	}
	float force = first.w - PULSE_FLAG;
	float many = second.y;
	float fine = step(6.5, many); // Muchas y finas, la celesta; pocas y anchas, el arpa
	float t = chime.x - second.x;
	float fall = mix(FALL.x, FALL.y, fine) * mix(0.85, 1.15, force);
	beat = vec4(0.0, t, fall, many);
	if (t <= 0.0 || t >= LIFE * fall || chime.y < 0.004) {
		return vec2(0.0);
	}
	float hz = mix(mix(2.3, 3.1, (many - 3.0) / 2.0), mix(4.6, 6.2, (many - 7.0) / 3.0), fine) * mix(0.9, 1.1, force);
	float still = mix(0.50, 0.16, force);
	beat.x = (1.0 - exp(-t / 0.028)) * exp(-t / fall) * (still + (1.0 - still) * cos(TAU * hz * max(t - 0.05, 0.0)));
	way.w = (radius * mix(spikes.x, spikes.y, force) + spikes.z) * mix(1.0, 0.92, fine);
	return corner * (1.12 * (radius + way.w) + 5.0);
}

// Lo que se aparta de ser redonda: tres ondas suaves alrededor, distintas en cada una (`turn`).
float wave(float a, float turn) {
	return 0.055 * sin(2.0 * a + turn) + 0.045 * sin(3.0 * a + 2.3 * turn) + 0.022 * sin(5.0 * a + 3.7 * turn);
}

float lumps(vec2 d, float turn) {
	return wave(atan(d.y, d.x + 1e-4), turn);
}

// Tal como quedó al pintarla: estirada hacia donde iba el lápiz.
vec2 laid(vec2 d) {
	return vec2(dot(d, facing.xy), dot(d, vec2(-facing.y, facing.x))) * vec2(1.0 - facing.z, 1.0 + 0.7 * facing.z);
}

// Cuánto hay de púa en esa dirección. En el rebote salen por los huecos.
float prong(float a) {
	return pow(0.5 + 0.5 * cos(pulse.w * a + (pulse.x < 0.0 ? PI : 0.0)), pulse.w > 6.5 ? 3.4 : 1.5);
}

float contour(float a, float radius, float turn) {
	return radius / (1.0 + 0.95 * wave(a, turn)) + facing.w * abs(pulse.x) * prong(a) * (1.0 + 1.6 * wave(a, turn + 2.0));
}

// x: px hasta el contorno, negativos dentro; y: cuánto hay de púa ahí. `l`, px desde el centro (laid).
vec2 liquid(vec2 l, float radius, float turn) {
	float a = atan(l.y, l.x + 1e-4);
	float r = length(l);
	float edge = contour(a, radius, turn);
	float slope = (contour(a + 0.03, radius, turn) - contour(a - 0.03, radius, turn)) / (0.06 * max(r, 0.6 * radius));
	float away = (r - edge) / sqrt(1.0 + slope * slope);
	if (r <= edge) {
		away = min(away, r - radius / (1.0 + 0.95 * wave(a, turn)) + 0.35 * (edge - r));
	}
	float beyond = r - radius * 1.06 - facing.w * abs(pulse.x) * 1.08;
	return vec2(max(away, beyond), prong(a) * abs(pulse.x) * smoothstep(0.35, 1.0, r / radius));
}

// Una de las salpicaduras de una nota fuerte, desde el centro de la gota: todas hacia un mismo lado. Devuelve su sitio y dos azares.
vec4 splashed(float k, float radius, float spread) {
	float own = bead * 91.0;
	float h = hash(vec2(k + 3.0, own));
	float h2 = hash(vec2(k + 8.0, own));
	float toward = (facing.z > 0.05 ? atan(facing.y, facing.x) : own * TAU * 1.7) + (h - 0.5) * 1.9;
	return vec4(vec2(cos(toward), sin(toward)) * (radius * (1.25 + spread * h2) + 2.0), h, h2);
}
