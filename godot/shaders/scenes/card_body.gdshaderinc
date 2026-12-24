// Segunda mitad de card_base.gdshaderinc: volumen, cara, marco y estados.

vec3 to_linear(vec3 c) {
	return mix(pow((c + 0.055) / 1.055, vec3(2.4)), c / 12.92, lessThan(c, vec3(0.04045)));
}

vec3 draw_face(vec2 p, vec3 color, float px) {
	p -= FACE;
	vec3 ink = shade * 0.16;
	float side = sign(p.x);
	float x = abs(p.x) - EYE_GAP;
	float awake = smoothstep(0.15, 0.6, eyes);
	// Abiertos: óvalo con brillo. El alto sigue a `eyes`, y así parpadean.
	float eye = (length(vec2(x, p.y) / vec2(0.046, 0.012 + 0.066 * eyes)) - 1.0) * 0.046;
	color = mix(color, ink, fill(eye, px) * awake);
	color = mix(color, vec3(1.0), dot_at(vec2(x + 0.012 * side, p.y), vec2(0.0, 0.030), 0.017, px)
			* awake * step(0.5, eyes));
	// Cerrados: un arco hacia abajo.
	float lid = max(abs(length(vec2(x, p.y - 0.030)) - 0.050) - 0.012, p.y - 0.020);
	color = mix(color, ink, fill(lid, px) * (1.0 - awake));
	float smile = max(abs(length(vec2(p.x, p.y + 0.020)) - 0.040) - 0.011, p.y + 0.035);
	color = mix(color, ink, fill(smile, px) * awake);
	vec2 cheek = vec2(x - 0.105, (p.y + 0.062) * 1.5);
	return mix(color, vec3(1.0, 0.36, 0.46), exp(-dot(cheek, cheek) * 260.0) * 0.50);
}

// Volumen de gominola: la silueta se infla según la distancia al borde.
vec3 draw_hero(vec2 q, float d, float px) {
	const float REACH = 0.012;
	vec2 slope = vec2(hero(q + vec2(REACH, 0.0)) - hero(q - vec2(REACH, 0.0)),
			hero(q + vec2(0.0, REACH)) - hero(q - vec2(0.0, REACH))) / (2.0 * REACH);
	float depth = 1.0 - clamp(-d / HERO_DEPTH, 0.0, 1.0);
	vec3 normal = normalize(vec3(slope * depth, sqrt(1.0 - depth * depth) * 0.9 + 0.12));
	float light = dot(normal, normalize(vec3(-0.40, 0.72, 0.62)));
	vec3 color = mix(shade, body, smoothstep(-0.25, 0.62, light));
	color = mix(color, mix(body, vec3(1.0), 0.55), smoothstep(0.62, 1.05, light) * 0.75);
	color += body * pow(1.0 - normal.z, 2.0) * 0.30; // Luz que asoma por el borde
	color += mix(shade, body, 0.6) * smoothstep(0.2, -0.8, normal.y) * 0.25;
	color = mix(color, vec3(1.0), smoothstep(0.945, 0.985,
			dot(normal, normalize(vec3(-0.42, 0.62, 0.75)))) * SHINE);
	return draw_face(q, paint(q, color, px), px);
}

void fragment() {
	vec2 v = (UV - 0.5) * quad_size * vec2(1.0, -1.0);
	float d = rounded_box(v, card_half, 27.0 * card_half.x / 52.0); // px
	vec2 p = v / card_half.x;
	float px = 0.75 * fwidth(v.x) / card_half.x;
	float inside = smoothstep(0.75, -0.75, d);
	float wake = clamp(max(max(active, hover), queued * 0.9), 0.0, 1.0);

	vec3 color = back(p, px);
	// La criatura crece desde su base al despertar y puede asomar por encima del marco.
	vec2 q = p - vec2(0.0, jump + 0.10 * active + 0.06 * hover - 0.06);
	q.y += 0.45;
	q /= (1.04 + 0.12 * active + 0.08 * hover) * vec2(2.0 - squash, squash);
	q.y -= 0.45;
	float hero_d = hero(q);
	color += body * exp(-max(hero_d, 0.0) * 6.5) * (0.26 + 0.24 * max(active, queued));
	vec3 hero_color = draw_hero(q, hero_d, px);
	float hero_a = fill(hero_d, px);
	color = mix(color, hero_color, hero_a);
	vec4 near = front(p, px);
	color = mix(color, near.rgb, near.a);

	// Dormida: algo más oscura y menos viva.
	float gray = dot(color, vec3(0.30, 0.55, 0.15));
	color = mix(mix(vec3(gray), color, 0.90) * 0.74, color, wake) * (1.0 + 0.25 * flash);
	// Reflejo de cristal arriba, y marco.
	color += smoothstep(-9.0, -4.0, d) * smoothstep(-1.0, -4.0, d) * smoothstep(0.2, 1.1, p.y) * 0.10;
	vec3 rim = mix(body, vec3(1.0), 0.30);
	color = mix(color, mix(rim * 0.55, rim, wake), smoothstep(-3.4, -2.4, d));

	float alpha = inside;
	float peek = hero_a * step(0.55, p.y) * (1.0 - inside);
	color = mix(color, hero_color, peek);
	alpha = max(alpha, peek);

	// Anillo exterior: fijo si la escena suena; en cola se va cerrando hasta la frontera.
	float ring = smoothstep(0.8, -0.8, abs(d - 6.0) - 1.9) * (1.0 - peek);
	float turn = fract(atan(v.x, v.y) / TAU + 1.0);
	float swept = smoothstep(0.012, -0.012, turn - progress);
	ring *= max(active * (1.0 - queued), queued * mix(0.20, 1.0, swept));
	color = mix(color, mix(rim, vec3(1.0), 0.25 + 0.25 * sin(turn * 2.0 * TAU - clock * 3.0)), ring);
	alpha = max(alpha, ring);

	vec3 glow = body * exp(-max(d - 7.0, 0.0) / 5.5) * (1.0 - alpha) * smoothstep(26.0, 13.0, d)
			* (0.34 * active * (1.0 - queued) + 0.22 * queued * beat_pulse + 0.5 * flash);
	COLOR = vec4(to_linear(clamp(color, 0.0, 1.0)) * alpha + to_linear(clamp(glow, 0.0, 1.0)), alpha) * fade;
}
