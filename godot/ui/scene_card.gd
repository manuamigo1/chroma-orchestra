extends Control
## Un bioma en la tira: su criatura y su nombre. Duerme en reposo, se despierta al acercar el lápiz, salta con el
## pulso mientras espera en cola y se mece mientras suena una escena suya. El ratón lo gestiona scene_strip.gd.
## Sin fuente, va sin nombre y centrada: así es el botón de la barra.

const SceneLibrary := preload("res://scripts/scene_library.gd")
const Creature := preload("res://ui/creature.gd")
const PaperSheet := preload("res://ui/paper_sheet.gd")

const SIZE := Vector2(92.0, 104.0)
const UNIT := 29.0 # px de la criatura
const BODY := Vector2(46.0, 42.0) # Su centro
const TITLE_BASE := 93.0
const TITLE_SIZE := 14

const HOVER_SCALE := 1.12
const PRESSED_SCALE := 0.90
const SPRING := 520.0
const SPRING_DAMPING := 15.0
const ENTER_KICK := 2.6 # Impulso del muelle al entrar la escena
const MAX_STEP := 1.0 / 60.0 # s; un tirón de fotogramas no debe disparar el muelle

var biome: SceneLibrary.Biome
var hovered := false
var pressed := false
var is_active := false
var is_queued := false
var fade := 1.0 ## Al abrir la tira y en sus bordes
var night := 0.0

var _creature := Creature.new()
var _font: Font
var _zoom := 1.0
var _hover := 0.0
var _active := 0.0
var _queued := 0.0
var _flash := 0.0
var _scale := 1.0
var _speed := 0.0
var _progress := 0.0


func setup(shown: SceneLibrary.Biome, font: Font) -> void:
	biome = shown
	_font = font
	size = SIZE
	mouse_filter = MOUSE_FILTER_IGNORE
	_creature.setup(biome, UNIT)
	add_child(_creature)


func set_zoom(zoom: float) -> void:
	_zoom = zoom
	size = SIZE * zoom


## Sigue donde iba otra criatura igual, que deja de verse.
func take_over(clock: float) -> void:
	_creature.take_over(clock)
	_hover = 1.0
	_active = 1.0


## La escena, u otra sección suya, acaba de entrar.
func celebrate() -> void:
	_flash = 1.0
	_speed += ENTER_KICK


## `beat_phase` va de 0 a 1 dentro del beat; negativo si el reloj está parado.
func animate(delta: float, beat_phase: float, progress: float) -> void:
	_hover = _approach(_hover, hovered, 11.0, delta)
	_active = _approach(_active, is_active, 9.0, delta)
	_queued = _approach(_queued, is_queued, 14.0, delta)
	_flash *= exp(-2.5 * delta)
	_progress = progress
	var target := PRESSED_SCALE if pressed else (HOVER_SCALE if hovered else 1.0)
	var left := minf(delta, 0.1)
	while left > 0.0:
		var step := minf(left, MAX_STEP)
		_speed += ((target - _scale) * SPRING - _speed * SPRING_DAMPING) * step
		_scale += _speed * step
		left -= step

	var hop := 0.0
	var landing := 0.0
	if beat_phase >= 0.0:
		hop = sin(PI * minf(beat_phase * 1.35, 1.0))
		landing = exp(-pow((beat_phase - 0.86) / 0.10, 2.0))
	var height := 0.08 * _active * (1.0 - _queued) + 0.26 * _queued
	_creature.awake = maxf(maxf(_hover, _active), _queued)
	_creature.joy = maxf(_flash, _queued)
	_creature.look = ((get_local_mouse_position() - BODY * _zoom) / 160.0).limit_length()
	_creature.unit = UNIT * _zoom * _scale
	_creature.position = (_creature.centred(0.5 * size) if _font == null else BODY * _zoom) - Vector2(0.0, hop * height * UNIT * _zoom)
	_creature.squash = 1.0 + (0.30 * hop - 0.70 * landing) * height + 0.015 * sin(1.4 * _creature.clock())
	_creature.fade = fade
	_creature.animate(delta)
	queue_redraw()


func _draw() -> void:
	if _font == null or fade <= 0.0:
		return
	var ink := PaperSheet.ink_at(night)
	if _active > 0.01: # El que suena, sobre una pincelada
		PaperSheet.paint(self, Rect2(Vector2.ZERO, SIZE).grow(-1.0), 20.0, biome.scenes[0], night,
				Color(PaperSheet.shade(PaperSheet.PICKED, night), _active), fade)
	if _queued > 0.01: # Un trazo de lápiz que se cierra al llegar el compás
		var ring := PackedVector2Array()
		for i in 49:
			var a := i / 48.0
			ring.append(BODY + Vector2.from_angle(-PI * 0.5 + TAU * a * _progress) * (39.0 + 0.8 * sin(a * 17.0)))
		draw_polyline(ring, Color(ink, 0.85 * _queued * fade), 2.4, true)
	var width := _font.get_string_size(biome.title, HORIZONTAL_ALIGNMENT_LEFT, -1, TITLE_SIZE).x
	draw_string(_font, Vector2(0.5 * (SIZE.x - width), TITLE_BASE), biome.title, HORIZONTAL_ALIGNMENT_LEFT, -1, TITLE_SIZE,
			Color(ink, (0.78 + 0.22 * maxf(_active, _hover)) * fade))


static func _approach(value: float, on: bool, speed: float, delta: float) -> float:
	return lerpf(value, 1.0 if on else 0.0, 1.0 - exp(-speed * delta))
