extends Node2D
## Anillo tenue que marca lo que alcanza la goma, con una onda al borrar.

const RADIUS := 16.0 # px
const FADE_TIME := 0.08 # Constante de tiempo, en segundos
const RIPPLE_TIME := 0.35 # s
const COLOR := Color(1.0, 0.93, 0.85)

var level := 0.0 ## Visibilidad, en [0, 1]

var _ripple := 1.0 # 0 al borrar, 1 cuando ya no se ve
var _ripple_pos := Vector2.ZERO


func update(delta: float, shown: bool, pos: Vector2) -> void:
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
	draw_arc(Vector2.ZERO, RADIUS, 0.0, TAU, 48, Color(COLOR, 0.42 * level), 1.4, true)
	if _ripple < 1.0:
		var spread := 1.0 - (1.0 - _ripple) ** 2
		draw_arc(_ripple_pos - position, RADIUS * (1.0 + 1.1 * spread), 0.0, TAU, 48,
				Color(COLOR, 0.35 * (1.0 - _ripple)), 1.4, true)
