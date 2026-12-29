// Los trazos en papel: carboncillo (cello), acuarela (viola), plumilla (arpa), lápiz (clarinete), gotas de
// gouache (celesta) y, en los que se tocan a mano, carbón peinado, gotas sueltas, una por nota, que se erizan al sonar, seda y soplo.
//
// Todo el grano se lee en coordenadas de la cinta (longitud recorrida y distancia al eje): está pegado al
// trazo, no cambia con el tiempo y viaja con él si el lápiz lo empuja. Debajo del grano queda siempre una
// película continua, así que la línea no se corta. La música nunca quita tinta: solo la templa.
//
// Cada material tiene su propio shader, sin los demás dentro: una GPU móvil paga también lo que no usa. Quien lo incluye define
// antes MEDIUM, su número (instance uniform medium), y stroke_paints.gd saca de ahí los otros. Lo que va a salir vacío se deja sin
// calcular, y el dibujo es el mismo: no cambiar el orden de las cuentas de hash() ni poner una condición delante, que con el redondeo
// mueve las gotas. Lo que incluye GRAIN_ASIDE son los px que se corre el grano.
#include "res://shaders/strokes/ribbon.gdshaderinc"
#include "res://shaders/strokes/drops.gdshaderinc"

uniform float swell = 0.0; // Onda suave que da una vuelta por beat, en [0, 1]
#ifdef ECHOED
uniform float turn = 0.0; // La vuelta de `swell`, en [0, 1)

instance uniform float ghost = 1.0; // Cuál de las tres repeticiones
varying flat float ghost_strength; // La fuerza que le queda
#endif
uniform float softness = 0.5; // Borde de la acuarela en este bioma (Biome.matter.x)

instance uniform vec3 pigment : source_color = vec3(0.17, 0.30, 0.44);
instance uniform float medium = 0.0; // De 0 a 8, en ese orden
instance uniform float fresh = 0.0; // 1 mientras está húmeda

varying float hw; // Medio ancho, en px
varying float gather; // 1 en el centro de un giro tan cerrado que el agua se junta
varying float pivot; // 1 en el pivote de un giro, que se deshace hacia fuera
varying vec2 brink; // Lo que falta, en px, para la costura con el otro brazo de una vuelta, a cada lado
varying float load; // Cuánta tinta deja la presión, en [0, 1]
varying float fullness; // En un soplo, 0 en la punta de la cinta y 1 donde ya tiene todo su ancho
varying vec2 spot; // Y px desde su centro: las repeticiones del Eco cambian el grano, no su sitio
// Lo que es igual en todo el trazo, leído una sola vez por vértice: en una GPU móvil, cada lectura por píxel cuesta.
varying flat vec4 same; // seed, activity, spark y brightness
varying flat vec3 tint; // tempered()
#if MEDIUM == 3
// Las seis pasadas del lápiz: por dónde va cada una y cuánto se ve. Cambian despacio a lo largo del trazo: basta con saberlo en cada vértice.
varying vec3 path_a;
varying vec3 path_b;
varying vec2 worn_a; // De la segunda en adelante: la primera se ve siempre
varying vec3 worn_b;
#endif
varying float echoed; // Cuánto Eco lleva pintado; solo lo leen sus repeticiones (echo.gdshaderinc)

const float FAR = 1024.0; // Como en musical_stroke.gd, igual que SEAM
const float SEAM = 2.4;
const vec4 INK_AGES = vec4(0.0, 0.35, 1.1, 2.6); // Como en bow.gd, igual que BREATH_INK_AGES
const vec4 BREATH_INK_AGES = vec4(0.0, 0.25, 0.8, 2.2);
const float WHOLE_STEPS = 500.0; // Como en musical_stroke.gd

float pad_of(int kind) { // INK_PAD de musical_stroke.gd: px de aire alrededor, por material
	return kind == 2 || kind == 4 ? 15.0 : (kind == 0 ? 7.0 : 6.0);
}

// Lo que suena, en la tinta: un poco más cálida y saturada. Nunca más pálida.
vec3 tempered() {
	float grey = dot(pigment, vec3(0.2126, 0.7152, 0.0722));
	vec3 vivid = clamp(mix(vec3(grey), pigment, 1.22) * vec3(1.10, 1.02, 0.94), 0.004, 1.0);
	return mix(max(pigment, vec3(0.004)), vivid, activity * (0.85 + 0.15 * swell));
}

void vertex() {
	same = vec4(seed, activity, spark, brightness);
	tint = tempered();
#ifdef ECHOED
	ghost_strength = (ghost < 1.5 ? 0.44 : (ghost < 2.5 ? 0.24 : 0.13)) * (1.0 + 0.16 * activity * pow(max(cos(TAU * (turn - ghost * 0.19)), 0.0), 6.0));
#endif
#if MEDIUM == 3
	float along = UV.x + GRAIN_ASIDE;
	float own = seed * 13.0;
	path_a = vec3(noise(vec2(along * 0.0085, own)), noise(vec2(along * 0.0085 + 9.0, own)), noise(vec2(along * 0.0085 + 18.0, own)));
	path_b = vec3(noise(vec2(along * 0.0085 + 27.0, own)), noise(vec2(along * 0.0085 + 36.0, own)), noise(vec2(along * 0.0085 + 45.0, own)));
	worn_a = vec2(noise(vec2(along * 0.0065 + 5.0, own + 1.0)), noise(vec2(along * 0.0065 + 10.0, own + 2.0)));
	worn_b = vec3(noise(vec2(along * 0.0065 + 15.0, own + 3.0)), noise(vec2(along * 0.0065 + 20.0, own + 4.0)), noise(vec2(along * 0.0065 + 25.0, own + 5.0)));
#endif
	bead = 0.0;
	facing = vec4(0.0);
	pulse = vec4(0.0);
	spot = CUSTOM0.xy;
	fullness = 1.0;
	if (CUSTOM0.w > DROP_FLAG - 0.5) { // El cuadro de una gota suelta: viaja entero con su centro
		vec2 ignored = vec2(1.0, 0.0);
		float unused = 0.0;
		float heat;
		hw = CUSTOM0.y;
		vec4 way;
		vec4 beat;
		UV = open_drop(UV, hw, CUSTOM0, CUSTOM1, vec3(0.55, 0.85, 3.0), way, beat);
		bead = CUSTOM1.z;
		facing = way;
		pulse = beat;
		VERTEX = bend_axis(VERTEX, ignored, unused, heat) + UV;
		spot = UV;
		load = mix(0.35, 1.0, CUSTOM0.w - (pulse.w > 0.5 ? PULSE_FLAG : DROP_FLAG));
		echoed = COLOR.a;
		gather = 0.0;
		pivot = 0.0;
		brink = vec2(1000.0);
	} else {
		float side = sign(UV.y);
		float opposite = (abs(UV.y) - 1.0) * FAR; // Hasta dónde llega el otro lado; 0, a un pivote
		float curvature = 0.0; // La del trazo en reposo ya está en CUSTOM1.z
		float heat;
		vec2 bent = vec2(-CUSTOM0.y, CUSTOM0.x) * side;
		vec2 center = bend_axis(VERTEX, bent, curvature, heat);
		echoed = COLOR.a;
		hw = CUSTOM1.x;
		load = CUSTOM1.y;
		if (medium > 7.5) { // Viaja sumado a la carga
			float steps = floor(0.5 * load);
			load -= 2.0 * steps;
			fullness = steps / WHOLE_STEPS;
		}
		float kept = fit(hw, curvature);
		hw *= kept;
		// CUSTOM1.z: hasta dónde llega este lado sin pisar el otro brazo de una curva. La cinta se corta ahí
		// pero el material no se encoge: el interior del giro queda lleno, sin agujero ni pliegue. Donde gira, el
		// lado de dentro está fijado a un pivote (CUSTOM1.zw) y trae ya su distancia al eje (CUSTOM0.z).
		float pinned = min(CUSTOM0.w, 1.0);
		gather = step(1.5, CUSTOM0.w);
		pivot = pinned;
		float across = side * mix(min(1.45 * hw + pad_of(int(medium)), CUSTOM1.z * kept), CUSTOM1.z * kept, pinned);
		UV.y = mix(across, CUSTOM0.z * kept, pinned);
		// Los dos brazos de una vuelta cerrada se solapan en la costura para que no asome el papel. Cada uno cede ahí lo que
		// pone el otro: pintada dos veces, sería una rayita por dentro del giro.
		float full = 1.45 * hw + pad_of(int(medium));
		float whole = abs(across) + min(opposite * kept, full);
		float mine = pinned < 0.5 && CUSTOM1.z * kept < full ? 0.0 : 2.0 * SEAM;
		float other = opposite > 0.0 && opposite * kept < full ? whole : 2.0 * SEAM + whole;
		brink = side < 0.0 ? vec2(mine, other) : vec2(other, mine);
		bent = normalize(bent);
		// Respira menos de un píxel, y solo cuando suena. El pivote de un giro no: cada sección lo mueve hacia un lado y, al
		// separarse, sus triángulos se pisan y salen motas.
		VERTEX = center + vec2(bent.y, -bent.x) * across * (1.0 + 0.030 * swell * activity * (1.0 - fresh) * (1.0 - pinned))
				+ bent * CUSTOM1.w * kept;
	}
}

// Una gota suelta en reposo: clara por dentro, con el pigmento hacia un lado, el borde fino e irregular y, si es fuerte, alguna
// salpicadura. `d`, px desde su centro.
vec2 loose_drop(vec2 d, float t, float b) {
	float own = bead * 91.0;
	vec2 l = laid(d);
	float r = length(l) * (1.0 + 0.95 * lumps(l, own * TAU)) + (noise(d * 0.10 + own) - 0.5) * 0.20 * hw + (noise(d * 0.42 + own * 2.0) - 0.5) * 0.9;
	float soft = 1.1 + 0.07 * hw;
	float inside = smoothstep(hw + 0.6 * soft, hw - soft, r);
	float pool = clamp(0.5 + 0.5 * dot(l, vec2(0.8, 0.6)) / hw, 0.0, 1.0);
	float rim = smoothstep(hw * 0.62, hw * 0.97, r) * inside;
	rim *= rim * mix(0.45, 1.0, pool) * mix(0.75, 1.25, b);
	float a = inside * (0.63 + 0.15 * load + 0.40 * (b - 0.5) + 0.12 * (t - 0.5) + 0.18 * pool * pool) + rim * 0.34;
	float rich = mix(0.56, 0.78, pool) + 0.22 * (b - 0.5) + 0.75 * rim;
	for (float k = 0.0; k < 4.0; k++) {
		vec4 at = splashed(k, hw, 0.85);
		float size = (0.5 + 0.085 * hw) * (1.25 - 0.24 * k) * (0.55 + 0.7 * at.z) * smoothstep(0.66 + 0.06 * k, 0.84 + 0.06 * k, load);
		a = max(a, 0.74 * smoothstep(size + 0.7, size - 0.6, length((d - at.xy) * (1.0 + 0.25 * at.zw))) * step(0.35, size));
	}
	return vec2(a, mix(0.62, rich, inside));
}

// Gotas de pincel en una rejilla a lo largo del trazo: x = interior, y = borde húmedo.
vec2 dab(float u, float yy, float gap, float radius, float shift, float salt) {
	float cell = floor(u / gap);
	vec2 best = vec2(0.0);
	float furthest = 1.38 * radius + 0.7; // Desde su centro, lo más lejos que llega una gota con su borde irregular
	if (0.80 * (abs(yy) - 0.5 * hw * shift) > furthest) {
		return best;
	}
	for (float i = -1.0; i <= 1.0; i++) {
		float k = cell + i;
		float h = hash(vec2(k, salt));
		float a = hash(vec2(k, salt + 5.0)) * TAU;
		vec2 d = vec2(u - (k + 0.5 + 0.35 * (hash(vec2(k, salt + 2.0)) - 0.5)) * gap,
				yy - (hash(vec2(k, salt + 3.0)) - 0.5) * hw * shift);
		float r = radius * (0.55 + 0.65 * h);
		if (0.80 * length(d) > 1.15 * r + 0.7) { // Lo mismo, con su propio tamaño
			continue;
		}
		d = mat2(vec2(cos(a), -sin(a)), vec2(sin(a), cos(a))) * d;
		d.x *= 0.80;
		float q = length(d);
		if (q > 1.15 * r + 0.7) {
			continue;
		}
		q += (noise(d * 0.35 + k) - 0.5) * r * 0.30;
		float inside = smoothstep(r + 0.7, r - 0.7, q);
		best = max(best, vec2(inside, smoothstep(r * 0.55, r * 0.95, q) * inside));
	}
	return best;
}

// Lo húmeda que está la tinta de un arco que vuelve a sonar: se moja al paso del lápiz y se seca detrás.
float wetness(float u, float yy) {
	if (passing.z <= 0.0) {
		return 0.0;
	}
	float ahead = u - trail.x;
	float drop = 5.0 + 0.7 * hw;
	float tip = exp(-(ahead * ahead + 0.5 * yy * yy) / (drop * drop)) * passing.x * passing.z;
	return clamp(left_behind(u + 7.0 * (noise(vec2(yy * 0.13, same.x * 13.0 + u * 0.02)) - 0.5), yy, hw, INK_AGES) * mix(0.55, 1.0, load) + tip, 0.0, 1.0);
}

// Lo que cede cada brazo de una vuelta en la costura.
float seam() {
	return clamp(brink.x / (2.0 * SEAM), 0.0, 1.0) * clamp(brink.y / (2.0 * SEAM), 0.0, 1.0);
}

// x: cuánto cubre; y: cuánto carga el color. `wet`, lo húmedo que está un arco (wetness).
vec2 material(int kind, float u, float yy, float wet) {
	float w = max(hw, 0.5);
	float v = yy / w;
	float s = same.x * 13.0;
	float thin = min(1.0, w / 7.0);
	vec2 px = vec2(u, yy) + same.x * vec2(977.0, 331.0) + bead * vec2(613.0, 271.0);
	float side = sign(yy);
	float slow = (noise(vec2(u * 0.022 + s, side * 3.0 + 8.0)) - 0.5) * thin;
	float quick = (noise(vec2(u * 0.11 + s, side * 7.0 + 8.0)) - 0.5) * thin;
	if (kind == 0 && abs(v) + slow * 0.20 + quick * 0.28 >= 1.12) { // Fuera del cuerpo solo queda su sombra
		return vec2(clamp(0.16 * exp(-1.5 * v * v) * load * (0.4 + blot(px)), 0.0, 1.0) * smoothstep(0.05, 0.75, hw) * seam(), 1.12);
	}
	if (kind == 1) {
		float out_at = (abs(v + 0.18 * thin * (noise(vec2(u * 0.012, s)) - 0.5))
				+ (slow * mix(0.22, 0.38, softness) + quick * 0.13) * smoothstep(1.0, 0.45, pivot)) * (1.0 - 0.5 * smoothstep(0.55, 0.95, gather));
		if (out_at >= 1.0 + 0.4 * mix(1.4 / w, 0.26, softness * 0.55 + 0.35 * fresh)) {
			return vec2(0.0, 1.12);
		}
	}
	float t = kind == 0 || kind == 5 ? 0.55 * tooth(px * 1.8) + 0.45 * tooth(px * 0.9 + 77.0) : tooth(px);
	float b = blot(px);
	float a = 0.0;
	float rich = 1.0;
	if (kind == 0) { // Carboncillo: película tenue y, encima, el diente del papel
		float r = abs(v) + slow * 0.20 + quick * 0.28;
		float body = 1.0 - smoothstep(0.55, 1.12, r);
		float streak = noise(vec2(u * 0.016 + s, v * 6.0 + 20.0)) * 0.6 + noise(vec2(u * 0.05, v * 15.0 + s + 40.0)) * 0.4;
		float film = mix(0.40, 0.58, load);
		float speck = smoothstep(0.56, 0.80, t + mix(0.08, 0.40, load) + 0.26 * (streak - 0.5) + 0.12 * (b - 0.5) - 0.55 * (1.0 - body) * thin)
				* smoothstep(0.0, 0.2, body);
		film *= body * mix(1.0, body * body, thin);
		a = (film + (1.0 - film) * speck) * mix(0.60, 0.95, load) + 0.16 * exp(-1.5 * v * v) * load * (0.4 + b);
		rich = 1.12;
	} else if (kind == 1) { // Acuarela: transparente por dentro, con el pigmento en el borde al secar
		// En el pivote se juntan muchas longitudes distintas: con su temblor, el borde sacaría rayitas en estrella.
		float r = abs(v + 0.18 * thin * (noise(vec2(u * 0.012, s)) - 0.5))
				+ (slow * mix(0.22, 0.38, softness) + quick * 0.13) * smoothstep(1.0, 0.45, pivot);
		r *= 1.0 - 0.5 * smoothstep(0.55, 0.95, gather);
		float soft = mix(1.4 / w, 0.26, softness * 0.55 + 0.35 * fresh);
		float inside = 1.0 - smoothstep(1.0 - soft, 1.0 + soft * 0.4, r);
		float rim = smoothstep(0.60, 0.95, r) * inside;
		float bloom = smoothstep(0.52, 0.64, noise(vec2(u * 0.013 + s, v * 0.9 + 3.0))) * thin;
		a = inside * max(0.24, mix(0.36, 0.76, load) + 0.36 * (b - 0.45) + 0.16 * (t - 0.5) - 0.12 * bloom + 0.13 * fresh)
				+ rim * mix(0.34, 0.10, fresh);
		rich = 1.12 + 0.8 * rim;
	} else if (kind == 2) { // Plumilla: línea nítida que engorda con la presión; apretando, sale otra fina que la acompaña
		float loose = min(1.0, w / 3.0);
		float r = abs(yy) + (quick * 1.6 + slow * w * 0.30) * loose;
		a = (1.0 - smoothstep(w - 0.8, w + 0.8, r)) * (0.96 + 0.30 * (b - 0.5)) * mix(0.70, 1.0, load);
		float dry = smoothstep(0.50, 0.80, noise(vec2(u * 0.035 + s, yy * 0.75 + 30.0))) * (1.0 - smoothstep(0.35, 0.75, load));
		a *= 1.0 - 0.30 * dry * smoothstep(0.3, 0.5, t);
		float off = (w + 5.5) * sin(u * 0.012 + s) + 3.0 * (noise(vec2(u * 0.03, s)) - 0.5);
		a = max(a, smoothstep(1.25, 0.35, abs(yy - off)) * 0.62 * smoothstep(0.45, 0.80, load)
				* smoothstep(0.22, 0.5, noise(vec2(u * 0.02 + 5.0, s)) + 0.2 * t));
		rich = 1.1;
	} else if (kind == 5) { // Carbón peinado: hebras paralelas sobre una película muy tenue
		float r = abs(v) + slow * 0.16 + quick * 0.18;
		float body = 1.0 - smoothstep(0.60, 1.08, r);
		vec2 hair = comb(u, yy, w, load, 1.45, s);
		float speck = smoothstep(0.46, 0.74, t + mix(0.10, 0.36, load) + 0.10 * (hair.y - 0.5));
		float film = mix(0.10, 0.30, load * load) * body;
		// Húmedo, el agua llena el grano y tiende una aguada entre las hebras, que se junta en el borde.
		speck = mix(speck, 1.0, 0.85 * wet);
		float pool = (1.0 - smoothstep(0.80, 1.02, r)) * (0.30 + 0.24 * b + 0.22 * smoothstep(0.55, 0.88, r)) * mix(0.75, 1.0, load);
		a = max(film * (0.75 + 0.5 * b), hair.x * mix(mix(0.50, 0.92, load), 1.0, 0.7 * wet) * mix(0.55, 1.0, speck));
		a += (1.0 - a) * pool * wet;
		rich = 1.12 + 0.75 * wet;
	} else { // Gotas sueltas
		vec2 drop = loose_drop(spot, t, b);
		a = drop.x;
		rich = drop.y;
	}
	return vec2(clamp(a, 0.0, 1.0) * smoothstep(0.05, 0.75, hw) * seam(), rich);
}

// Seda, el arco de la viola: una aguada con tres o cuatro vetas anchas y suaves, como pliegues, que la presión carga. Es un material
// más, pero solo lo tienen las aguadas (water.gdshader). Húmeda, el borde se funde hacia dentro, los pliegues se corren y el pigmento
// se junta en medio; con `wet` a 0 no queda nada de eso.
vec2 silk(float u, float yy, float wet) {
	float w = max(hw, 0.5);
	float v = yy / w;
	float s = same.x * 13.0;
	float thin = min(1.0, w / 9.0);
	vec2 px = vec2(u, yy) + same.x * vec2(977.0, 331.0);
	float b = blot(px);
	float side = sign(yy) * 3.0 + 8.0;
	float calm = smoothstep(1.0, 0.45, pivot); // En un pivote se juntan muchas longitudes: ahí, ni temblor ni vetas
	float drift = (noise(vec2(u * 0.0075 + s, 5.0)) - 0.5) * thin;
	float r = abs(v + 0.16 * drift) + ((noise(vec2(u * 0.020 + s, side)) - 0.5) * 0.24 + (noise(vec2(u * 0.10 + s, side)) - 0.5) * 0.07) * thin * calm;
	r *= 1.0 - 0.5 * smoothstep(0.55, 0.95, gather);
	float damp = max(wet, 0.8 * fresh);
	float inside = 1.0 - smoothstep(mix(0.86, 0.34, damp) - 0.6 / w, 1.03 + 0.6 / w, r);
	float rim = smoothstep(0.66, 0.93, r) * inside * (1.0 - damp);
	float lane = v * 1.55 + 1.1 * drift + s;
	float k = floor(lane);
	float fold = 0.5 - 0.5 * cos(TAU * (lane - k));
	// Cada una va y viene, y en las puntas, donde la cinta se cierra, no se juntan en un haz.
	fold *= smoothstep(0.15, 0.75, noise(vec2(u * 0.011 + k * 7.3, s))) * smoothstep(3.0, 11.0, w) * calm * mix(1.0, 0.40, damp);
	float a = inside * max(0.12, mix(0.17, 0.46, load) + 0.24 * (b - 0.45) + 0.10 * (tooth(px) - 0.5) + fold * mix(0.18, 0.36, load))
			+ rim * 0.20 + damp * inside * (0.10 + 0.24 * max(1.0 - r * r, 0.0)) * mix(0.7, 1.0, load);
	return vec2(clamp(a, 0.0, 1.0) * smoothstep(0.05, 7.0, hw) * seam(), 1.12 + 0.55 * rim + 0.25 * fold + 0.35 * wet);
}

// Soplo, el del clarinete: una línea nítida de grafito con un difumino leve, corrido con el dedo. Al sonar se abre una nube pegada a ella
// que se recoge; con `passing` a 0 no queda nada. `other`, px que se corre el grano.
vec2 blown(float u, float yy, float other) {
	float s = same.x * 13.0;
	float along = u + other;
	vec2 px = vec2(along, yy) + same.x * vec2(977.0, 331.0);
	float t = 0.55 * tooth(px * 1.8) + 0.45 * tooth(px * 0.9 + 77.0);
	float air = clamp((load - 0.36) / 0.55, 0.0, 1.0); // Lo que se apretó
	float calm = smoothstep(1.0, 0.45, pivot); // En un pivote se juntan muchas longitudes
	vec3 b = breath(u, yy, hw, air, BREATH_INK_AGES, 0.16);
	float blow = max(b.y, 0.9 * b.z);
	float line_width = mix(0.75, 1.75, air) * smoothstep(0.0, 0.35, fullness);
	float axis = yy - 1.3 * (noise(vec2(along * 0.021 + s, 5.0)) - 0.5) - 0.7 * (noise(vec2(along * 0.11 + s, 9.0)) - 0.5);
	float speck = smoothstep(0.40, 0.74, t + mix(0.06, 0.26, load));
	float line = (1.0 - smoothstep(line_width - 0.55, line_width + 0.75, abs(axis))) * mix(0.56, 1.0, speck) * mix(0.74, 0.97, load);
	line += (1.0 - line) * 0.22 * blow * exp(-axis * axis / 3.0);
	float room = open_room(hw, fullness);
	float edge = melt(yy, hw, fullness);
	float a = cloud(along, yy, room, 0.0, s, calm) * mix(0.20, 0.30, air) * edge;
	if (blow > 0.002) { // Tarda más en abrirse que en verse: así el frente acaba en punta
		float open = max(sqrt(b.y) * smoothstep(0.0, 0.30, b.x), 0.45 * b.z);
		a = max(a, cloud(along, yy, room, open, s, calm) * blow * edge * mix(0.46, 0.76, air));
	}
	a *= 0.45 + smoothstep(0.30, 0.78, t);
	a = clamp(line + (1.0 - line) * a, 0.0, 1.0);
	return vec2(a * smoothstep(0.05, 0.75, hw) * seam(), 1.05);
}

#if MEDIUM == 3
// Una pasada del lápiz: lo que pinta en `v` la número `k`, que se tuerce según `path`. Lejos de su eje, nada.
float pass_of(float v, float k, float path, float w, float s, float thin) {
	bool main = k < 0.5;
	float at = main ? 0.0 : (mod(k, 2.0) * 2.0 - 1.0) * ceil(k * 0.5) * 0.31;
	return filament(v, at + (main ? 0.35 : 0.62) * (path - 0.5) * thin, 0.10 + 0.9 / w + 0.07 * hash(vec2(k, s)));
}

float shown(float k, float worn) {
	return smoothstep(0.12 * k, 0.12 * k + 0.35, load) * smoothstep(0.22, 0.48, worn + 0.30 * load);
}

// Lápiz: una línea que no se corta; al apretar se suman pasadas de boceto y sombreado.
vec2 pencil(float u, float yy) {
	float w = max(hw, 0.5);
	float v = yy / w;
	float s = same.x * 13.0;
	float thin = min(1.0, w / 7.0);
	vec2 px = vec2(u, yy) + same.x * vec2(977.0, 331.0);
	float sum = pass_of(v, 0.0, path_a.x, w, s, thin);
	if (load > 0.12) { sum += pass_of(v, 1.0, path_a.y, w, s, thin) * shown(1.0, worn_a.x); }
	if (load > 0.24) { sum += pass_of(v, 2.0, path_a.z, w, s, thin) * shown(2.0, worn_a.y); }
	if (load > 0.36) { sum += pass_of(v, 3.0, path_b.x, w, s, thin) * shown(3.0, worn_b.x); }
	if (load > 0.48) { sum += pass_of(v, 4.0, path_b.y, w, s, thin) * shown(4.0, worn_b.y); }
	if (load > 0.60) { sum += pass_of(v, 5.0, path_b.z, w, s, thin) * shown(5.0, worn_b.z); }
	if (abs(v) < 1.05) {
		sum += (1.0 - smoothstep(0.70, 1.05, abs(v))) * load * load * 0.34 * noise(vec2(u * 0.10 + v * 1.6, v * 0.8 + s + 4.0));
	}
	if (sum < 0.001) { // Entre pasada y pasada, papel
		return vec2(0.0, 1.05);
	}
	float t = 0.55 * tooth(px * 1.8) + 0.45 * tooth(px * 0.9 + 77.0);
	float a = min(1.0, sum) * (0.48 + 0.52 * smoothstep(0.52, 0.80, t + mix(0.06, 0.24, load))) * mix(0.64, 0.96, load);
	return vec2(clamp(a, 0.0, 1.0) * smoothstep(0.05, 0.75, hw) * seam(), 1.05);
}
#endif

// Gouache, el de la celesta: un hilo de pincel fino del que cuelgan gotas y salpicaduras, más gordas al apretar.
vec2 gouache(float u, float yy) {
	float w = max(hw, 0.5);
	float s = same.x * 13.0;
	float thin = min(1.0, w / 7.0);
	vec2 px = vec2(u, yy) + same.x * vec2(977.0, 331.0);
	vec2 m = vec2(0.0);
	if (load > 0.24) {
		m = max(max(dab(u, yy, 17.0, clamp(w * 0.48, 1.0, 15.0), 0.7, s), dab(u, yy, 29.0, clamp(w * 0.52, 0.8, 20.0), 1.5, s + 20.0)),
				0.92 * dab(u, yy, 12.0, clamp(w * 0.18, 0.6, 5.0), 2.7, s + 40.0));
	}
	m *= smoothstep(0.24, 0.42, load);
	float thread = mix(0.75, 1.5, load);
	float hair = smoothstep(thread + 0.7, thread - 0.6, abs(yy - 1.6 * thin * sin(u * 0.05 + s)));
	if (m.x + hair <= 0.0) { // Ni gota ni hilo
		return vec2(0.0, 1.05);
	}
	float a = max(m.x * (0.95 + 0.30 * (blot(px) - 0.5)) + m.y * 0.25, hair * mix(0.62, 0.80, load) * (0.85 + 0.3 * tooth(px)));
	return vec2(clamp(a, 0.0, 1.0) * smoothstep(0.05, 0.75, hw) * seam(), 1.05 + 1.25 * m.y);
}

// Lo que tapa: el soplo o cualquiera de los secos. `other`, como en watercolour().
vec2 drawn(float u, float yy, float other) {
#if MEDIUM == 8
	return blown(u, yy, other);
#elif MEDIUM == 3
	return pencil(u + other, yy);
#elif MEDIUM == 4
	return gouache(u + other, yy);
#elif MEDIUM == 5
	return material(MEDIUM, u + other, yy, wetness(u, yy));
#else
	return material(MEDIUM, u + other, yy, 0.0);
#endif
}

// La acuarela de los bucles o la seda. `other`, px que se corre el grano.
vec2 watercolour(float u, float yy, float other) {
#if MEDIUM == 7
	return silk(u + other, yy, wetness(u, yy));
#else
	return material(MEDIUM, u + other, yy, 0.0);
#endif
}

// Al atacar una nota, unas gotitas alrededor de la línea, que se secan enseguida.
float splash(float u, float yy) {
	if (same.z < 0.02) {
		return 0.0;
	}
	vec2 cell = vec2(floor(u / 26.0), strike);
	float side = hash(cell + 7.0) < 0.5 ? -1.0 : 1.0;
	vec2 d = vec2(u - (cell.x + 0.2 + 0.6 * hash(cell)) * 26.0, yy - side * (hw + 3.0 + 7.0 * hash(cell + 3.0)));
	return step(0.45, hash(cell + 2.0)) * smoothstep(1.0, 0.0, length(d) - 0.8 - 1.8 * hash(cell + 4.0)) * min(same.z, 1.0) * 0.7;
}

// Su nota acaba de sonar: una sola masa de tinta, más oscura en el borde y en las puntas, con un brillo húmedo. Al recogerse sale un
// anillo capilar y, al acabar, el papel queda como estaba. Con el alfa ya multiplicado.
vec4 struck_drop(vec2 d) {
	vec2 px = d + same.x * vec2(977.0, 331.0) + bead * vec2(613.0, 271.0); // El grano de la gota que tiene debajo
	float b = blot(px);
	vec2 l = laid(d);
	vec2 m = liquid(l, hw, bead * 91.0 * TAU);
	vec3 colour = tint;
	float t = pulse.y;
	float life = LIFE * pulse.z;
	float push = abs(pulse.x);
	float keep = (1.0 - smoothstep(0.35 * life, life, t)) * smoothstep(0.0, 0.03, t);
	float inside = smoothstep(0.8, -0.9, m.x);
	float skin = filament(m.x, -1.7, 1.7) * inside;
	float shine = smoothstep(1.0, 0.35, length((d - hw * vec2(-0.34, -0.38)) * vec2(0.85, 1.5)) / (0.23 * hw)) * min(1.0, 2.2 * push) * inside;
	float rich = 0.50 + 0.20 * push + 0.34 * skin + 0.30 * m.y + 0.30 * (b - 0.5) + 0.10 * (tooth(px) - 0.5) - 0.06 * smoothstep(0.0, -0.55 * hw, m.x);
	float a = inside * (0.95 + 0.05 * b) * keep;
	float u = clamp((t - 1.05 * pulse.z) / (1.15 * pulse.z), 0.0, 1.0);
	float out_to = hw * 1.06 + (0.52 * hw + 5.0) * (1.0 - (1.0 - u) * (1.0 - u));
	float ring = filament(length(l), out_to * (1.0 + 0.035 * cos(pulse.w * atan(l.y, l.x + 1e-4)) * (1.0 - u)), mix(1.15, 0.7, u))
			* smoothstep(0.0, 0.10, u) * (1.0 - u) * (1.0 - u) * 0.72 * mix(0.6, 1.0, (load - 0.35) / 0.65);
	vec3 ink = mix(pow(colour, vec3(rich)), vec3(0.93, 0.91, 0.86), 0.62 * shine);
	return vec4(ink * a * (1.0 - ring) + pow(colour, vec3(0.8)) * ring, a * (1.0 - ring) + ring) * chime.y;
}
