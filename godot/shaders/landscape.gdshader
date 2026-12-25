shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Tinta muda: convierte la máscara de una forma (land_shape.gd) en aguada, con el borde húmedo, el
// pigmento desigual y un contorno a lápiz. Se pinta una sola vez, cuando algo cambia.
#include "res://shaders/noise.gdshaderinc"

uniform sampler2D mask : filter_linear, repeat_disable; // R: dónde hay; G: cuánto carga, de arriba abajo
uniform vec4 box; // La máscara en pantalla: esquina y tamaño, en px
uniform vec4 area; // Lo mismo, de lo que se dibuja
uniform int kind = 0; // Mancha, cielo, colina, hierba o silueta
uniform vec3 pigment;
uniform float seed = 0.0;
uniform float night = 0.0;
uniform vec3 mirror = vec3(0.0); // Centro de la simetría y cuántos ejes; 0, ninguno

// El mismo sitio en el gajo de la primera copia: así la aguada se refleja con la forma, y no solo su contorno.
vec2 unfolded(vec2 px) {
	if (mirror.z < 0.5) {
		return px;
	}
	vec2 from = px - mirror.xy;
	float slice = PI / mirror.z;
	float a = mod(atan(from.y, from.x) - 0.5 * PI, 2.0 * slice);
	a = min(a, 2.0 * slice - a) + 0.5 * PI;
	return mirror.xy + length(from) * vec2(cos(a), sin(a));
}

float at(vec2 px) {
	return textureLod(mask, (px - box.xy) / box.zw, 0.0).r;
}

void fragment() {
	vec2 px = area.xy + UV * area.zw;
	vec2 wet = unfolded(px);
	float k = kind == 3 ? 0.0 : (kind == 1 ? 14.0 : 3.2); // Cuánto se corre el borde
	vec2 q = px + (vec2(noise(wet * 0.035 + seed), noise(wet * 0.035 + seed + 40.0)) - 0.5) * 2.0 * k
			+ (vec2(noise(wet * 0.15 + seed), noise(wet * 0.15 + seed + 9.0)) - 0.5) * k * 0.45;
	float s = at(q);
	if (s < 0.004) {
		discard;
	}
	float deep = textureLod(mask, (q - box.xy) / box.zw, 0.0).g;
	float around = 0.0;
	for (int i = 0; i < 12; i++) {
		float a = float(i) * TAU / 12.0;
		around += at(q + vec2(cos(a), sin(a)) * (i % 2 == 0 ? 7.0 : 15.0));
	}
	float rim = clamp((s - around / 12.0) * 1.7, 0.0, 1.0);
	float b = blot(wet + seed * 97.0);
	float t = tooth(px);
	float shape = smoothstep(0.38, 0.58, s);
	vec3 pale = mix(mix(pigment, vec3(0.985, 0.965, 0.915), 0.60), pigment * 0.55, night);
	vec3 dark = mix(pigment * mix(vec3(0.86), pigment, 0.55), mix(pigment, vec3(0.80, 0.82, 1.0), 0.26), night);
	vec3 edge = mix(pigment * 0.50, mix(pigment, vec3(0.85, 0.85, 1.0), 0.40), night);
	vec3 c;
	float a;
	if (kind == 1) {
		a = s * clamp(0.40 + 1.1 * (b - 0.35), 0.10, 0.95) * 0.80;
		c = mix(pale, pigment, 0.85);
	} else if (kind == 0) {
		a = shape * clamp(0.50 + 0.85 * (b - 0.45) + 0.16 * (t - 0.5) + 0.55 * rim, 0.0, 1.0) * 0.92;
		c = mix(pigment, dark, 0.65 * rim);
	} else if (kind == 3) {
		a = s * (0.65 + 0.35 * t);
		c = mix(pigment, dark, 0.25 + 0.75 * b);
	} else {
		float g = kind == 2 ? deep : 0.75;
		float hatch = smoothstep(0.60, 0.85, noise(vec2((wet.x + wet.y * 0.6) * 0.17, wet.y * 0.020 + seed))) * smoothstep(0.25, 0.7, t);
		c = mix(pale, pigment, clamp(0.10 + 0.85 * g + 0.75 * (b - 0.45), 0.0, 1.0));
		c = mix(c, dark, clamp(0.55 * rim + mix(0.17, 0.07, night) * hatch, 0.0, 1.0));
		c = mix(c, edge, smoothstep(0.42, 0.10, abs(s - 0.5)) * smoothstep(0.10, 0.55, t) * 0.85);
		a = max(shape, smoothstep(0.08, 0.30, s)) * mix(0.80, 0.97, g);
	}
	COLOR = vec4(c * a, a); // En sRGB: el lienzo que lo recibe es de 8 bits
}
