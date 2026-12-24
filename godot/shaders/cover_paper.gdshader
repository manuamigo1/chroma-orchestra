shader_type canvas_item;
render_mode unshaded, blend_mul;
// El grano del papel, sobre todo el panorama.

void fragment() {
	COLOR = vec4(mix(vec3(1.0), COLOR.rgb, 0.70), 1.0);
}
