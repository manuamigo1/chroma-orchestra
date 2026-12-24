// El fondo nuevo entra como agua sobre el papel desde `origin`. Lo comparten el fondo de día, el de
// noche y la hoja de noche: los tres han de ver el mismo borde.

uniform vec2 size = vec2(1152.0, 648.0); // px
uniform vec2 origin = vec2(0.5, 1.0); // En UV
uniform float wave = 1.0; // 0 = solo el anterior, 1 = solo el nuevo

float front(vec2 uv) {
	if (wave >= 1.0) {
		return 1.0;
	}
	vec2 p = uv * vec2(size.x / size.y, 1.0);
	float ink = 0.60 * noise(p * 2.2) + 0.30 * noise(p * 5.1 + 7.0) + 0.10 * noise(p * 11.0);
	return smoothstep(0.0, 0.30, wave * 1.75 - 0.05 - 0.75 * length(uv - origin) - 0.35 * ink);
}
