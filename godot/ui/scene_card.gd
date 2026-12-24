extends Control
## Tarjeta de una escena. La criatura duerme en reposo, se despierta al acercar el lápiz,
## salta con el pulso mientras espera en cola y se mece mientras su escena suena.
## El dibujo es de shaders/scenes/; aquí solo se anima. El ratón lo gestiona scene_strip.gd.

const SceneLibrary := preload("res://scripts/scene_library.gd")

const SIZE := Vector2(104.0, 116.0)
const QUAD := Vector2(188.0, 202.0) # Con sitio para el rebote, el anillo y el resplandor
const TITLE_CENTER := 139.0 # Desde el borde superior de la tarjeta
const TITLE_SIZE := 14
const TITLE_INK := Color("1a1330")

const HOVER_SCALE := 1.07
const PRESSED_SCALE := 0.90
const SPRING := 520.0
const SPRING_DAMPING := 15.0
const ENTER_KICK := 2.6 # Impulso del muelle al entrar la escena
const MAX_STEP := 1.0 / 60.0 # s; un tirón de fotogramas no debe disparar el muelle

var entry: SceneLibrary.Entry
var hovered := false
var pressed := false
var is_active := false
var is_queued := false
var fade := 1.0 ## Al abrir la tira y en sus bordes

var _material := ShaderMaterial.new()
var _title := Control.new()
var _font: Font
var _pill := StyleBoxFlat.new()

var _hover := 0.0
var _active := 0.0
var _queued := 0.0
var _flash := 0.0
var _eyes := 0.0
var _scale := 1.0
var _speed := 0.0
var _clock := randf_range(0.0, 60.0)
var _blink := randf_range(0.5, 4.0)
var _shown_title := Vector4(-1.0, 0.0, 0.0, 0.0)


func setup(scene: SceneLibrary.Entry, font: Font) -> void:
	entry = scene
	_font = font
	size = SIZE
	mouse_filter = MOUSE_FILTER_IGNORE
	_material.shader = entry.shader
	material = _material
	_material.set_shader_parameter("quad_size", QUAD)
	for part: String in ["body", "shade", "sky_top", "sky_bottom"]:
		var color: Color = entry.get(part)
		_material.set_shader_parameter(part, Vector3(color.r, color.g, color.b))
	_material.set_shader_parameter("flower_seed", entry.flower_seed)
	_material.set_shader_parameter("petals", entry.petals)
	_pill.set_corner_radius_all(12)
	_pill.anti_aliasing = true
	_title.mouse_filter = MOUSE_FILTER_IGNORE
	_title.draw.connect(_draw_title)
	add_child(_title)


## La escena acaba de entrar.
func celebrate() -> void:
	_flash = 1.0
	_speed += ENTER_KICK


## `beat_phase` va de 0 a 1 dentro del beat; negativo si el reloj está parado.
func animate(delta: float, beat_phase: float, progress: float) -> void:
	var awake := maxf(maxf(_hover, _active), _queued)
	_hover = _approach(_hover, hovered, 11.0, delta)
	_active = _approach(_active, is_active, 9.0, delta)
	_queued = _approach(_queued, is_queued, 14.0, delta)
	_flash *= exp(-4.0 * delta)
	_clock += delta * (0.45 + 0.75 * awake)

	var target := PRESSED_SCALE if pressed else (HOVER_SCALE if hovered else 1.0)
	var left := minf(delta, 0.1)
	while left > 0.0:
		var step := minf(left, MAX_STEP)
		_speed += ((target - _scale) * SPRING - _speed * SPRING_DAMPING) * step
		_scale += _speed * step
		left -= step

	_blink -= delta
	if _blink < -0.16:
		_blink = randf_range(1.8, 4.8)
	var closing := _blink < 0.0
	_eyes = _approach(_eyes, awake > 0.4 and not closing, 40.0 if closing else 16.0, delta)

	var hop := 0.0
	var landing := 0.0
	if beat_phase >= 0.0:
		hop = sin(PI * minf(beat_phase * 1.35, 1.0))
		landing = exp(-pow((beat_phase - 0.86) / 0.10, 2.0))
	var height := 0.05 * _active * (1.0 - _queued) + 0.15 * _queued
	var breath := sin(_clock * 1.7) * (1.0 - awake)

	_material.set_shader_parameter("card_half", SIZE * 0.5 * _scale)
	_material.set_shader_parameter("clock", _clock)
	_material.set_shader_parameter("hover", _hover)
	_material.set_shader_parameter("active", _active)
	_material.set_shader_parameter("queued", _queued)
	_material.set_shader_parameter("progress", progress)
	_material.set_shader_parameter("beat_pulse", exp(-2.6 * beat_phase) if beat_phase >= 0.0 else 0.0)
	_material.set_shader_parameter("flash", _flash)
	_material.set_shader_parameter("eyes", _eyes)
	_material.set_shader_parameter("jump", hop * height + 0.012 * breath)
	_material.set_shader_parameter("squash",
			1.0 + (0.49 * hop - 1.1 * landing) * height + 0.018 * breath + 0.02 * _speed)
	_material.set_shader_parameter("fade", fade)

	var title := Vector4(_active * (1.0 - _queued), maxf(_hover, _queued), fade, 0.0)
	if not title.is_equal_approx(_shown_title):
		_shown_title = title
		_title.queue_redraw()


func _draw() -> void:
	# El color no importa: lo pone el shader.
	draw_rect(Rect2((SIZE - QUAD) * 0.5, QUAD), Color.WHITE)


func _draw_title() -> void:
	var selected := _shown_title.x
	var width := _font.get_string_size(entry.title, HORIZONTAL_ALIGNMENT_LEFT, -1, TITLE_SIZE).x
	var box := Rect2(SIZE.x * 0.5 - width * 0.5 - 11.0, TITLE_CENTER - 12.0, width + 22.0, 24.0)
	_pill.bg_color = Color(entry.body, selected * fade)
	_title.draw_style_box(_pill, box)
	var ink := Color(1.0, 1.0, 1.0, 0.62 + 0.38 * _shown_title.y).lerp(TITLE_INK, selected)
	ink.a *= fade
	var baseline := TITLE_CENTER + (_font.get_ascent(TITLE_SIZE) - _font.get_descent(TITLE_SIZE)) * 0.5
	_title.draw_string(_font, Vector2(box.position.x + 11.0, baseline), entry.title,
			HORIZONTAL_ALIGNMENT_LEFT, -1, TITLE_SIZE, ink)


static func _approach(value: float, on: bool, speed: float, delta: float) -> float:
	return lerpf(value, 1.0 if on else 0.0, 1.0 - exp(-speed * delta))
