extends Node2D
## Anillo tenue que marca lo que alcanzan la goma y los pinceles de matices, con una onda al borrar.

const RADIUS := 16.0 # px, sin apretar
const PRESSED := Vector2(12.0, 42.0) # Según la presión, del roce a fondo
const GROW_TIME := 0.04 # Constante de tiempo, en segundos
const FADE_TIME := 0.08 # Constante de tiempo, en segundos
const RIPPLE_TIME := 0.35 # s
const COLOR := [Color("3a2f45"), Color(1.0, 0.93, 0.85)] # En papel y de noche
const WET := [Color("1f6f9c"), Color(0.62, 0.90, 1.0)] # Con un pincel de matices

var level := 0.0 ## Visibilidad, en [0, 1]
var night := 0.0
var wet := false ## Lleva un matiz, no la goma
var radius := RADIUS ## Lo que alcanza ahora

var _ripple := 1.0 # 0 al borrar, 1 cuando ya no se ve
var _ripple_pos := Vector2.ZERO


func press(pressure: float) -> void:
	radius = lerpf(PRESSED.x, PRESSED.y, pressure)


func update(delta: float, shown: bool, pos: Vector2, is_down := false) -> void:
	if not is_down:
		radius = lerpf(radius, RADIUS, 1.0 - exp(-delta / GROW_TIME))
	level = lerpf(level, 1.0 if shown else 0.0, 1.0 - exp(-delta / FADE_TIME))
	_ripple = minf(_ripple + delta / RIPPLE_TIME, 1.0)
	if shown:
		position = pos
	visible = level > 0.01 or _ripple < 1.0
	if visible:
		queue_redraw()


func ripple(pos: Vector2) -> void:
	_ripple = 0.0
	_ripple_pos = pos


func _draw() -> void:
	var skins := WET if wet else COLOR
	var color: Color = skins[0].lerp(skins[1], night)
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, 48, Color(color, (0.62 - 0.20 * night) * level), 1.4, true)
	if _ripple < 1.0:
		var spread := 1.0 - (1.0 - _ripple) ** 2
		draw_arc(_ripple_pos - position, radius * (1.0 + 1.1 * spread), 0.0, TAU, 48,
				Color(color, 0.45 * (1.0 - _ripple)), 1.4, true)
