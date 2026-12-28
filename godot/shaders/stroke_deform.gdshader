shader_type canvas_item;
render_mode unshaded, blend_add;
// Los trazos de noche: luz que se suma. En papel los pinta strokes/dry.gdshader o strokes/water.gdshader.
#include "res://shaders/strokes/ribbon.gdshaderinc"

const float REACH = 1.45; // La cinta sobresale del cuerpo del trazo: ahí se deshilacha el borde. Es LIGHT_REACH en musical_stroke.gd
const float KEPT_APART = 0.995; // Como en musical_stroke.gd, igual que SPACING
const float SPACING = 8.0;
const vec4 LIGHT_AGES = vec4(0.0, 0.12, 0.4, 1.0); // Como en bow.gd

uniform float seconds = 0.0; // El reloj de la obra (painting.gd), no TIME: a paso fijo sale lo mismo
uniform float beat_pulse = 0.0; // 1 en cada beat y decae hasta el siguiente
uniform float hdr_gain = 2.2;
uniform float wander = 1.0; // Con 0, solo el nervio y justo en el eje: así miden los tests la deformación
// De qué está hecho en este bioma, en [0, 1]: borde difuso, aspereza, chispas y nitidez.
uniform vec4 matter = vec4(0.35, 1.0, 0.7, 0.5);

instance uniform vec3 flame_color : source_color = vec3(1.0, 0.52, 0.20);
instance uniform vec3 edge_color : source_color = vec3(0.85, 0.22, 0.50);

instance uniform float bristles = 0.0; // 1 en un trazo de arco: hilos de luz en lugar de un cuerpo; 2 en unas gotas sueltas, un hilo y sus gotas

varying float half_width;
varying float pressure;
varying float heat; // Cercanía a los campos activos
// Lo que solo cambia a lo largo del trazo, y despacio, se calcula por vértice: por píxel
// costaría el doble y no se notaría.
varying float sway; // Vaivén del cuerpo
varying vec2 ragged; // Deshilachado de cada borde
varying vec3 vein; // Nervio: desvío, brillo y brillo del segundo
varying float bead; // En una gota suelta, su azar, en (0, 1]; en una cinta, 0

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
	if (CUSTOM0.w > 2.5) { // El cuadro de una gota suelta (MusicalStroke._drop_arrays): viaja entero con su centro
		vec2 ignored = vec2(1.0, 0.0);
		float unused = 0.0;
		float reached;
		VERTEX = bend_axis(VERTEX - CUSTOM0.xy, ignored, unused, reached) + CUSTOM0.xy;
		heat = reached;
		half_width = CUSTOM0.z;
		pressure = CUSTOM0.w - 3.0;
		bead = CUSTOM1.z;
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
		UV.y = side * reach;
		pressure = CUSTOM0.w;

		float u = UV.x;
		float s = seed * 13.0;
		sway = wander * 0.34 * (noise(vec2(u * 0.011 + s, seconds * 0.16)) - 0.5);
		ragged = vec2(noise(vec2(u * 0.045 + s, seconds * 0.12 - 4.0)), noise(vec2(u * 0.045 + s, seconds * 0.12 + 4.0))) - 0.5;
		vein = vec3(wander * 0.30 * (noise(vec2(u * 0.013 + s, 3.0 + seconds * 0.09)) - 0.5),
				0.45 + 0.60 * noise(vec2(u * 0.021 - seconds * 0.22, s)),
				wander * noise(vec2(u * 0.017 + seconds * 0.14, s + 5.0)));
	}
}

// Una gota suelta: una cuenta de luz, con el borde encendido y un halo. `d`, px desde su centro.
vec3 loose_drop(vec2 d, vec3 core_color, vec3 pure) {
	float own = bead * 91.0;
	float r = length(d) * (1.0 + 0.8 * lumps(d, own * TAU)) / half_width;
	float body = smoothstep(mix(1.0, 1.12, matter.x), mix(0.88, 0.55, matter.x), r);
	float heart = length(d - half_width * vec2(-0.22, -0.26)) / half_width;
	float glow = max(1.0 - length(d) / (1.9 * half_width + 9.0), 0.0); // Se apaga antes del borde de su cuadro
	return core_color * (body * 0.34 + 0.75 * exp(-5.5 * heart * heart) * body) + flame_color * body * 0.30
			+ mix(flame_color, pure, 0.5) * filament(r, 0.88, 0.13) * 0.55 + (0.6 * flame_color + 0.4 * edge_color) * glow * glow * 0.20;
}

void fragment() {
	// UV en píxeles: x = longitud recorrida, y = distancia al eje.
	float u = UV.x;
	float v = UV.y / max(half_width, 0.01); // El cuerpo llega a 1; la cinta, a REACH
	float s = seed * 13.0;
	float time = seconds;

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

	if (bristles > 1.5) {
		float axis = UV.y - wander * 1.6 * sway;
		light = bead > 0.0 ? loose_drop(UV, core_color, pure)
				: (core_color * exp(-axis * axis / 1.3) * 0.62 + flame_color * exp(-axis * axis / 9.0) * 0.22) * (0.7 + 0.4 * vein.y) * smoothstep(0.6, 2.4, half_width);
	} else if (bristles > 0.5) {
		vec2 hair = comb(u, UV.y - wander * 1.2 * sway * min(half_width, 8.0), half_width, pressure, 1.15, s); // La luz se suma: más gruesas, se harían un bloque
		float glow = exp(-2.6 * v * v);
		light = mix(flame_color, core_color, 0.10 + 0.70 * hair.y * hair.y) * hair.x * mix(0.70, 0.62, pressure) * (0.55 + 0.60 * hair.y) * (0.75 + 0.35 * vein.y)
				+ flame_color * glow * mix(0.05, 0.20, pressure) + edge_color * glow * 0.12;
	}
	vec3 thread = vec3(0.0);
	if (passing.z > 0.0) { // Un hilo de luz por donde va el arco, más grueso y vivo cuanto más aprieta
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
	light *= mix(bristles > 1.5 ? 0.62 : 0.42, 1.0, pressure) * mix(bristles > 0.5 && bristles < 1.5 ? 0.26 : 0.42, 1.0, activity)
			* (1.0 + 0.12 * beat_pulse * activity + 0.60 * heat);
	if (spark > 0.01) {
		vec2 cell = vec2(floor(u / 21.0), strike);
		vec2 d = abs(vec2(u - (cell.x + 0.2 + 0.6 * hash(cell)) * 21.0,
				UV.y - (hash(cell + 7.0) - 0.5) * half_width * 1.3));
		float star = exp(-dot(d, d) / 5.0) + 0.55 * (exp(-d.x / 1.1 - d.y / 4.5) + exp(-d.y / 1.1 - d.x / 4.5));
		light += mix(flame_color, vec3(1.0), 0.7) * step(0.52, hash(cell + 2.0)) * star * spark * matter.z * 1.6;
	}
	light += thread;
	// Las puntas se afinan hasta desaparecer, y nada llega al borde de la cinta.
	light *= bead > 0.0 ? 1.0 : smoothstep(0.0, 2.6, half_width) * smoothstep(REACH, 1.05, abs(v));
	COLOR = vec4(light * hdr_gain * brightness, 1.0);
}
