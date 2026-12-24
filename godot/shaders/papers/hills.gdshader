shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Colinas: junta el cielo y la tierra ya ilustrados. El alfa guarda dónde hay cielo, para que las nubes
// pasen por detrás de la tierra.
#include "res://shaders/papers/paper_base.gdshaderinc"

uniform sampler2D sky : filter_linear, repeat_disable;
uniform sampler2D land : filter_linear, repeat_disable;

void fragment() {
	// Llena la pantalla sin deformarse, con el suelo abajo.
	vec2 art = vec2(textureSize(sky, 0));
	vec2 fit = size / art / max(size.x / art.x, size.y / art.y);
	vec2 at = vec2(0.5 + (UV.x - 0.5) * fit.x, 1.0 - (1.0 - UV.y) * fit.y);
	vec4 ground = texture(land, at);
	COLOR = vec4(mix(texture(sky, at).rgb, ground.rgb, ground.a), 1.0 - ground.a);
}
