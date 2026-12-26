shader_type canvas_item;
render_mode unshaded;
// Lo que queda detrás del cuaderno abierto: la portada, desenfocada y a media luz.
uniform sampler2D screen : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform float shown = 0.0;

void fragment() {
	vec3 c = vec3(0.0);
	vec2 px = SCREEN_PIXEL_SIZE * 5.0 * shown;
	for (int i = 0; i < 4; i++) { // Cuatro lecturas en diagonal: un solo nivel de la pirámide se ve a cuadros
		vec2 way = vec2(i % 2 == 0 ? -1.0 : 1.0, i < 2 ? -1.0 : 1.0);
		c += textureLod(screen, SCREEN_UV + way * px, 2.4 * shown).rgb;
	}
	COLOR = vec4(0.25 * c * mix(1.0, 0.5, shown), 1.0);
}
