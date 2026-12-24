shader_type canvas_item;
render_mode unshaded, blend_disabled;
// El fondo que se ve: los dos biomas, que llegan a baja resolución, más la viñeta y el sustrato
// a resolución completa. El nuevo entra como tinta en agua desde `origin`.

uniform sampler2D before : filter_linear, repeat_disable;
uniform sampler2D after : filter_linear, repeat_disable;
uniform vec2 size = vec2(1152.0, 648.0); // px
uniform vec2 origin = vec2(0.5, 1.0); // En UV
uniform float wave = 1.0; // 0 = solo el anterior, 1 = solo el nuevo
uniform float level = 1.0;

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
			mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	vec3 color;
	if (wave >= 1.0) {
		color = texture(after, UV).rgb;
	} else {
		vec2 p = UV * vec2(size.x / size.y, 1.0);
		float ink = 0.60 * noise(p * 2.2) + 0.30 * noise(p * 5.1 + 7.0) + 0.10 * noise(p * 11.0);
		float front = smoothstep(0.0, 0.45, wave * 1.85 - 0.05 - 0.75 * length(UV - origin) - 0.35 * ink);
		color = mix(texture(before, UV).rgb, texture(after, UV).rgb, front);
	}
	vec2 q = UV - 0.5;
	float light = 1.0 - 0.75 * dot(q, q);
	// Sustrato: fibra y grano fijos, como un papel oscuro.
	vec2 px = floor(UV * size);
	float fibre = noise(px * mat2(vec2(0.10, 0.31), vec2(-0.42, 0.13)))
			+ noise(px * mat2(vec2(0.26, -0.07), vec2(0.10, 0.32)));
	light *= 1.0 + 0.09 * (fibre - 1.0) + 0.15 * (hash(px) - 0.5);
	COLOR = vec4(color * pow(light, 2.2) * level, 1.0); // Las proporciones son de sRGB; esto es lineal
}
