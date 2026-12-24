extends Node2D
## Lienzo: muchos trazos luminosos que se deforman con el lápiz o con remolinos anclados.
## Los cercanos del mismo color comparten una de las 12 capas de audio (layer_pool.gd).

const StylusInput := preload("res://scripts/stylus_input.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const AudioLayer := preload("res://scripts/audio_layer.gd")
const LayerPool := preload("res://scripts/layer_pool.gd")
const RoleSound := preload("res://scripts/role_sound.gd")
const ForceField := preload("res://scripts/force_field.gd")
const ManualForceField := preload("res://scripts/manual_force_field.gd")
const VortexField := preload("res://scripts/vortex_field.gd")
const Vortices := preload("res://scripts/vortices.gd")
const Toolbar := preload("res://ui/toolbar.gd")
const SceneStrip := preload("res://ui/scene_strip.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const Mode := Toolbar.Mode

const MAX_STROKES := 128
const JOIN_DISTANCE := 0.24 # Del ancho de pantalla: más cerca, comparten capa
const PULSE_DECAY := 4.0 # Por beat
const WAVE_TIME := 0.45 # s que tarda el color de una escena en cruzar la pantalla

@export var stroke_material: ShaderMaterial
## Carpeta de escenas importadas; vacía, la de los documentos del usuario.
@export var scenes_folder := ""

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
var _pool := LayerPool.new()
var _scenes := {} # id del puente -> SceneLibrary.Entry
var _scene := 0 # La que suena

# Sin tipo concreto, para que los tests puedan sustituir el puente.
@onready var _audio: Node = $AudioBridge
@onready var _stylus: StylusInput = $StylusInput
@onready var _vortices: Vortices = $Vortices
@onready var _halo: Sprite2D = $Halo
@onready var _toolbar: Toolbar = %Toolbar
@onready var _strip: SceneStrip = %SceneStrip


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
	_toolbar.scenes_pressed.connect(func() -> void:
			_strip.toggle()
			_toolbar.show_scenes_open(_strip.is_open))
	_strip.scene_chosen.connect(_on_scene_chosen)
	_load_scenes()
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
		stroke.update_sound(delta)
	if _drawing != null:
		_drawing.update_sound(delta)
	for layer in _pool.layers:
		_update_layer(layer, delta)
	_update_scene(delta)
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
	_pool.layers.clear()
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
	_drawing.set_pattern(_pattern_id, _scenes[_scene].palette)
	_drawing.begin(sample.pos, sample.pressure)
	if _sound_on_touch:
		_start_sound(_drawing)
		_show_count()


func _finish_drawing() -> void:
	if _drawing == null:
		return
	var stroke := _drawing
	_drawing = null
	stroke.finish()
	if not stroke.is_long_enough():
		_discard(stroke)
		_show_count()
		return
	_strokes.append(stroke)
	_history.append(stroke)
	if stroke.layer_id < 0:
		_start_sound(stroke)
	_show_count()


## Une el trazo a la capa cercana de su color o le abre una nueva. Decide el punto donde
## empezó, lo único que se sabe al apoyar el lápiz.
func _start_sound(stroke: MusicalStroke) -> void:
	var role := stroke.pattern_id
	var reach := JOIN_DISTANCE * get_viewport_rect().size.x
	var layer := _pool.find(role, stroke.points[0], reach)
	if layer != null:
		stroke.start_from_rest()
		layer.join(stroke)
		_audio.touch_layer(layer.id)
	else:
		layer = _pool.open(role)
		if not _audio.add_stroke(layer.id, role, stroke.pan):
			_pool.layers.erase(layer)
			return
		layer.start_with(stroke)
	_update_layer(layer, 0.0)


## La capa solo se apaga con su última pincelada.
func _discard(stroke: MusicalStroke) -> void:
	_history.erase(stroke)
	var layer := _pool.by_id(stroke.layer_id)
	if layer != null:
		layer.strokes.erase(stroke)
		if layer.strokes.is_empty():
			_pool.layers.erase(layer)
			_audio.remove_stroke(layer.id)
	stroke.fade_out()


## El contador es el de lo que se está creando: trazos o remolinos.
func _show_count() -> void:
	if _mode == Mode.VORTEX:
		_toolbar.show_vortex_count(_vortices.count(), Vortices.MAX_VORTICES)
	else:
		_toolbar.show_stroke_count(_strokes.size(), MAX_STROKES,
				_pool.layers.size(), LayerPool.MAX_LAYERS)
	_toolbar.show_can_undo(not _history.is_empty())


func _on_vortex_added(vortex: VortexField) -> void:
	_history.append(vortex)
	_show_count()


func _on_vortex_removed(vortex: VortexField) -> void:
	_history.erase(vortex)
	_show_count()


# --- Escenas ----------------------------------------------------------------------


func _load_scenes() -> void:
	var folder := scenes_folder if not scenes_folder.is_empty() else SceneLibrary.default_folder()
	var entries := SceneLibrary.load_all(_audio, folder)
	for entry in entries:
		_scenes[entry.id] = entry
	_strip.setup(entries)


## Tocar la que ya suena solo sirve para retirar otra que esté en cola.
func _on_scene_chosen(id: int) -> void:
	var pending: int = _audio.get_pending_scene()
	if id != (pending if pending >= 0 else _scene):
		_audio.set_scene(id)


## El motor decide cuándo entra la escena; la imagen lo sigue.
func _update_scene(delta: float) -> void:
	var active: int = _audio.get_active_scene()
	var pending: int = _audio.get_pending_scene()
	if active != _scene:
		_scene = active
		_recolor(_scenes[active].palette)
	_strip.update(delta, _audio.get_clock_beat(), _playing, active, pending)


## Los trazos siguen vivos y toman los colores nuevos en una ola que sale de la tarjeta.
func _recolor(palette: PackedColorArray) -> void:
	_toolbar.show_palette(palette)
	var origin := _strip.center_of(_scene) if _strip.is_open else _toolbar.scenes_button_center()
	var width := get_viewport_rect().size.x
	for stroke in _strokes:
		stroke.recolor(palette, WAVE_TIME * stroke.center().distance_to(origin) / width)
	if _drawing != null:
		_drawing.recolor(palette, 0.0)


# --- Sonido e imagen -------------------------------------------------------------


func _update_layer(layer: AudioLayer, delta: float) -> void:
	layer.update(delta, _fields)
	var modulation := layer.modulation
	var role := layer.role
	# El motor acota a [0, 1].
	_audio.update_layer_modulation(layer.id,
			RoleSound.cutoff_at(role, modulation.opening),
			MusicalStroke.REST_REVERB + modulation.reverb * RoleSound.REVERB_GAIN[role],
			modulation.expression,
			modulation.tremolo * RoleSound.TREMOLO_GAIN[role],
			modulation.wobble * RoleSound.WOBBLE_GAIN[role])
	_audio.set_layer_pan(layer.id, layer.pan)


func _update_visuals() -> void:
	var beat: float = _audio.get_clock_beat()
	var pulse := exp(-PULSE_DECAY * fposmod(beat, 1.0)) if _playing else 0.0
	stroke_material.set_shader_parameter("beat_pulse", pulse)
	_toolbar.show_pulse(pulse)
	var pending: int = _audio.get_pending_scene()
	_toolbar.show_queued_scene(_scenes[pending].body if pending >= 0 else Color.TRANSPARENT, pulse)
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
