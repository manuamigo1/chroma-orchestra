extends Node2D
## Lienzo: hasta 12 trazos luminosos, cada uno ligado a una capa de audio viva, que se
## deforman y modulan juntos con el lápiz.

const StylusInput := preload("res://scripts/stylus_input.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const LayerModulation := preload("res://scripts/layer_modulation.gd")
const ForceField := preload("res://scripts/force_field.gd")
const ManualForceField := preload("res://scripts/manual_force_field.gd")
const Toolbar := preload("res://ui/toolbar.gd")

const MAX_STROKES := 12
const PULSE_DECAY := 4.0 # Por beat

@export var stroke_material: ShaderMaterial

var _strokes: Array[MusicalStroke] = [] # Terminados, del más antiguo al más reciente
var _drawing: MusicalStroke
var _pattern_id := 0
var _playing := true
var _sound_on_touch := true

# Se deforma si lo dice la barra o mientras se mantiene Espacio o el botón derecho.
var _deform_mode := false
var _space_held := false
var _right_held := false
var _right_tip := false # El lápiz dibuja con su botón lateral apretado
var _was_deforming := false
var _was_down := false

var _manual_field := ManualForceField.new()
var _fields: Array[ForceField] = [_manual_field] # El índice 0 es el gesto manual
var _modulation := LayerModulation.new()

# Sin tipo concreto, para que los tests puedan sustituir el puente.
@onready var _audio: Node = $AudioBridge
@onready var _stylus: StylusInput = $StylusInput
@onready var _halo: Sprite2D = $Halo
@onready var _toolbar: Toolbar = %Toolbar


func _ready() -> void:
	_stylus.sampled.connect(_on_stylus_sampled)
	_toolbar.pattern_selected.connect(func(id: int) -> void: _pattern_id = id)
	_toolbar.mode_pressed.connect(_toggle_deform_mode)
	_toolbar.undo_pressed.connect(undo)
	_toolbar.clear_pressed.connect(clear)
	_toolbar.play_pressed.connect(toggle_playing)
	_toolbar.touch_start_toggled.connect(func(on: bool) -> void: _sound_on_touch = on)
	if _audio.start_audio():
		_audio.set_playing(_playing)
	_toolbar.show_playing(_playing)
	_show_count()


func _process(delta: float) -> void:
	var pen := _stylus.current
	_manual_field.update(delta, pen.is_down and is_deforming(), pen.pos, pen.pressure,
			pen.velocity.length())
	for stroke in _strokes:
		_update_sound(stroke, delta)
	if _drawing != null:
		_update_sound(_drawing, delta)
	_update_visuals()


func is_deforming() -> bool:
	return _deform_mode or _space_held or _right_held


# --- Entrada -----------------------------------------------------------------


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_echo():
		return
	if event.keycode == KEY_SPACE:
		_space_held = event.pressed
		_mode_changed()
	elif event.keycode == KEY_Z and event.pressed and event.is_command_or_control_pressed():
		undo()


func _unhandled_input(event: InputEvent) -> void:
	if (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT
			and event.pressed):
		_right_held = true
		_mode_changed()


func _input(event: InputEvent) -> void:
	if not _right_held:
		return
	if event is InputEventMouseMotion:
		_follow_right_tip(event)
	elif (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT
			and not event.pressed):
		_release_right()


func _notification(what: int) -> void:
	# Si la ventana pierde el foco, los eventos de soltar pueden no llegar nunca.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and is_node_ready():
		_space_held = false
		_release_right()


## Según el driver, apoyar el lápiz con su botón lateral apretado llega solo como clic
## derecho. Para StylusInput es un contacto normal, así que se le traduce.
func _follow_right_tip(event: InputEventMouseMotion) -> void:
	if _right_tip:
		if event.pressure == 0.0:
			_right_tip = false
			_stylus.release()
	elif (event.pressure > 0.0 and not _stylus.current.is_down
			and not event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		_right_tip = true
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = true
		press.position = event.position
		_stylus._unhandled_input(press)


func _release_right() -> void:
	_right_held = false
	if _right_tip:
		_right_tip = false
		_stylus.release()
	_mode_changed()


func _toggle_deform_mode() -> void:
	_deform_mode = not _deform_mode
	_mode_changed()


## Al pasar a Deformar con el lápiz apoyado, el trazo termina ahí y el mismo contacto
## empieza a deformar. A la inversa hay que volver a apoyar para pintar.
func _mode_changed() -> void:
	if is_deforming() == _was_deforming:
		return
	_was_deforming = is_deforming()
	if _was_deforming:
		_finish_drawing()
	_toolbar.show_mode(_was_deforming)


func _on_stylus_sampled(sample: StylusInput.Sample) -> void:
	var began := sample.is_down and not _was_down
	_was_down = sample.is_down
	if _drawing == null:
		if began and not is_deforming():
			_begin_drawing(sample)
	elif sample.is_down:
		_drawing.extend_to(sample.pos, sample.pressure)
	else:
		_finish_drawing()


# --- Trazos --------------------------------------------------------------------


func toggle_playing() -> void:
	_playing = not _playing
	_audio.set_playing(_playing)
	_toolbar.show_playing(_playing)


func undo() -> void:
	if _drawing != null:
		_discard(_drawing)
		_drawing = null
	elif not _strokes.is_empty():
		_discard(_strokes.pop_back())
	_show_count()


func clear() -> void:
	if _drawing != null:
		_strokes.append(_drawing)
		_drawing = null
	_audio.clear_strokes()
	for stroke in _strokes:
		stroke.fade_out()
	_strokes.clear()
	_show_count()


func _begin_drawing(sample: StylusInput.Sample) -> void:
	if _strokes.size() >= MAX_STROKES:
		_toolbar.flash_count()
		return
	_drawing = MusicalStroke.new()
	_drawing.material = stroke_material
	$Strokes.add_child(_drawing)
	_drawing.set_pattern(_pattern_id)
	_drawing.layer_id = _free_layer()
	_drawing.begin(sample.pos, sample.pressure)
	if _sound_on_touch:
		_start_sound(_drawing)


func _finish_drawing() -> void:
	if _drawing == null:
		return
	var stroke := _drawing
	_drawing = null
	stroke.finish()
	if not stroke.is_long_enough():
		_discard(stroke)
		return
	_strokes.append(stroke)
	if not stroke.is_sounding:
		_start_sound(stroke)
	_show_count()


func _start_sound(stroke: MusicalStroke) -> void:
	stroke.is_sounding = _audio.add_stroke(stroke.layer_id, stroke.pattern_id, stroke.pan)
	_update_sound(stroke, 0.0)


func _discard(stroke: MusicalStroke) -> void:
	if stroke.is_sounding:
		_audio.remove_stroke(stroke.layer_id)
	stroke.fade_out()


func _free_layer() -> int:
	var used := _strokes.map(func(stroke: MusicalStroke) -> int: return stroke.layer_id)
	for id in MAX_STROKES:
		if id not in used:
			return id
	return -1


func _show_count() -> void:
	_toolbar.show_count(_strokes.size(), MAX_STROKES)


# --- Sonido e imagen -------------------------------------------------------------


func _update_sound(stroke: MusicalStroke, delta: float) -> void:
	stroke.update_sound(delta)
	if not stroke.is_sounding:
		return
	_modulation.cutoff = stroke.cutoff
	_modulation.reverb = MusicalStroke.REST_REVERB
	_modulation.expression = stroke.expression
	_modulation.tremolo = 0.0
	_modulation.wobble = 0.0
	for field in _fields:
		if field.strength > 0.0:
			field.apply_to(_modulation, stroke.distance_to(field.position, field.radius))
	# El motor acota a [0, 1].
	_audio.update_layer_modulation(stroke.layer_id, _modulation.cutoff, _modulation.reverb,
			_modulation.expression, _modulation.tremolo, _modulation.wobble)
	_audio.set_layer_pan(stroke.layer_id, stroke.pan)


func _update_visuals() -> void:
	var beat: float = _audio.get_clock_beat()
	var pulse := exp(-PULSE_DECAY * fposmod(beat, 1.0)) if _playing else 0.0
	stroke_material.set_shader_parameter("beat_pulse", pulse)
	_toolbar.show_pulse(pulse)
	_upload_fields()

	_halo.position = _manual_field.position + _manual_field.drag
	_halo.modulate.a = _manual_field.strength
	_halo.visible = _manual_field.strength > 0.0


func _upload_fields() -> void:
	var shapes := PackedVector4Array()
	var drags := PackedVector2Array()
	shapes.resize(ForceField.MAX_FIELDS)
	drags.resize(ForceField.MAX_FIELDS)
	for i in _fields.size():
		var field := _fields[i]
		shapes[i] = Vector4(field.position.x, field.position.y, field.radius, field.strength)
		drags[i] = field.drag
	stroke_material.set_shader_parameter("field_shape", shapes)
	stroke_material.set_shader_parameter("field_drag", drags)
