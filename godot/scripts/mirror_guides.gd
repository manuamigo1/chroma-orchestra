extends Node2D
## Los ejes de la simetría elegida, a lápiz sobre el papel o a tiza de noche. Van por debajo de los trazos, solo se ven
## mientras se va a pintar y se marcan un poco más al cambiar de simetría.

const FAINT := Vector2(0.30, 0.20) # Cuánto se ven, en papel y de noche
const FRESH := 0.42 # Lo que se añade al cambiar
const FRESH_TIME := 0.9 # Constantes de tiempo, en segundos
const FADE_TIME := 0.12
const STEP := 9.0 # px entre dos puntos de la línea
const INK: Array[Color] = [Color("3a2f45"), Color(1.0, 0.93, 0.85)]

var fold := 1
var canvas := Vector2.ZERO: ## El tamaño de la obra: su centro es el de la simetría
	set(value):
		if canvas != value:
			canvas = value
			queue_redraw()
var view := Rect2(): ## Lo que se ve de ella: llegan hasta el borde
	set(value):
		if view != value:
			view = value
			queue_redraw()

var _level := 0.0
var _fresh := 0.0


func show_fold(value: int) -> void:
	_fresh = 1.0
	if value > 1: # Al quitarla se desvanecen las que había
		fold = value
		queue_redraw()


## `wanted`: se va a pintar con simetría.
func update(delta: float, wanted: bool, night: float) -> void:
	_level = lerpf(_level, 1.0 if wanted else 0.0, 1.0 - exp(-delta / FADE_TIME))
	_fresh *= exp(-delta / FRESH_TIME)
	visible = _level > 0.01
	if not visible:
		return
	modulate = Color(INK[0].lerp(INK[1], night), _level * (lerpf(FAINT.x, FAINT.y, night) + FRESH * _fresh))


func _draw() -> void:
	var center := 0.5 * canvas
	@warning_ignore("integer_division")
	var axes := fold / 2
	for k in 2 * axes: # Cada medio eje, desde el centro
		var way := Vector2.from_angle(0.5 * PI + PI * k / axes)
		var reach := 0.5 * view.size / way.abs().max(Vector2.ONE * 0.0001) # La vista está centrada en la obra
		var line := PackedVector2Array()
		var shades := PackedColorArray()
		for i in range(1, ceili(minf(reach.x, reach.y) / STEP) + 1):
			# El pulso tiembla menos de un píxel, y el grafito agarra a ratos.
			line.append(center + way * i * STEP + way.orthogonal() * 1.1 * (_chance(i * 0.37 + k * 7.0) - 0.5))
			shades.append(Color(1.0, 1.0, 1.0, 0.45 + 0.55 * _chance(i * 1.9 + k * 3.0)))
		draw_polyline_colors(line, shades, 1.4, true)


static func _chance(n: float) -> float:
	return fposmod(sin(n * 127.1 + 311.7) * 43758.5453, 1.0)
