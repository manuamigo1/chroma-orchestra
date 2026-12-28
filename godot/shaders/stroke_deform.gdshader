shader_type canvas_item;
render_mode unshaded, blend_add;
// Los trazos de noche: luz que se suma. En papel los pinta strokes/dry.gdshader o strokes/water.gdshader.
#include "res://shaders/strokes/ribbon.gdshaderinc"
#include "res://shaders/strokes/drops.gdshaderinc"

const float REACH = 1.45; // La cinta sobresale del cuerpo del trazo: ahí se deshilacha el borde. Es LIGHT_REACH en musical_stroke.gd
const float KEPT_APART = 0.995; // Como en musical_stroke.gd, igual que SPACING
const float SPACING = 8.0;
const vec4 LIGHT_AGES = vec4(0.0, 0.12, 0.4, 1.0); // Como en bow.gd, igual que SILK_AGES y BREATH_AGES
const vec4 SILK_AGES = vec4(0.0, 0.3, 0.9, 2.0);
const vec4 BREATH_AGES = vec4(0.0, 0.2, 0.7, 1.8);
const float MIN_LOAD = 0.16; // Como en musical_stroke.gd

uniform float seconds = 0.0; // El reloj de la obra (painting.gd), no TIME: a paso fijo sale lo mismo
uniform float beat_pulse = 0.0; // 1 en cada beat y decae hasta el siguiente
uniform float hdr_gain = 2.2;
uniform float wander = 1.0; // Con 0, solo el nervio y justo en el eje: así miden los tests la deformación
// De qué está hecho en este bioma, en [0, 1]: borde difuso, aspereza, chispas y nitidez.
uniform vec4 matter = vec4(0.35, 1.0, 0.7, 0.5);

instance uniform vec3 flame_color : source_color = vec3(1.0, 0.52, 0.20);
instance uniform vec3 edge_color : source_color = vec3(0.85, 0.22, 0.50);

instance uniform float bristles = 0.0; // 1 en un trazo de arco: hilos de luz en lugar de un cuerpo; 2 en unas gotas sueltas, que no llevan cinta; 3 en uno de viola: un velo; 4 en uno de clarinete: una línea y su vaho

varying float half_width;
varying float pressure;
varying float fullness; // En un soplo, 0 en la punta de la cinta y 1 donde ya tiene todo su ancho
varying float heat; // Cercanía a los campos activos
// Lo que solo cambia a lo largo del trazo, y despacio, se calcula por vértice: por píxel
// costaría el doble y no se notaría.
varying float sway; // Vaivén del cuerpo
varying vec2 ragged; // Deshilachado de cada borde
varying vec3 vein; // Nervio: desvío, brillo y brillo del segundo

// Hebras a lo ancho del trazo. Donde serían más finas que un píxel se funden en su media: si
// no, los tramos estrechos salen punteados.
float strands(float u, float across, float count) {
	return mix(0.5, noise(vec2(u, across * count)), smoothstep(1.2, 3.0, half_width / count));
}

float cross2(vec2 a, vec2 b) {
	return a.x * b.y - a.y * b.x;
}

// Por dentro de un giro cerrado, dos secciones seguidas de la cinta se cruzarían: sus triángulos se pisan y, como la luz
// se suma, sale una rayita clara de lado a lado. Cada una llega solo hasta donde se encuentra con la otra, tal como las
// dejan los campos. El cuerpo no se estrecha: solo se corta lo que se saldría por el otro lado del giro.
// Es _light_edges() de musical_stroke.gd. `out_dir` es el lado de este vértice; `beside`, hacia dónde queda la vecina y su
// normal. Vale el ancho propio para las dos: la más ancha se da cuenta siempre.
float part(float reach, vec2 rest, vec2 center, vec2 out_dir, vec2 beside) {
	vec2 along = vec2(-sin(beside.y), cos(beside.y));
	float ignored = 0.0;
	float unused;
	vec2 to_next = bend_axis(rest + SPACING * vec2(cos(beside.x), sin(beside.x)), along, ignored, unused) - center;
	vec2 next_dir = normalize(vec2(along.y, -along.x));
	float turn = cross2(out_dir, next_dir);
	if (abs(turn) < 1e-5) {
		return reach;
	}
	float at = cross2(to_next, next_dir) / turn;
	bool crossed = at > 0.0 && at < reach && abs(cross2(to_next, out_dir) / turn) < reach;
	return crossed ? KEPT_APART * at : reach;
}

void vertex() {
	bead = 0.0;
	facing = vec4(0.0);
	pulse = vec4(0.0);
	fullness = 1.0;
	if (CUSTOM0.w > DROP_FLAG - 0.5) { // El cuadro de una gota suelta: viaja entero con su centro
		vec2 ignored = vec2(1.0, 0.0);
		float unused = 0.0;
		float reached;
		vec4 way;
		vec4 beat;
		UV = open_drop(UV, CUSTOM0.x, CUSTOM0, CUSTOM1, vec3(0.60, 1.05, 4.0), way, beat);
		bead = CUSTOM1.z;
		facing = way;
		pulse = beat;
		VERTEX = bend_axis(VERTEX, ignored, unused, reached) + UV;
		heat = reached;
		half_width = CUSTOM0.x;
		pressure = CUSTOM0.w - (pulse.w > 0.5 ? PULSE_FLAG : DROP_FLAG);
		sway = 0.0;
		ragged = vec2(0.0);
		vein = vec3(0.0);
	} else {
		// Se deforma el eje del trazo (la misma referencia que usa la CPU) y la cinta se
		// reconstruye perpendicular a él: así conserva su grosor en las curvas.
		vec2 offset = CUSTOM0.xy;
		float side = sign(UV.y);
		float curvature = CUSTOM0.z;
		vec2 bent = vec2(-offset.y, offset.x) * side;
		float reached;
		vec2 center = bend_axis(VERTEX - offset, bent, curvature, reached);
		heat = reached;
		half_width = length(offset);
		half_width *= fit(half_width, curvature);
		vec2 out_dir = normalize(vec2(bent.y, -bent.x)) * side;
		float whole = half_width * REACH;
		float reach = min(part(whole, VERTEX - offset, center, out_dir, CUSTOM1.xy), part(whole, VERTEX - offset, center, out_dir, CUSTOM1.zw));
		VERTEX = center + out_dir * reach;
		pressure = CUSTOM0.w;
		if (bristles > 3.5) { // Aquí cuenta lo que se apretó, no la carga: se deshace LOAD_CURVE
			fullness = abs(UV.y) - 1.0;
			pressure = max(pressure / mix(0.85, 1.0, fullness) - MIN_LOAD, 0.0) / (1.0 - MIN_LOAD);
			pressure *= pressure;
		}
		UV.y = side * reach;

		float u = UV.x;
		float s = seed * 13.0;
		sway = wander * 0.34 * (noise(vec2(u * 0.011 + s, seconds * 0.16)) - 0.5);
		ragged = vec2(noise(vec2(u * 0.045 + s, seconds * 0.12 - 4.0)), noise(vec2(u * 0.045 + s, seconds * 0.12 + 4.0))) - 0.5;
		vein = vec3(wander * 0.30 * (noise(vec2(u * 0.013 + s, 3.0 + seconds * 0.09)) - 0.5),
				0.45 + 0.60 * noise(vec2(u * 0.021 - seconds * 0.22, s)),
				wander * noise(vec2(u * 0.017 + seconds * 0.14, s + 5.0)));
	}
}

// Una gota suelta en reposo: núcleo vivo, velo, el contorno encendido por un lado y un halo corto. `d`, px desde su centro.
vec3 loose_drop(vec2 d, vec3 core_color) {
	float own = bead * 91.0;
	vec2 l = laid(d);
	float r = length(l) * (1.0 + 0.85 * lumps(l, own * TAU)) / half_width + (noise(d * 0.10 + own) - 0.5) * 0.12;
	float body = smoothstep(1.12, 0.35, r);
	float veil = 0.55 + 0.75 * noise(l * 0.13 + own + vec2(0.08 * seconds, 0.0));
	float heart = length(l - half_width * vec2(0.20, -0.16)) / half_width;
	float core = exp(-heart * heart / 0.04) + 0.42 * exp(-heart * heart / 0.2116);
	float lit = 0.30 + 0.70 * smoothstep(-0.6, 1.0, dot(normalize(l + 1e-3), vec2(0.75, -0.66)));
	float glow = max(1.0 - length(d) / (1.6 * half_width + 9.0), 0.0); // Se apaga antes del borde de su cuadro
	vec3 light = core_color * core * body * 0.95 + flame_color * body * veil * 0.30
			+ mix(flame_color, edge_color, 0.22) * filament(r, 0.86, 0.15) * lit * 0.60 + (0.65 * flame_color + 0.35 * edge_color) * glow * glow * 0.15;
	for (float k = 0.0; k < 3.0; k++) {
		vec4 at = splashed(k, half_width, 0.5);
		light += core_color * 0.7 * exp(-dot(d - at.xy, d - at.xy) / (0.7 + 0.03 * half_width)) * smoothstep(0.55 + 0.10 * k, 0.80 + 0.08 * k, pressure);
	}
	return light * 1.35;
}

// Su nota acaba de sonar: las crestas brillan en las puntas y el núcleo se enciende, con el resplandor pegado al contorno.
vec3 struck_drop(vec2 d) {
	vec2 l = laid(d);
	vec2 m = liquid(l, half_width, bead * 91.0 * TAU);
	float t = pulse.y;
	float fall = pulse.z;
	float fine = step(6.5, pulse.w);
	float r = length(l) / half_width;
	float inside = smoothstep(0.8, -0.9, m.x);
	float crest = filament(m.x, -0.7, mix(1.35, 1.05, fine));
	float spine = pow(m.y / max(abs(pulse.x), 1e-3), mix(9.0, 5.0, fine)) * inside * smoothstep(0.30, 0.85, r) * abs(pulse.x);
	vec3 hot = mix(flame_color, vec3(1.0, 0.94, 0.84), 0.62);
	vec3 light = hot * (exp(-r * r / 0.09) * 1.9 + exp(-r * r / 0.34) * 0.55) * exp(-t / (0.55 * fall))
			+ flame_color * inside * (0.16 + 0.16 * m.y)
			+ mix(flame_color, hot, clamp(1.6 * m.y, 0.0, 1.0)) * crest * (0.24 + 1.9 * m.y * m.y + 0.35 * m.y)
			+ hot * spine * 0.75
			+ flame_color * exp(-max(m.x, 0.0) / 2.4) * mix(0.13, 0.08, fine);
	float room = 1.12 * (half_width + facing.w) + 5.0;
	float keep = exp(-t / (1.15 * fall)) * (1.0 - smoothstep(0.7 * LIFE * fall, LIFE * fall, t)) * smoothstep(0.0, 0.02, t);
	return light * smoothstep(0.0, 5.0, room - max(abs(d.x), abs(d.y))) * keep * mix(0.65, 1.15, pressure) * chime.y * 1.4;
}

// El arco de la viola: un velo que cubre toda la cinta, con tres o cuatro hilos anchos que se mecen. La presión lo carga. Devuelve cuánto
// hay de velo y cuánto de hilo. `w`, la distancia al eje, en medios anchos.
vec2 silk(float u, float w, float s) {
	float drift = noise(vec2(u * 0.0075 + s, 5.0 + wander * seconds * 0.05)) - 0.5;
	float body = 1.0 - smoothstep(0.30, 1.16, abs(w) + 0.22 * (w < 0.0 ? ragged.x : ragged.y));
	float lane = w * 1.65 + 1.1 * drift + s;
	float k = floor(lane);
	float fold = 0.5 - 0.5 * cos(TAU * (lane - k));
	fold *= fold * fold * (0.25 + 1.0 * noise(vec2(u * 0.009 + k * 7.3 - wander * seconds * 0.04, s)));
	fold *= smoothstep(3.0, 11.0, half_width); // En las puntas, donde la cinta se cierra, no se juntan en un haz
	return vec2(body * (0.20 + 1.45 * noise(vec2(u * 0.014 + s, w * 1.1 + 20.0))), fold * body);
}

void fragment() {
	// UV en píxeles: x = longitud recorrida, y = distancia al eje.
	float u = UV.x;
	float v = UV.y / max(half_width, 0.01); // El cuerpo llega a 1; la cinta, a REACH
	float s = seed * 13.0;
	float time = seconds;

	vec3 pure = flame_color / max(max(flame_color.r, flame_color.g), max(flame_color.b, 0.05));
	vec3 core_color = mix(flame_color, mix(pure, vec3(1.0, 0.96, 0.90), 0.42), 0.50); // Claro, pero de su color
	vec3 light = vec3(0.0);
	vec2 veil = vec2(0.0);
	float aside = 0.0; // De un soplo: la distancia a la línea, lo que se ve de ella, hasta dónde llega el vaho y dónde se deshace
	float line = 0.0;
	float room = 1.0;
	float edge = 0.0;
	if (bristles < 0.5) { // El pincel de los bucles; los demás no lo pagan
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
		light = core_color * (nerve + 0.45 * second) + flame_color * bristle * body * tooth * wander * 0.60
				+ edge_color * exp(-2.3 * w * w) * mix(0.16, 0.34, matter.x);
	} else if (bristles > 3.5) { // El soplo del clarinete: un hilo fino con un vaho tenue
		aside = UV.y - 8.0 * vein.x * fullness;
		float line_width = mix(0.95, 1.75, pressure);
		line = exp(-aside * aside / (line_width * line_width)) * smoothstep(0.0, 0.40, fullness);
		float mist = 0.55 + 0.9 * noise(vec2(u * 0.017 + s - time * 0.05, 2.2 * v + 20.0 + time * 0.06));
		room = open_room(half_width, fullness);
		edge = melt(UV.y, half_width, fullness);
		light = core_color * line * (0.4125 + 0.75 * vein.y) * mix(0.75, 1.05, pressure)
				+ (0.7 * flame_color + 0.3 * edge_color) * cloud(u, UV.y, room, 0.12, s, 1.0) * mist * edge * mix(0.07, 0.13, pressure);
	} else if (bristles > 2.5) {
		veil = silk(u, v, s);
		light = flame_color * veil.x * mix(0.07, 0.18, pressure) + mix(flame_color, core_color, 0.55) * veil.y * mix(0.36, 0.72, pressure)
				+ edge_color * veil.x * (1.0 - exp(-2.0 * v * v)) * 0.20;
	} else if (bristles > 1.5) {
		light = pulse.w > 0.5 ? struck_drop(UV) : loose_drop(UV, core_color);
	} else { // El arco del cello
		vec2 hair = comb(u, UV.y - wander * 1.2 * sway * min(half_width, 8.0), half_width, pressure, 1.15, s); // La luz se suma: más gruesas, se harían un bloque
		float glow = exp(-2.6 * v * v);
		light = mix(flame_color, core_color, 0.10 + 0.70 * hair.y * hair.y) * hair.x * mix(0.70, 0.62, pressure) * (0.55 + 0.60 * hair.y) * (0.75 + 0.35 * vein.y)
				+ flame_color * glow * mix(0.05, 0.20, pressure) + edge_color * glow * 0.12;
	}
	vec3 thread = vec3(0.0);
	if (passing.z > 0.0 && bristles > 3.5) { // El aire se despega en jirones que se rizan, se van y se deshacen: no vuelven
		vec3 b = breath(u, UV.y, half_width, pressure, BREATH_AGES, 0.13);
		float blow = max(b.y, 0.9 * b.z);
		if (blow > 0.002) {
			float off = 1.25 * (1.0 - exp(-3.4 * b.x)) + 0.25 * b.z;
			float w = curls(u, UV.y, room, off, b.x, s) * b.y * edge;
			thread = mix(flame_color, edge_color, 0.5 * b.x) * w * mix(0.32, 0.74, pressure)
					+ flame_color * 0.22 * b.z * edge * cloud(u, UV.y, room, 0.40, s, 1.0)
					+ mix(pure, vec3(1.0, 0.96, 0.90), 0.62) * line * blow * mix(0.35, 0.95, pressure);
		}
	} else if (passing.z > 0.0 && bristles > 2.5) { // Una onda a todo lo ancho, que enciende el velo y tarda en irse
		float bow_front = u + 0.75 * half_width * v * v; // Redondo, como en left_behind()
		float wake = max(swept_by(trail, passing.y, bow_front, half_width, SILK_AGES), swept_by(trail_before, passing.w, bow_front, half_width, SILK_AGES)) * passing.z;
		float ahead = (bow_front - trail.x + 0.4 * half_width) / (10.0 + 0.9 * half_width);
		float tip = exp(-ahead * ahead) * passing.x * passing.z;
		vec3 pale = mix(pure, vec3(1.0, 0.96, 0.90), 0.40);
		thread = mix(flame_color, pale, 0.15 + 0.50 * wake) * (veil.x * (0.24 * wake + 0.20 * tip) + veil.y * (0.60 * wake + 0.25 * tip)) * mix(0.60, 1.0, pressure);
		light *= 1.0 + 0.8 * wake;
	} else if (passing.z > 0.0) { // Un hilo de luz por donde va el arco, más grueso y vivo cuanto más aprieta
		float wake = left_behind(u, UV.y, half_width, LIGHT_AGES);
		float axis = UV.y - wander * 1.2 * sway * min(half_width, 8.0);
		float thick = mix(0.9, 3.4, pressure);
		float ahead = u - trail.x;
		float tip = exp(-(ahead * ahead + axis * axis) / pow(mix(4.0, 15.0, passing.x), 2.0)) * smoothstep(0.0, 0.10, passing.x) * passing.z;
		vec3 white_hot = mix(pure, vec3(1.0, 0.96, 0.90), 0.62);
		thread = white_hot * (exp(-axis * axis / (thick * thick)) * wake * mix(0.45, 1.15, pressure) + tip * mix(0.35, 1.0, passing.x));
		light *= 1.0 + 1.3 * wake; // y enciende las hebras que roza
	}

	// Lo que toca su capa: atenuado si calla, vivo si suena y con chispas al atacar. Un arco calla casi siempre: más atenuado.
	if (pulse.w < 0.5) {
		light *= mix(bristles > 1.5 ? 0.62 : 0.42, 1.0, pressure) * mix(bristles > 3.5 ? 0.30 : (bristles > 2.5 || bristles > 0.5 && bristles < 1.5 ? 0.26 : 0.42), 1.0, activity)
				* (1.0 + 0.12 * beat_pulse * activity);
	}
	light *= 1.0 + 0.60 * heat;
	if (spark > 0.01) {
		vec2 cell = vec2(floor(u / 21.0), strike);
		vec2 d = abs(vec2(u - (cell.x + 0.2 + 0.6 * hash(cell)) * 21.0,
				UV.y - (hash(cell + 7.0) - 0.5) * half_width * 1.3));
		float star = exp(-dot(d, d) / 5.0) + 0.55 * (exp(-d.x / 1.1 - d.y / 4.5) + exp(-d.y / 1.1 - d.x / 4.5));
		light += mix(flame_color, vec3(1.0), 0.7) * step(0.52, hash(cell + 2.0)) * star * spark * matter.z * 1.6;
	}
	light += thread;
	// Las puntas se afinan hasta desaparecer, y nada llega al borde de la cinta. El vaho ya se deshace antes (melt).
	light *= bead > 0.0 ? 1.0 : smoothstep(0.0, 2.6, half_width) * (bristles > 3.5 ? 1.0 : smoothstep(REACH, 1.05, abs(v)));
	COLOR = vec4(light * hdr_gain * brightness, 1.0);
}
