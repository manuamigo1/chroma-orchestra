shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Grafito mudo (graphite_line.gd): el diente del papel decide dónde agarra, y la presión, cuánto. El grano es del sitio, no
// del trazo ni del tiempo. Cada tramo sabe dónde está su eje, y de ahí salen el borde suave y las puntas redondas.
#include "res://shaders/noise.gdshaderinc"

uniform vec3 pigment;
uniform float night = 0.0;
uniform vec2 reach = vec2(0.75, 3.5); // Medio ancho, del roce a fondo

varying vec2 place; // A lo largo y a lo ancho del tramo, en px
varying vec3 ends; // Su largo y la presión en sus dos puntas
varying vec2 px;

void vertex() {
	place = UV;
	ends = CUSTOM0.xyz;
	px = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	float t = ends.x > 0.0 ? clamp(place.x / ends.x, 0.0, 1.0) : 0.0;
	float pressure = mix(ends.y, ends.z, t);
	float wide = mix(reach.x, reach.y, min(pressure / 0.85, 1.0)); // FULL_PRESSURE de graphite_line.gd
	float cover = clamp(wide + 0.5 - length(vec2(place.x - t * ends.x, place.y)), 0.0, 1.0);
	float load = mix(0.22, 1.0, pow(min(pressure / 0.85, 1.0), 0.7));
	float bite = smoothstep(0.78 - 0.85 * load, 1.12 - 0.85 * load, tooth(px * 1.7));
	float a = cover * mix(0.30 + 0.45 * load, 1.0, bite) * mix(0.50, 0.94, load);
	vec3 grey = vec3(dot(pigment, vec3(0.30, 0.59, 0.11)));
	vec3 muted = mix(pigment, grey, 0.50); // Es plomo: del color queda solo un tinte
	vec3 lead = mix(muted * 0.62, mix(muted, vec3(0.86, 0.88, 0.98), 0.55), night);
	COLOR = vec4(lead * a, a); // En sRGB, como el resto del paisaje
}
