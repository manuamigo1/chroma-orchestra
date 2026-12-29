// Brisa en papel: el borde del trazo, peinado con un pincel casi seco. Bandas anchas y blandas que nacen del cuerpo y se
// apagan hacia fuera; sin umbrales duros, para que nada se lea como un pelillo suelto.
#include "res://shaders/strokes/halo.gdshaderinc"

instance uniform vec3 pigment : source_color = vec3(0.17, 0.30, 0.44);

float combed() {
	float m = effect.z;
	float s = seed * 13.0;
	float across = smoothstep(0.25, 0.85, abs(lee)); // El borde mira al viento, o de espaldas
	float reach = room_of(30.0, 60.0) * m * mix(0.42, 1.0, smoothstep(-0.9, 0.7, lee)); // Más largo por donde se va
	float d = apart + 0.22 * wide + 3.0 - 0.9 * swell * activity;
	float r = clamp(d / max(reach + 0.22 * wide, 1.0), 0.0, 1.0);
	if (m <= 0.03 || r >= 1.0 || d - 0.22 * wide <= -0.35 * wide - 5.0) { // Ni donde no hay Brisa, ni más allá de los mechones, ni bajo el trazo
		return 0.0;
	}
	vec2 q = vec2(dot(place, WIND), dot(place, vec2(-WIND.y, WIND.x))); // Peinado siempre en la dirección del viento
	q.y += 9.0 * (noise(place * 0.012 + s) - 0.5);
	float broad = noise(vec2(q.x * 0.013 + s, q.y * 0.085));
	float fine = noise(vec2(q.x * 0.022 + 40.0, q.y * 0.19 + s));
	float tip = mix(0.22, 1.0, smoothstep(0.30, 0.68, 0.55 * broad + 0.45 * fine)); // Hasta donde llega cada mechón
	tip = mix(tip, 0.80 + 0.35 * (broad - 0.5), 0.88 * across); // De través serían pelillos: queda una estela lisa
	fine = mix(fine, 0.55, 0.85 * across);
	float comb = (1.0 - smoothstep(mix(0.50, 0.08, across) * tip, tip, r)) * mix(0.50, 1.0, smoothstep(0.25, 0.70, fine));
	float dry = mix(1.0, smoothstep(0.20, 0.72, tooth(place * 0.9 + 77.0 * seed)), 0.22 + 0.40 * r);
	float fade = 1.0 - 0.75 * smoothstep(0.10, 1.0, r);
	return (0.10 * smoothstep(0.8, 0.1, r) + 0.88 * comb * fade) * dry * mix(0.62, 0.92, load) * smoothstep(0.03, 0.22, m)
			* smoothstep(-0.35 * wide - 5.0, 0.0, d - 0.22 * wide) * brightness;
}
