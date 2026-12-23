extends Node2D
## Lienzo: hasta 12 trazos luminosos, cada uno ligado a una capa de audio viva, que se
## deforman y modulan juntos con el lápiz o con remolinos anclados.

const StylusInput := preload("res://scripts/stylus_input.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const LayerModulation := preload("res://scripts/layer_modulation.gd")
const RoleSound := preload("res://scripts/role_sound.gd")
const ForceField := preload("res://scripts/force_field.gd")
const ManualForceField := preload("res://scripts/manual_force_field.gd")
const VortexField := preload("res://scripts/vortex_field.gd")
const Vortices := preload("res://scripts/vortices.gd")
const Toolbar := preload("res://ui/toolbar.gd")
const Mode := Toolbar.Mode

const MAX_STROKES := 12
const PULSE_DECAY := 4.0 # Por beat

@export var stroke_material: ShaderMaterial

var _strokes: Array[MusicalStroke] = [] # Terminados, del más antiguo al más reciente
var _drawing: MusicalStroke
var _history := [] # Trazos y remolinos vivos, en orden de creación
var _pattern_id := 0
var _playing := true
var _sound_on_touch := true

# El modo de la barra; mantener Espacio o el botón derecho deforma sea cual sea.
var _mode := Mode.PAINT
var _space_held := false
var _right_held := false
var _right_tip := false # El lápiz dibuja con su botón lateral apretado
var _shown_mode := Mode.PAINT
var _vortex_contact := false # El contacto en curso maneja un remolino
var _was_down := false

var _manual_field := ManualForceField.new()
var _fields: Array[ForceField] = [_manual_field] # El 0 es el gesto manual; siguen los remolinos
var _modulation := LayerModulation.new()

# Sin tipo concreto, para que los tests puedan sustituir el puente.
@onready var _audio: Node = $AudioBridge
@onready var _stylus: StylusInput = $StylusInput
@onready var _vortices: Vortices = $Vortices
@onready var _halo: Sprite2D = $Halo
@onready var _toolbar: Toolbar = %Toolbar


func _ready() -> void:
	_stylus.sampled.connect(_on_stylus_sampled)
	_vortices.added.connect(_on_vortex_added)
	_vortices.removed.connect(_on_vortex_removed)
	_vortices.rejected.connect(func() -> void: _toolbar.flash_count())
	_toolbar.pattern_selected.connect(_on_pattern_selected)
	_toolbar.mode_pressed.connect(func() -> void:
			_set_mode(Mode.DEFORM if _mode == Mode.PAINT else Mode.PAINT))
	_toolbar.vortex_pressed.connect(func() -> void:
			_set_mode(Mode.PAINT if _mode == Mode.VORTEX else Mode.VORTEX))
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
	_vortices.update(delta, _audio.get_clock_beat())
	_fields.resize(1)
	for vortex in _vortices.fields:
		_fields.append(vortex)
	for stroke in _strokes:
		_update_sound(stroke, delta)
	if _drawing != null:
		_update_sound(_drawing, delta)
	_update_visuals()


func is_deforming() -> bool:
	return _active_mode() == Mode.DEFORM


func _active_mode() -> Mode:
	return Mode.DEFORM if _space_held or _right_held else _mode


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


func _set_mode(mode: Mode) -> void:
	_mode = mode
	_mode_changed()
	_show_count()


## Elegir un color con los remolinos activos es querer volver a pintar.
func _on_pattern_selected(id: int) -> void:
	_pattern_id = id
	if _mode == Mode.VORTEX:
		_set_mode(Mode.PAINT)


## Al pasar a Deformar con el lápiz apoyado, el trazo (o el remolino) se queda como está
## y el mismo contacto empieza a deformar. A la inversa hay que volver a apoyar.
func _mode_changed() -> void:
	if _active_mode() == _shown_mode:
		return
	_shown_mode = _active_mode()
	_finish_drawing()
	_vortices.cancel()
	_vortex_contact = false
	_toolbar.show_mode(_shown_mode)


func _on_stylus_sampled(sample: StylusInput.Sample) -> void:
	var began := sample.is_down and not _was_down
	_was_down = sample.is_down
	if _vortex_contact:
		if sample.is_down:
			_vortices.drag_to(sample.pos)
		else:
			_vortex_contact = false
			_vortices.release()
	elif _drawing == null:
		if began and _active_mode() == Mode.PAINT:
			_begin_drawing(sample)
		elif began and _active_mode() == Mode.VORTEX:
			_vortex_contact = true
			_vortices.press(sample.pos)
	elif sample.is_down:
		_drawing.extend_to(sample.pos, sample.pressure)
	else:
		_finish_drawing()


# --- Trazos y remolinos --------------------------------------------------------------------


func toggle_playing() -> void:
	_playing = not _playing
	_audio.set_playing(_playing)
	_toolbar.show_playing(_playing)


func undo() -> void:
	if _drawing != null:
		_discard(_drawing)
		_drawing = null
	elif not _history.is_empty():
		var last: Object = _history.back()
		if last is VortexField:
			_vortices.remove(last)
		else:
			_strokes.erase(last)
			_discard(last)
	_show_count()


func clear() -> void:
	if _drawing != null:
		_strokes.append(_drawing)
		_drawing = null
	_audio.clear_strokes()
	for stroke in _strokes:
		stroke.fade_out()
	_strokes.clear()
	_history.clear()
	_vortices.clear()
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
	_history.append(stroke)
	if not stroke.is_sounding:
		_start_sound(stroke)
	_show_count()


func _start_sound(stroke: MusicalStroke) -> void:
	stroke.is_sounding = _audio.add_stroke(stroke.layer_id, stroke.pattern_id, stroke.pan)
	_update_sound(stroke, 0.0)


func _discard(stroke: MusicalStroke) -> void:
	_history.erase(stroke)
	if stroke.is_sounding:
		_audio.remove_stroke(stroke.layer_id)
	stroke.fade_out()


func _free_layer() -> int:
	var used := _strokes.map(func(stroke: MusicalStroke) -> int: return stroke.layer_id)
	for id in MAX_STROKES:
		if id not in used:
			return id
	return -1


## El contador es el de lo que se está creando: trazos o remolinos.
func _show_count() -> void:
	if _mode == Mode.VORTEX:
		_toolbar.show_count(_vortices.count(), Vortices.MAX_VORTICES)
	else:
		_toolbar.show_count(_strokes.size(), MAX_STROKES)
	_toolbar.show_can_undo(not _history.is_empty())


func _on_vortex_added(vortex: VortexField) -> void:
	_history.append(vortex)
	_show_count()


func _on_vortex_removed(vortex: VortexField) -> void:
	_history.erase(vortex)
	_show_count()


# --- Sonido e imagen -------------------------------------------------------------


func _update_sound(stroke: MusicalStroke, delta: float) -> void:
	stroke.update_sound(delta)
	if not stroke.is_sounding:
		return
	_modulation.opening = stroke.opening
	_modulation.reverb = 0.0
	_modulation.expression = stroke.expression
	_modulation.tremolo = 0.0
	_modulation.wobble = 0.0
	for field in _fields:
		var influence := 1.0 if field == _manual_field else stroke.vortex_influence
		if field.strength * influence > 0.0:
			field.apply_to(_modulation, stroke.distance_to(field.position, field.radius), influence)
	var role := stroke.pattern_id
	# El motor acota a [0, 1].
	_audio.update_layer_modulation(stroke.layer_id,
			RoleSound.cutoff_at(role, _modulation.opening),
			MusicalStroke.REST_REVERB + _modulation.reverb * RoleSound.REVERB_GAIN[role],
			_modulation.expression,
			_modulation.tremolo * RoleSound.TREMOLO_GAIN[role],
			_modulation.wobble * RoleSound.WOBBLE_GAIN[role])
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
	var twists := PackedFloat32Array()
	shapes.resize(ForceField.MAX_FIELDS)
	drags.resize(ForceField.MAX_FIELDS)
	twists.resize(ForceField.MAX_FIELDS)
	for i in _fields.size():
		var field := _fields[i]
		shapes[i] = Vector4(field.position.x, field.position.y, field.radius, field.strength)
		drags[i] = field.drag
		twists[i] = field.twist
	stroke_material.set_shader_parameter("field_shape", shapes)
	stroke_material.set_shader_parameter("field_drag", drags)
	stroke_material.set_shader_parameter("field_twist", twists)
