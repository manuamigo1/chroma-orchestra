shader_type canvas_item;
render_mode unshaded, blend_add;
// Los tres matices de noche, en una sola pasada de luz.
#include "res://shaders/strokes/halo.gdshaderinc"

uniform float beat = 0.0;
uniform float seconds = 0.0; // El reloj de la obra (painting.gd), no TIME: a paso fijo sale lo mismo
uniform float gain = 1.5;

instance uniform vec3 flame_color : source_color = vec3(1.0, 0.52, 0.20);

// Agua: un halo mojado en el que tiembla la luz, sin líneas.
vec3 water_light(float m, vec3 pure) {
	float q = max(apart + (noise(place * 0.018 + seconds * 0.10) - 0.5) * 16.0, 0.0) / max(room_of(24.0, 44.0) * m, 1.0);
	vec2 drift = vec2(noise(place * 0.013 + seconds * 0.13), noise(place * 0.013 + 40.0 - seconds * 0.11)) * 2.2;
	float net = noise(place * vec2(0.014, 0.034) + drift);
	float other = noise(place * vec2(0.020, 0.046) - drift + 20.0);
	return mix(flame_color, vec3(0.10, 0.55, 0.85), 0.35) * pow(max(1.0 - q, 0.0), 1.7) * (0.13 + 0.42 * smoothstep(0.20, 0.52, net * other))
			+ mix(pure, vec3(0.45, 0.85, 1.0), 0.45) * filament(q, 0.80, 0.075) * (0.05 + 0.20 * net);
}

// Eco: contornos que se alejan del trazo al compás, igual por todos los lados.
vec3 echo_light(float m, vec3 pure) {
	float gap = room_of(9.0, 15.0) * mix(0.6, 1.0, m);
	float phase = smoothstep(0.0, 1.0, fract(beat / 1.5));
	float sum = 0.0;
	for (float k = 0.0; k < 4.0; k++) {
		float n = k + phase;
		sum += filament(apart, n * gap + 1.0, 1.25) * pow(max(1.0 - n / 3.6, 0.0), 1.7) * smoothstep(0.0, 0.5, n);
	}
	return mix(flame_color, pure, 0.35) * sum * 0.95;
}

// Brisa: filamentos que nacen pegados al borde y se van soltando a favor del viento. Por donde llega van ceñidos y casi
// se apagan; por donde se va, se abren en una estela. Nunca cierran un contorno, que eso es el Eco.
vec3 breeze_light(float m, vec3 pure) {
	float s = seed * 13.0;
	float reach = room_of(19.0, 36.0) * m * mix(0.45, 1.50, smoothstep(-0.8, 0.8, lee));
	float y = apart + wide * 0.14;
	vec2 flow = place - WIND * seconds * 34.0; // Todo corre con el viento
	float sum = 0.0;
	for (float k = 0.0; k < 4.0; k++) {
		float along = (dot(flow, WIND) + 60.0 * (noise(place * 0.010 + k * 11.0 + s) - 0.5)) / 210.0 + k * 0.37 + s;
		float loose = fract(along); // 0 al nacer y 1 al desvanecerse
		float wave = 2.0 * (noise(flow * 0.017 + k * 17.0 + s) - 0.5) + (noise(flow * 0.037 + k * 29.0) - 0.5);
		float at = reach * (0.04 + 0.08 * k + 0.62 * loose * loose + 0.13 * wave);
		float lit = smoothstep(0.0, 0.22, loose) * smoothstep(1.0, 0.55, loose) * (0.55 + 0.45 * smoothstep(0.32, 0.68, noise(flow * 0.012 + k * 7.0 + s)));
		sum += filament(y, at, 1.2 + 0.7 * loose) * lit * (0.60 - 0.08 * k);
	}
	float behind = smoothstep(0.35, 0.90, lee);
	sum *= mix(0.22, 1.0, smoothstep(-0.85, 0.10, lee)) * (1.0 - 0.60 * behind);
	// La estela: humo que sale del cuerpo, recto con el viento, y se apaga. Blando a propósito: con hebras, sería un peine.
	vec2 q = vec2(dot(flow, WIND), dot(place, vec2(-WIND.y, WIND.x)));
	float smoke = smoothstep(0.30, 0.72, 0.65 * noise(vec2(q.x * 0.012 + s, q.y * 0.034)) + 0.35 * noise(vec2(q.x * 0.018, q.y * 0.075 + s)));
	float left = max(1.0 - max(y, 0.0) / max(1.25 * reach * mix(0.70, 1.0, smoke), 1.0), 0.0);
	sum += behind * smoke * left * left * smoothstep(-0.30 * wide - 2.0, 3.0, y) * 0.50;
	return mix(pure, vec3(1.0), 0.25) * sum + flame_color * exp(-max(y, 0.0) / max(0.45 * reach, 1.0)) * 0.07 * m;
}

void fragment() {
	vec3 pure = flame_color / max(max(flame_color.r, flame_color.g), max(flame_color.b, 0.05));
	vec3 on = smoothstep(vec3(0.02), vec3(0.25, 0.35, 0.30), effect);
	vec3 light = vec3(0.0);
	if (effect.x > 0.01) {
		light += water_light(effect.x, pure) * on.x;
	}
	if (effect.y > 0.01) {
		light += echo_light(effect.y, pure) * on.y;
	}
	if (effect.z > 0.01) {
		light += breeze_light(effect.z, pure) * on.z;
	}
	// Donde coinciden dos o tres, cada uno cede un poco, y más dentro del trazo: su luz ya está ahí y no debe quemarse.
	float crowd = clamp(0.5 * (on.x + on.y + on.z - 1.0), 0.0, 1.0);
	light *= mix(1.0, 0.72, crowd) * mix(1.0, 0.35, crowd * smoothstep(2.0, -0.45 * wide, apart));
	COLOR = vec4(light * mix(0.45, 1.0, activity) * gain * brightness, 1.0);
}
