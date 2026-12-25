shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Un fotograma del vídeo: la obra, que llega en lineal y con más de 8 bits, tal como se ve en pantalla. El ruido, de menos
// de un nivel, evita que los tonos de la noche salgan a bandas.
#include "res://shaders/noise.gdshaderinc"

uniform sampler2D stage : filter_nearest, repeat_disable;

void fragment() {
	vec2 at = floor(FRAGCOORD.xy);
	vec3 c = to_srgb(clamp(texture(stage, UV).rgb, 0.0, 1.0));
	COLOR = vec4(c + (hash(at) + hash(at + 71.0) - 1.0) / 255.0, 1.0);
}
