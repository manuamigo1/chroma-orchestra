// Lo que comparten los matices pintados sobre un trazo (stroke_shades.gd): la rejilla de stroke_halo.cpp, que sabe a qué
// distancia del cuerpo está cada píxel y cuánto lleva de cada matiz.
//
// En papel no se lee TIME: ya pintado, el matiz solo respira con la música. El grano va en el sitio donde se pintó, así
// que viaja con el trazo si el lápiz lo empuja.
#include "res://shaders/strokes/ribbon.gdshaderinc"

const vec2 WIND = vec2(0.97, -0.24); // La misma para todo el lienzo; igual que en stroke_halo.cpp

uniform float swell = 0.0;

varying vec2 place; // Dónde se pintó
varying float apart; // Distancia al borde del cuerpo, en px: negativa dentro
varying float wide; // Medio ancho del trazo en la zona
varying float load;
varying float lee; // De -1, por donde llega el viento, a 1, por donde se va
varying vec3 effect; // Agua, eco y brisa

void vertex() {
	place = VERTEX;
	apart = CUSTOM0.z;
	lee = CUSTOM0.w;
	load = CUSTOM1.x;
	wide = CUSTOM1.y;
	effect = vec3(CUSTOM1.zw, UV.x);
	// Se mueve con el eje que tiene más cerca, como la cinta: así no se despega del trazo al empujarlo.
	vec2 arm = -CUSTOM0.xy;
	float far = length(arm);
	vec2 along = far > 0.01 ? vec2(-arm.y, arm.x) / far : vec2(1.0, 0.0);
	float curvature = 0.0;
	float heat;
	vec2 center = bend_axis(VERTEX - arm, along, curvature, heat);
	along = normalize(along);
	VERTEX = center + vec2(along.y, -along.x) * far;
}

// Un matiz alcanza más alrededor de un trazo ancho.
float room_of(float low, float high) {
	return mix(low, high, clamp(wide / 28.0, 0.0, 1.0));
}
