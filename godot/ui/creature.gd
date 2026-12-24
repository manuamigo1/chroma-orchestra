extends Node2D
## Una criatura dibujada: hoja de viñetas de art/creatures/ (tools/bake_art.py) y, encima, la cara, que mira,
## parpadea y se alegra. Se dibuja «a doses», como en papel. Quien la muestra decide cuándo está despierta.

const SceneLibrary := preload("res://scripts/scene_library.gd")

const COLUMNS := 8
const SIDE := 3.0 # Lado de la viñeta, en unidades de la criatura
const DROP := 0.12 # El centro del cuerpo queda por debajo del de la viñeta
const FOOT := 0.62 # Del centro al suelo: respira y rebota desde ahí
const ASLEEP := 10 # Viñetas: dormida en bucle, dos despertando y despierta en bucle
const AWAKE := 20
const INK := Color("3a2f45")
const INK_NIGHT := Color("171038")
# Cara: centro (dormida y despierta), separación de los ojos, tamaño y si lleva boca.
const FACES := {
	"cloud": [Vector2(0.0, 0.02), Vector2(0.0, 0.02), 0.17, 1.0, true],
	"sun": [Vector2(0.0, -0.04), Vector2(0.0, -0.04), 0.17, 1.05, true],
	"snail": [Vector2(-0.30, 0.13), Vector2(-0.42, -0.05), 0.105, 0.82, true],
	"popcorn": [Vector2(0.0, -0.08), Vector2(0.0, -0.08), 0.16, 1.0, true],
	"jelly": [Vector2(0.0, -0.08), Vector2(0.0, -0.08), 0.16, 1.0, true],
	"flame": [Vector2(0.0, 0.08), Vector2(0.0, 0.08), 0.15, 1.0, true],
	"cat": [Vector2(0.0, -0.06), Vector2(0.0, -0.06), 0.20, 1.0, false], # Su hocico ya está dibujado
	"star": [Vector2(0.0, -0.03), Vector2(0.0, -0.03), 0.14, 1.0, true],
	"flower": [Vector2(0.0, -0.08), Vector2(0.0, -0.08), 0.12, 0.85, true],
}

# El centro de su dibujo despierta, medido en las viñetas y sin contar lo que revolotea a los lados.
const MIDDLES := {
	"cloud": Vector2(0.02, 0.18), "sun": Vector2(0.03, 0.14), "snail": Vector2(0.08, 0.13),
	"popcorn": Vector2(0.03, 0.04), "jelly": Vector2(0.0, 0.25), "flame": Vector2(0.0, -0.04),
	"cat": Vector2(0.20, 0.17), "star": Vector2(0.02, 0.16), "flower": Vector2(-0.01, 0.15),
}

static var _blush: GradientTexture2D

var biome: SceneLibrary.Biome
var unit := 30.0 ## px
var awake := 0.0 ## 0 dormida, 1 despierta
var joy := 0.0 ## Abre la boca
var look := Vector2.ZERO ## Hacia dónde mira, hasta 1
var fade := 1.0
var squash := 1.0 ## Más de 1, estirada
var night := false

var _clock := randf_range(0.0, 60.0)
var _sheet: Texture2D
var _cell := 384.0
var _face: Array


func setup(shown: SceneLibrary.Biome, size: float) -> void:
	biome = shown
	unit = size
	night = SceneLibrary.Papers.at(biome.paper).night
	_sheet = load("res://art/creatures/%s.webp" % biome.creature)
	_cell = _sheet.get_width() / float(COLUMNS)
	_face = FACES[biome.creature]
	texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	if _blush == null:
		_blush = GradientTexture2D.new()
		_blush.gradient = Gradient.new()
		_blush.gradient.colors = PackedColorArray([Color(1.0, 0.33, 0.43, 0.55), Color(1.0, 0.33, 0.43, 0.0)])
		_blush.fill = GradientTexture2D.FILL_RADIAL
		_blush.fill_from = Vector2(0.5, 0.5)
		_blush.fill_to = Vector2(1.0, 0.5)


## Dónde ponerla para que su dibujo quede centrado en `at`.
func centred(at: Vector2) -> Vector2:
	return at - MIDDLES[biome.creature] * unit


## El tiempo en el que va, para que otra siga donde esta lo deja.
func clock() -> float:
	return _clock


func take_over(other_clock: float) -> void:
	_clock = other_clock


func animate(delta: float) -> void:
	_clock += delta
	queue_redraw()


## La viñeta que toca ahora.
func frame() -> int:
	if awake < 0.2:
		return int(_clock * 8.0) % ASLEEP
	if awake < 0.75:
		return ASLEEP + int(awake > 0.45)
	return ASLEEP + 2 + int(_clock * 12.0) % AWAKE


func _draw() -> void:
	if fade <= 0.0:
		return
	var foot := Vector2(0.0, FOOT * unit)
	var stretch := Vector2(2.0 - squash, squash)
	draw_set_transform(foot, 0.0, stretch)
	var side := SIDE * unit
	var at := frame()
	draw_texture_rect_region(_sheet, Rect2(-foot - Vector2(0.5, 0.5) * side, Vector2.ONE * side),
			Rect2(Vector2(at % COLUMNS, at / COLUMNS) * _cell, Vector2.ONE * _cell), Color(biome.petals_tint, fade))
	_draw_face(foot, stretch)


func _draw_face(foot: Vector2, stretch: Vector2) -> void:
	var blinking := fposmod(_clock * 0.31, 1.0) > 0.965
	var open := smoothstep(0.25, 0.75, awake) * (0.1 if blinking else 1.0)
	var size: float = _face[3] # Relativo; `px` lo pasa a píxeles, para que el suavizado de los bordes salga bien
	var px := size * unit
	var middle: Vector2 = _face[0].lerp(_face[1], awake) + Vector2(0.0, DROP) + look * Vector2(0.030, 0.022) * open
	var ink := Color(INK_NIGHT if night else INK, fade)
	var place := func(at: Vector2, scale_by := Vector2.ONE) -> void:
		draw_set_transform(foot + (at * unit - foot) * stretch, 0.0, stretch * scale_by)
	for side in [-1.0, 1.0]:
		var eye: Vector2 = middle + Vector2(side * _face[2], 0.0)
		place.call(eye + Vector2(side * 0.10, 0.085) * size)
		draw_texture_rect(_blush, Rect2(-Vector2.ONE * 0.095 * px, Vector2.ONE * 0.19 * px), false, Color(1, 1, 1, fade))
		if open > 0.12:
			place.call(eye, Vector2(1.0, 1.64 * open))
			draw_circle(Vector2.ZERO, 0.050 * px, ink, true, -1.0, true)
			if open > 0.6:
				place.call(eye + Vector2(-0.014, -0.030) * size + 0.012 * look)
				draw_circle(Vector2.ZERO, 0.020 * px, Color(1, 1, 1, fade), true, -1.0, true)
		else:
			place.call(eye)
			_smile(0.062 * px, -0.012 * unit, 0.042 * px, 0.040 * px, ink)
	if not _face[4]:
		return
	var mouth := middle + Vector2(0.0, 0.095 * size)
	var wide := 0.045 * px * (0.5 + 0.5 * open)
	if open > 0.85 and joy > 0.3:
		place.call(mouth, Vector2(1.0, 1.25))
		draw_circle(Vector2.ZERO, wide, Color(Color("8c2440"), fade), true, -1.0, true)
		place.call(mouth + Vector2(0.0, 0.5 * wide / unit), Vector2(1.0, 0.83))
		draw_circle(Vector2.ZERO, 0.6 * wide, Color(Color("ff8f9c"), fade), true, -1.0, true)
	else:
		place.call(mouth)
		_smile(wide, -0.012 * unit, 0.034 * px, 0.030 * px, ink)


func _smile(half: float, top: float, depth: float, thick: float, ink: Color) -> void:
	var curve := PackedVector2Array()
	for i in 9:
		var t := i / 4.0 - 1.0
		curve.append(Vector2(half * t, top + depth * (1.0 - t * t)))
	draw_polyline(curve, ink, thick, true)
