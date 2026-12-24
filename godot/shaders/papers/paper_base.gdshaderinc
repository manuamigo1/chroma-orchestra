// Base común de los fondos de día. Cada uno define
//   vec3 paint(vec2 p, vec2 px)   color en sRGB, tal como se ve
// y termina con `void fragment() { COLOR = finish(...); }`. Se pintan UNA vez, a resolución de
// pantalla, y se guardan: lo que se mueve lo pone canvas_day.gdshader.
//
// `p` va de 0 a 1 en vertical, con la Y hacia arriba, y de 0 a `aspect` en horizontal; `px`, en píxeles.
#include "res://shaders/noise.gdshaderinc"

uniform vec2 size = vec2(1152.0, 648.0);
uniform vec3 tint = vec3(0.976, 0.965, 0.937); // El color de la hoja; solo lo usa sheet

vec2 place(vec2 uv) {
	return vec2(uv.x * size.x / size.y, 1.0 - uv.y);
}

// Transparente: el pigmento quita luz al papel, nunca la añade.
vec3 stain(vec3 c, vec3 pigment, float amount) {
	return c * mix(vec3(1.0), pigment, clamp(amount, 0.0, 1.0));
}

// Contorno a lápiz: grosor desigual y el diente del papel. `d`, en px.
float pencil(float d, float w, vec2 px) {
	float a = w * (0.55 + 0.9 * noise(px * 0.03));
	return smoothstep(a, a * 0.25, abs(d)) * smoothstep(0.0, 0.5, tooth(px));
}

vec4 finish(vec3 c, vec2 uv) {
	vec2 q = uv - 0.5;
	return vec4(clamp(c * (1.0 - 0.16 * dot(q, q)), 0.0, 1.0), 1.0);
}
