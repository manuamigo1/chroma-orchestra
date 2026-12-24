// Ruido ya calculado (tools/bake_art.py): una lectura en vez de cuatro cuentas por píxel. Quien lo
// incluye pone las dos texturas con Papers.dress_noise().

uniform sampler2D grid : filter_linear, repeat_enable; // 256 x 256 valores al azar
uniform sampler2D grain : filter_linear, repeat_enable; // R: diente del papel; G: pigmento acumulado

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	return textureLod(grid, (i + f * f * (3.0 - 2.0 * f) + 0.5) / 256.0, 0.0).r;
}

float fbm(vec2 p) {
	float sum = 0.0;
	float weight = 0.5;
	for (int i = 0; i < 4; i++) {
		sum += weight * noise(p);
		p = mat2(vec2(1.6, 1.2), vec2(-1.2, 1.6)) * p;
		weight *= 0.5;
	}
	return sum;
}

float tooth(vec2 px) {
	return textureLod(grain, px / 512.0, 0.0).r;
}

float blot(vec2 px) {
	return textureLod(grain, px / 1100.0, 0.0).g;
}

vec3 to_linear(vec3 c) {
	return mix(pow((c + 0.055) / 1.055, vec3(2.4)), c / 12.92, lessThan(c, vec3(0.04045)));
}

vec3 to_srgb(vec3 c) {
	return mix(1.055 * pow(max(c, 0.0), vec3(1.0 / 2.4)) - 0.055, c * 12.92, lessThan(c, vec3(0.0031308)));
}
