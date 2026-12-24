// Base común de las tarjetas de escena. Cada shader la incluye, define sus piezas
//   float hero(vec2 p)            distancia con signo a la silueta de la criatura
//   vec3 back(vec2 p, float px)   lo que hay detrás
//   vec4 front(vec2 p, float px)  lo que hay delante (rgb, opacidad)
//   vec3 paint(vec2 p, vec3 color, float px)   detalles sobre el cuerpo, bajo la cara
// y las constantes HERO_DEPTH, FACE, EYE_GAP y SHINE, e incluye card_body.gdshaderinc.
//
// `p` va de -1 a 1 a lo ancho de la tarjeta, con la Y hacia arriba. `px` es medio píxel.
// Los colores se calculan en sRGB, tal como se ven, y card_body los pasa a lineal al final.

uniform vec2 card_half = vec2(52.0, 58.0); // px, ya con la escala del rebote
uniform vec2 quad_size = vec2(180.0, 190.0); // px
uniform float clock = 0.0; // s; corre más despacio mientras duerme
uniform float hover = 0.0;
uniform float active = 0.0;
uniform float queued = 0.0;
uniform float progress = 0.0; // De la espera hasta la frontera de compás
uniform float beat_pulse = 0.0;
uniform float flash = 0.0; // Al entrar la escena; decae
uniform float eyes = 0.0; // 0 = dormida, 1 = ojos abiertos
uniform float jump = 0.0;
uniform float squash = 1.0; // Alto de la criatura; el ancho compensa
uniform float fade = 1.0;
uniform vec3 body; // sRGB sin convertir: por eso no llevan source_color
uniform vec3 shade;
uniform vec3 sky_top;
uniform vec3 sky_bottom;
uniform float flower_seed = 0.0;
uniform float petals = 5.0;

float hash(float n) {
	return fract(sin(n * 127.1) * 43758.5453);
}

// Reparto homogéneo y sin filas para las motas que suben.
float spread(float n) {
	return fract(n * 0.569 + n * n * 0.137);
}

// Unión suave: funde dos formas como si fueran de gelatina.
float blend(float a, float b, float k) {
	float h = max(k - abs(a - b), 0.0) / k;
	return min(a, b) - h * h * k * 0.25;
}

float ball(vec2 p, float x, float y, float r) {
	return length(p - vec2(x, y)) - r;
}

float rounded_box(vec2 p, vec2 b, float r) {
	vec2 q = abs(p) - b + r;
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float fill(float d, float px) {
	return smoothstep(px, -px, d);
}

float dot_at(vec2 p, vec2 q, float r, float px) {
	return fill(length(p - q) - r, px);
}
