extends Node2D
## Lienzo: muchos trazos que se deforman con el lápiz o con remolinos anclados, en papel o de noche.
## Los cercanos de la misma herramienta comparten una de las 12 capas de audio (layer_pool.gd). Debajo va el
## paisaje (landscape.gd), que se pinta con las mismas manos pero no suena.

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
const Welcome := preload("res://ui/welcome.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const EraserCursor := preload("res://scripts/eraser_cursor.gd")
const CanvasBackground := preload("res://scripts/canvas_background.gd")
const Papers := preload("res://scripts/papers.gd")
const Landscape := preload("res://scripts/landscape.gd")
const LandShape := preload("res://scripts/land_shape.gd")
const PaperPicker := preload("res://ui/paper_picker.gd")
const PaintBox := preload("res://ui/paint_box.gd")
const Brushes := preload("res://scripts/brushes.gd")
const Hint := preload("res://ui/hint.gd")
const Mode := Toolbar.Mode

const MAX_STROKES := 128
const JOIN_DISTANCE := 0.24 # Del ancho de pantalla: más cerca, comparten capa
const MAX_ERASED := 128 # Trazos borrados que se guardan para Deshacer
const CORE_SIZE := 14.0 # px: el núcleo de un remolino, para la goma
const TAP_DISTANCE := 8.0 # px: con la goma, menos es un toque suelto
const SHAPE_PAUSE := 48.0 # px que avanza la goma entre dos formas del paisaje: se solapan mucho
const SWELL_BEATS := 2.0 # Lo que tarda la tinta en respirar una vez
const PULSE_DECAY := 4.0 # Por beat
const WAVE_TIME := 0.45 # s que tarda el color de una escena en cruzar la pantalla

## Una pasada de la goma. Deshacer la revierte entera.
class Erasure:
	var strokes: Array[MusicalStroke] = [] # En el orden en que se borraron
	var layers: Array[AudioLayer] = [] # La de cada uno; null si no sonaba
	var places := PackedInt32Array() # Su sitio entre los trazos del lienzo
	var turns := PackedInt32Array() # Su sitio en la capa; el 0 es el ancla
	var shapes: Array[LandShape] = [] # Las del paisaje, también en orden
	var shape_places := PackedInt32Array()
	var cuts := {} # Trazo -> cómo estaba antes de la pasada (MusicalStroke.gone)
	var vortices: Array[VortexField] = []

	func has_music() -> bool:
		return not strokes.is_empty() or not cuts.is_empty() or not vortices.is_empty()

@export var stroke_material: ShaderMaterial ## De noche
@export var dry_material: ShaderMaterial ## En papel: todos menos la acuarela
@export var water_material: ShaderMaterial
## Carpeta de escenas importadas; vacía, la de los documentos del usuario.
@export var scenes_folder := ""
@export var show_welcome := true
## Dónde se guarda la última escena de cada bioma.
@export var memory_path := "user://biomas.cfg"

var _strokes: Array[MusicalStroke] = [] # Terminados, del más antiguo al más reciente
var _drawing: MusicalStroke
# Lo que puede revertir Deshacer: trazos, formas, remolinos y pasadas de la goma. Un trazo borrado
# conserva su sitio, porque la pasada que lo recupera está siempre después.
var _history := []
var _brush := Brushes.CHARCOAL
var _pigments: Array[int] = Brushes.HOME_PIGMENT.duplicate() # El que recuerda cada herramienta
var _on_land := false # Se pinta el paisaje y no la música
var _tool := LandShape.Tool.BLOT
var _land_pigments: Array[int] = LandShape.NATURAL_COLOR.duplicate() # El que recuerda cada una
var _muted := false
var _playing := true
var _waiting := false # La música no ha empezado: espera a Play o al primer trazo
var _woken_by: MusicalStroke # El trazo en curso que la ha puesto en marcha
var _sound_due := false # El trazo en curso sonará en cuanto el reloj eche a andar
var _sound_on_touch := true

# El modo de la barra; mantener Espacio o el botón derecho deforma sea cual sea.
var _mode := Mode.PAINT
var _space_held := false
var _right_held := false
var _right_tip := false # El lápiz dibuja con su botón lateral apretado
var _shown_mode := Mode.PAINT
var _vortex_contact := false # El contacto en curso maneja un remolino
var _erasing := false # El contacto en curso borra
var _erasing_land := false # y es el paisaje
var _erasure: Erasure # Lo que lleva borrado
var _eraser_pos := Vector2.ZERO
var _eraser_path := 0.0
var _since_shape := INF # px desde la última forma borrada
var _was_down := false

var _manual_field := ManualForceField.new()
var _fields: Array[ForceField] = [_manual_field] # El 0 es el gesto manual; siguen los remolinos
var _pool := LayerPool.new()
var _sent_shapes := {} # layer_id -> lo último que conoce el motor (AudioLayer.shape)
var _sent_masks := {} # Y de su máscara; las que faltan están enteras
var _biomes := {} # id de cada escena en el puente -> SceneLibrary.Biome
var _scene := 0 # La que suena

# Sin tipo concreto, para que los tests puedan sustituir el puente.
@onready var _audio: Node = $AudioBridge
@onready var _stylus: StylusInput = $StylusInput
@onready var _vortices: Vortices = $Vortices
@onready var _eraser_cursor: EraserCursor = $EraserCursor
@onready var _background: CanvasBackground = $Background
@onready var _landscape: Landscape = _background.landscape
@onready var _halo: Sprite2D = $Halo
@onready var _halo_ink: Sprite2D = $HaloInk
@onready var _toolbar: Toolbar = %Toolbar
@onready var _strip: SceneStrip = %SceneStrip
@onready var _picker: PaperPicker = %PaperPicker
@onready var _paints: PaintBox = %PaintBox
@onready var _welcome: Welcome = %Welcome
@onready var _hint: Hint = %Hint


func _ready() -> void:
	$NightSheet.add_child(_background.night_sheet)
	for paint in [stroke_material, dry_material, water_material]:
		Papers.dress_noise(paint)
	Papers.dress_noise(_vortices.ink_material)
	_stylus.sampled.connect(_on_stylus_sampled)
	_vortices.added.connect(_on_vortex_added)
	_vortices.removed.connect(_on_vortex_removed)
	_vortices.rejected.connect(func() -> void: _toolbar.flash_count())
	_toolbar.brush_selected.connect(_on_brush_selected)
	_toolbar.pigment_pressed.connect(func() -> void:
			_strip.fold()
			_picker.fold()
			_paints.toggle())
	_paints.toggled.connect(_toolbar.show_paints_open)
	_paints.pigment_chosen.connect(_on_pigment_chosen)
	_toolbar.mode_pressed.connect(func() -> void:
			_set_mode(Mode.DEFORM if _mode == Mode.PAINT else Mode.PAINT))
	_toolbar.vortex_pressed.connect(func() -> void:
			_set_mode(Mode.PAINT if _mode == Mode.VORTEX else Mode.VORTEX))
	_toolbar.erase_pressed.connect(func() -> void:
			_set_mode(Mode.PAINT if _mode == Mode.ERASE else Mode.ERASE))
	_toolbar.undo_pressed.connect(undo)
	_toolbar.clear_pressed.connect(clear)
	_toolbar.play_pressed.connect(toggle_playing)
	_toolbar.touch_start_toggled.connect(func(on: bool) -> void: _sound_on_touch = on)
	_toolbar.scenes_pressed.connect(func() -> void:
			_picker.fold()
			_paints.fold()
			_strip.toggle())
	_toolbar.paper_pressed.connect(func() -> void:
			_strip.fold()
			_paints.fold()
			_picker.toggle())
	_toolbar.land_pressed.connect(func() -> void: _set_land(not _on_land))
	_toolbar.tool_selected.connect(func(tool: int) -> void:
			_tool = tool as LandShape.Tool
			_show_brush()
			_back_to_paint())
	_toolbar.sound_pressed.connect(_toggle_sound)
	_welcome.sound_pressed.connect(_toggle_sound)
	_toolbar.announced.connect(_hint.tell.bind(_toolbar))
	_picker.toggled.connect(_toolbar.show_papers_open)
	_picker.paper_chosen.connect(func(id: int) -> void: _change_paper(id, _background.tint, _picker.center_of(id)))
	_picker.tint_chosen.connect(func(tint: int) -> void: _change_paper(Papers.SHEET, tint, _picker.tint_center(tint)))
	_strip.toggled.connect(_toolbar.show_scenes_open)
	_strip.cover_chosen.connect(_on_cover_chosen)
	_strip.biome_chosen.connect(_on_biome_chosen)
	_welcome.chosen.connect(_on_welcome_chosen)
	_welcome.departed.connect(_on_welcome_departed)
	_welcome.landed.connect(_toolbar.land_creature)
	_welcome.visible = show_welcome
	_toolbar.visible = not show_welcome
	_load_scenes()
	_playing = not show_welcome
	_waiting = show_welcome
	if _audio.start_audio() and _playing:
		_audio.set_playing(true)
	_toolbar.show_playing(_playing, _waiting)
	_toolbar.show_creature(_biomes[_scene])
	if not show_welcome: # Con ella, el lienzo está a oscuras hasta que se elija
		_show_biome(_biomes[_scene], Vector2.ZERO, true)
	_show_skin()
	_show_brush()
	_show_count()


func _process(delta: float) -> void:
	_mode_changed() # El lápiz puede haberse dado la vuelta sin llegar a tocar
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
	if _sound_due and _audio.get_clock_beat() > 0.0:
		_sound_due = false
		if _drawing != null and _drawing.layer_id < 0:
			_start_sound(_drawing)
			_show_count()
	var levels: PackedFloat32Array = _audio.get_layer_levels()
	for layer in _pool.layers:
		_update_layer(layer, delta)
		layer.show_level(delta, levels[layer.id], _playing)
	_update_scene(delta)
	_eraser_cursor.update(delta, _active_mode() == Mode.ERASE and not _welcome.is_waiting()
			and (pen.is_down or _stylus.can_hover), _stylus.hover_pos, _erasing)
	_hint.update(delta, _toolbar, _stylus.can_hover and not pen.is_down)
	_picker.update(delta)
	_paints.update(delta, _toolbar.pigment_button_center().x)
	_update_visuals(delta)


func is_deforming() -> bool:
	return _active_mode() == Mode.DEFORM


func _active_mode() -> Mode:
	if _stylus.current.eraser:
		return Mode.ERASE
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


## Elegir herramienta o color con los remolinos o la goma activos es querer volver a pintar.
func _on_brush_selected(brush: int) -> void:
	_brush = brush
	_show_brush()
	_back_to_paint()


func _on_pigment_chosen(pigment: int) -> void:
	if _on_land:
		_land_pigments[_tool] = pigment
	else:
		_pigments[_brush] = pigment
	_show_brush()
	_back_to_paint()


func _show_brush() -> void:
	if _on_land:
		_toolbar.show_tool(_tool, _land_pigments[_tool])
	else:
		_toolbar.show_brush(_brush, _pigments)
	_paints.show_pigment(_land_pigments[_tool] if _on_land else _pigments[_brush])


func _back_to_paint() -> void:
	if _mode in [Mode.VORTEX, Mode.ERASE]:
		_set_mode(Mode.PAINT)


## Pasa de la música al paisaje mudo, o al revés.
func _set_land(on: bool) -> void:
	_finish_drawing()
	_on_land = on
	_paints.fold()
	_toolbar.show_land(on)
	_show_brush()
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
	_stop_erasing()
	_toolbar.show_mode(_shown_mode)


func _on_stylus_sampled(sample: StylusInput.Sample) -> void:
	var began := sample.is_down and not _was_down
	_was_down = sample.is_down
	if began:
		_strip.fold()
		_picker.fold()
		_paints.fold()
	if sample.eraser and _shown_mode != Mode.ERASE:
		# Se ha sabido con el lápiz ya apoyado: lo que empezó no era un trazo.
		began = sample.is_down
		if _drawing != null:
			_discard(_drawing)
			_drawing = null
		_landscape.cancel()
		_vortices.abort()
		_mode_changed()
		_show_count()
	if _erasing:
		if sample.is_down:
			_eraser_cursor.press(sample.pressure)
			_erase_to(sample.pos)
		else:
			_stop_erasing()
	elif began and _active_mode() == Mode.ERASE:
		_erasing = true
		_erasure = null
		# La capa en la que se está o, si está vacía, la otra. Se decide al apoyar: una pasada que acaba con
		# los trazos no debe seguir con el paisaje.
		_erasing_land = _has_land() if _has_music() != _has_land() else _on_land
		_eraser_pos = sample.pos
		_eraser_path = 0.0
		_since_shape = INF
		_eraser_cursor.press(sample.pressure)
		_erase_to(sample.pos)
	elif _vortex_contact:
		if sample.is_down:
			_vortices.drag_to(sample.pos)
		else:
			_vortex_contact = false
			_vortices.release()
	elif _landscape.sketch != null:
		if sample.is_down:
			_landscape.extend_to(sample.pos, sample.pressure)
		else:
			_finish_drawing()
	elif _drawing == null:
		if began and _active_mode() == Mode.PAINT:
			if _on_land:
				if not _landscape.begin(_tool, _land_pigments[_tool], sample.pos, sample.pressure):
					_toolbar.flash_count()
			else:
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
	_waiting = false
	_set_playing(not _playing)


func _set_playing(playing: bool) -> void:
	_playing = playing
	_audio.set_playing(playing)
	_toolbar.show_playing(playing, _waiting)


## Calla o devuelve el sonido, sin tocar nada más: ni la música se para ni el dibujo se apaga.
func _toggle_sound() -> void:
	_muted = not _muted
	_audio.set_muted(_muted)
	_toolbar.show_muted(_muted)
	_welcome.show_muted(_muted)


## Prepara el bioma en silencio: la música empezará con Play o con el primer trazo.
func _hold_music() -> void:
	_waiting = true
	_woken_by = null
	_sound_due = false
	_set_playing(false)


func undo() -> void:
	_erasing = false # Lo que siga borrando este contacto ya no tendría vuelta atrás
	if _drawing != null:
		_discard(_drawing)
		_drawing = null
	elif _landscape.sketch != null:
		_landscape.cancel()
	elif not _history.is_empty():
		var last: Object = _history.back()
		if last is VortexField:
			_vortices.remove(last)
		elif last is Erasure:
			_history.pop_back()
			_restore(last)
		elif last is LandShape:
			_history.pop_back()
			_landscape.remove(last)
			_landscape.forget(last)
		else:
			_strokes.erase(last)
			_discard(last)
	_show_count()


## Deja limpia la capa en la que se está, incluido lo que se esté dibujando. Si ya lo está, la otra. No se
## deshace.
func clear() -> void:
	_erasing = false
	var land := _on_land
	if (not _has_land() if land else not _has_music()):
		land = not land
	if land:
		_clear_land()
	else:
		_clear_music()
	_toolbar.announce_cleared(land, _has_music() if land else _has_land())
	_show_count()


func _has_music() -> bool:
	return not _strokes.is_empty() or _drawing != null or _vortices.count() > 0


func _has_land() -> bool:
	return not _landscape.shapes.is_empty() or _landscape.sketch != null


func _clear_music() -> void:
	if _drawing != null:
		_strokes.append(_drawing)
		_drawing = null
	_audio.clear_strokes()
	for stroke in _strokes:
		stroke.fade_out()
	for entry: Object in _history:
		if entry is Erasure:
			for stroke: MusicalStroke in entry.strokes:
				stroke.fade_out()
			entry.strokes.clear()
			entry.cuts.clear()
			entry.vortices.clear()
	_strokes.clear()
	_pool.layers.clear()
	_sent_shapes.clear()
	_sent_masks.clear()
	_vortices.clear()
	_history = _history.filter(func(entry: Object) -> bool:
			return entry is LandShape or entry is Erasure and not entry.shapes.is_empty())


func _clear_land() -> void:
	_landscape.cancel()
	for shape: LandShape in _landscape.shapes.duplicate():
		_landscape.remove(shape)
		_landscape.forget(shape)
	for entry: Object in _history:
		if entry is Erasure:
			for shape: LandShape in entry.shapes:
				_landscape.forget(shape)
			entry.shapes.clear()
	_history = _history.filter(func(entry: Object) -> bool:
			return not entry is LandShape and not (entry is Erasure and not entry.has_music()))


func _begin_drawing(sample: StylusInput.Sample) -> void:
	if _strokes.size() >= MAX_STROKES:
		_toolbar.flash_count()
		return
	_drawing = MusicalStroke.new()
	_drawing.setup([stroke_material, dry_material, water_material], CanvasBackground.LIGHT_LAYER, CanvasBackground.INK_LAYER)
	$Strokes.add_child(_drawing)
	_drawing.set_brush(_brush, _pigments[_brush], _dressed().palette, _dressed().ink)
	_drawing.begin(sample.pos, sample.pressure)
	if _waiting:
		_waiting = false
		_woken_by = _drawing
		_set_playing(true)
		# En el beat 0 el motor toca lo escrito, y el clarinete tarda medio segundo en entrar.
		# Un instante después, en cambio, toda capa nueva suena al momento.
		_sound_due = _sound_on_touch and _audio.get_clock_beat() <= 0.0
	if _sound_on_touch and not _sound_due:
		_start_sound(_drawing)
		_show_count()


func _finish_drawing() -> void:
	if _landscape.sketch != null:
		var shape := _landscape.finish()
		if shape != null:
			_history.append(shape)
		_show_count()
	if _drawing == null:
		return
	var stroke := _drawing
	_drawing = null
	stroke.finish()
	if not stroke.is_long_enough():
		_discard(stroke)
		_show_count()
		return
	_woken_by = null
	_strokes.append(stroke)
	_history.append(stroke)
	if stroke.layer_id < 0:
		_start_sound(stroke)
	var layer := _pool.by_id(stroke.layer_id)
	if layer != null:
		layer.settle(stroke)
		_send_gestures()
	_show_count()


## Une el trazo a la capa cercana de su papel o le abre una nueva. Decide el punto donde
## empezó, lo único que se sabe al apoyar el lápiz.
func _start_sound(stroke: MusicalStroke) -> void:
	var role := stroke.role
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
	_send_masks() # Un trazo nuevo está entero: lo callado de su capa vuelve
	_update_layer(layer, 0.0)


func _discard(stroke: MusicalStroke) -> void:
	_history.erase(stroke)
	_silence(stroke)
	_send_gestures()
	stroke.fade_out()
	if stroke == _woken_by: # Era un roce, no el primer trazo
		_hold_music()


## La capa solo se apaga con su última pincelada.
func _silence(stroke: MusicalStroke) -> void:
	var layer := _pool.by_id(stroke.layer_id)
	if layer != null:
		layer.strokes.erase(stroke)
		if layer.strokes.is_empty():
			_pool.layers.erase(layer)
			_sent_shapes.erase(layer.id)
			_sent_masks.erase(layer.id)
			_audio.remove_stroke(layer.id)


## Manda al motor la forma de las capas que han cambiado y los tramos que les ha quitado la goma. Todo es del
## ancla menos la densidad, que depende de cuántas pinceladas la acompañan.
func _send_gestures() -> void:
	for layer in _pool.layers:
		if layer.gesture == null:
			continue
		var shape := layer.shape()
		if _sent_shapes.get(layer.id) != shape:
			_sent_shapes[layer.id] = shape
			_audio.callv("set_layer_gesture", [layer.id] + shape)
	_send_masks()


func _send_masks() -> void:
	for layer in _pool.layers:
		var mask := layer.mask()
		if _sent_masks.get(layer.id, AudioLayer.WHOLE) != mask:
			_sent_masks[layer.id] = mask
			_audio.set_layer_mask(layer.id, mask)


# --- Goma ------------------------------------------------------------------------


## Recorre lo que hay entre dos muestras del lápiz: por deprisa que vaya, no se salta nada.
func _erase_to(pos: Vector2) -> void:
	var steps := maxi(ceili(_eraser_pos.distance_to(pos) / EraserCursor.RADIUS), 1)
	var erased := false
	for i in range(1, steps + 1):
		var at := _eraser_pos.lerp(pos, float(i) / steps)
		_since_shape += _eraser_pos.distance_to(pos) / steps
		if _erase_shape(at) if _erasing_land else _erase_music(at):
			erased = true
	_eraser_path += _eraser_pos.distance_to(pos)
	_eraser_pos = pos
	if erased:
		_erased_something()


## Un toque suelto que no ha encontrado nada en su capa borra lo que haya debajo en la otra.
func _stop_erasing() -> void:
	if not _erasing:
		return
	_erasing = false
	if _erasure == null and _eraser_path < TAP_DISTANCE:
		_since_shape = INF
		if _erase_music(_eraser_pos) or _erase_shape(_eraser_pos):
			_erased_something()


## De los trazos se va el trozo que toca; un trazo entero, solo cuando no queda nada de él. Los remolinos, enteros.
func _erase_music(at: Vector2) -> bool:
	var rest := _undeformed(at)
	var erased := false
	var whole := false
	for stroke: MusicalStroke in _strokes.duplicate():
		var before := stroke.gone
		if stroke.cut(at.lerp(rest, stroke.vortex_influence), _eraser_cursor.radius, not _background.is_night()):
			_open_erasure()
			if not _erasure.cuts.has(stroke):
				_erasure.cuts[stroke] = before
			if stroke.is_gone():
				_erase(stroke)
				whole = true
			erased = true
	var vortex := _vortices.erase_at(at, _eraser_cursor.radius + CORE_SIZE)
	if vortex != null:
		_open_erasure()
		_erasure.vortices.append(vortex)
		erased = true
		whole = true
	if whole:
		_eraser_cursor.ripple(at)
	return erased


func _erase_shape(at: Vector2) -> bool:
	if _since_shape < SHAPE_PAUSE:
		return false
	var shape := _landscape.shape_at(at, _eraser_cursor.radius)
	if shape == null:
		return false
	_since_shape = 0.0
	_open_erasure()
	_erasure.shapes.append(shape)
	_erasure.shape_places.append(_landscape.remove(shape))
	_eraser_cursor.ripple(at)
	return true


func _erased_something() -> void:
	_send_gestures()
	_forget_oldest()
	_show_count()


func _open_erasure() -> void:
	if _erasure == null:
		_erasure = Erasure.new()
		_history.append(_erasure)


## El punto del lienzo en reposo que los remolinos han llevado hasta `pos`: se borra lo que se
## ve, no donde se pintó. Deshace sus giros en orden inverso al del shader.
func _undeformed(pos: Vector2) -> Vector2:
	for i in range(_fields.size() - 1, 0, -1):
		var field := _fields[i]
		var arm := pos - field.position
		var weight := ForceField.falloff(arm.length(), field.radius) * field.strength
		pos = field.position + arm.rotated(-field.twist * weight)
	return pos


func _erase(stroke: MusicalStroke) -> void:
	_open_erasure()
	var layer := _pool.by_id(stroke.layer_id)
	_erasure.strokes.append(stroke)
	_erasure.layers.append(layer)
	_erasure.places.append(_strokes.find(stroke))
	_erasure.turns.append(layer.strokes.find(stroke) if layer != null else 0)
	_strokes.erase(stroke)
	_silence(stroke)
	stroke.erase()


## Devuelve lo que borró una pasada a su sitio; los trazos, con la capa que tenían.
func _restore(erasure: Erasure) -> void:
	for i in range(erasure.shapes.size() - 1, -1, -1):
		_landscape.insert(erasure.shapes[i], erasure.shape_places[i])
	for vortex in erasure.vortices:
		_vortices.restore(vortex)
	for stroke: MusicalStroke in erasure.cuts:
		stroke.show_only(erasure.cuts[stroke])
	for i in range(erasure.strokes.size() - 1, -1, -1):
		var stroke := erasure.strokes[i]
		var layer := erasure.layers[i]
		_strokes.insert(erasure.places[i], stroke)
		stroke.restore(_dressed().palette, _dressed().ink)
		stroke.layer_id = -1
		if layer == null:
			continue
		if layer in _pool.layers:
			_audio.touch_layer(layer.id)
		elif not _pool.reopen(layer):
			continue
		elif not _audio.add_stroke(layer.id, layer.role, stroke.pan):
			_pool.layers.erase(layer)
			continue
		else:
			layer.pan = stroke.pan
		layer.strokes.insert(mini(erasure.turns[i], layer.strokes.size()), stroke)
		stroke.layer_id = layer.id
		_update_layer(layer, 0.0)
	_send_gestures()


## Los borrados hace mucho se liberan y dejan de poder recuperarse.
func _forget_oldest() -> void:
	var erasures := _history.filter(func(entry: Object) -> bool: return entry is Erasure)
	var kept := 0
	for erasure: Erasure in erasures:
		kept += erasure.strokes.size()
	while kept > MAX_ERASED and erasures.size() > 1:
		var oldest: Erasure = erasures.pop_front()
		_history.erase(oldest)
		for stroke in oldest.strokes:
			_history.erase(stroke)
			stroke.fade_out()
		for shape in oldest.shapes:
			_history.erase(shape)
			_landscape.forget(shape)
		for vortex in oldest.vortices:
			_history.erase(vortex)
		kept -= oldest.strokes.size()


## El contador es el de lo que se está creando: trazos, formas o remolinos.
func _show_count() -> void:
	if _mode == Mode.VORTEX:
		_toolbar.show_vortex_count(_vortices.count(), Vortices.MAX_VORTICES)
	elif _on_land:
		_toolbar.show_shape_count(_landscape.shapes.size(), Landscape.MAX_SHAPES)
	else:
		_toolbar.show_stroke_count(_strokes.size(), MAX_STROKES,
				_pool.layers.size(), LayerPool.MAX_LAYERS)
	_toolbar.show_can_undo(not _history.is_empty(),
			_has_music() or _has_land())


func _on_vortex_added(vortex: VortexField) -> void:
	_history.append(vortex)
	_show_count()


func _on_vortex_removed(vortex: VortexField) -> void:
	_history.erase(vortex)
	_show_count()


# --- Escenas ----------------------------------------------------------------------


func _load_scenes() -> void:
	var folder := scenes_folder if not scenes_folder.is_empty() else SceneLibrary.default_folder()
	var biomes := SceneLibrary.load_all(_audio, folder)
	for biome in biomes:
		for id in biome.scenes:
			_biomes[id] = biome
	_biomes[_scene].hear(_scene)
	SceneLibrary.recall(biomes, memory_path)
	_strip.setup(SceneLibrary.choices(biomes))
	if show_welcome:
		_welcome.setup(SceneLibrary.choices(biomes))


## Con el reloj parado la escena entra en el acto, así que lo primero que se pinte ya es suyo.
## La música, en cambio, espera a ese primer trazo o a Play. Al volver de la portada con un dibujo a medias,
## la escena entra en su compás, como desde la tira, pero el lienzo se viste ya.
func _on_welcome_chosen(biome: SceneLibrary.Biome) -> void:
	if _background.biome == null:
		_audio.set_scene(biome.next_scene())
		_show_biome(biome, _welcome.takeoff())
	elif biome != _dressed():
		_on_biome_chosen(biome)
		_dress(biome, _welcome.takeoff())


func _on_welcome_departed(biome: SceneLibrary.Biome) -> void:
	_toolbar.show_creature(biome)
	_toolbar.await_creature()
	_toolbar.visible = true
	_toolbar.modulate.a = 0.0
	create_tween().tween_property(_toolbar, "modulate:a", 1.0, 0.4)


## Vuelve al panorama. El dibujo se queda y la música sigue.
func _on_cover_chosen() -> void:
	_finish_drawing()
	_strip.fold()
	_toolbar.visible = false
	_welcome.open()


## Tocar el bioma que ya suena salta a otra de sus escenas o, si hay otro bioma en cola, lo
## retira. Tocar el que está en cola no hace nada. Con el lienzo vacío no suena nada: el bioma
## queda listo y en silencio.
func _on_biome_chosen(biome: SceneLibrary.Biome) -> void:
	var pending: int = _audio.get_pending_scene()
	if biome.scenes.has(pending):
		return
	var sounding := biome.scenes.has(_scene)
	var id := _scene if sounding and pending >= 0 else biome.next_scene()
	if pending >= 0 or id != _scene:
		if _strokes.is_empty() and _drawing == null:
			_hold_music()
		_audio.set_scene(id)


## El motor decide cuándo entra la escena; la imagen lo sigue.
func _update_scene(delta: float) -> void:
	var active: int = _audio.get_active_scene()
	var pending: int = _audio.get_pending_scene()
	if active != _scene:
		var before: SceneLibrary.Biome = _biomes[_scene]
		_scene = active
		_biomes[active].hear(active)
		SceneLibrary.remember(_biomes[active], active, memory_path)
		if _biomes[active] != before:
			_dress(_biomes[active], _strip.center_of(active) if _strip.is_open else _toolbar.scenes_button_center())
	var beat: float = _audio.get_clock_beat()
	var phase := fposmod(beat, 1.0) if _playing else -1.0
	_strip.update(delta, beat, _playing, active, pending)
	_toolbar.animate(delta, phase)
	_welcome.update(delta, _toolbar.scenes_button_center())


## El bioma del que van vestidos el lienzo y los trazos.
func _dressed() -> SceneLibrary.Biome:
	return _background.biome if _background.biome != null else _biomes[_scene]


## El lienzo cambia de bioma: el fondo entra desde `origin` y los trazos, que siguen vivos, toman los colores
## nuevos en una ola que sale de ahí.
func _dress(biome: SceneLibrary.Biome, origin: Vector2) -> void:
	_toolbar.show_creature(biome)
	if _background.biome != biome:
		_show_biome(biome, origin)
	var width := get_viewport_rect().size.x
	for stroke in _strokes:
		stroke.recolor(biome.palette, biome.ink, WAVE_TIME * stroke.center().distance_to(origin) / width)
	if _drawing != null:
		_drawing.recolor(biome.palette, biome.ink, 0.0)


func _show_biome(biome: SceneLibrary.Biome, origin: Vector2, at_once := false) -> void:
	_background.show_biome(biome, origin, at_once)
	_toolbar.show_palette(biome.palette, biome.ink)
	_paints.show_palette(biome.palette, biome.ink)
	_picker.show_paper(biome.paper, _background.tint, biome)


## Otro fondo para el mismo bioma: la música no se entera.
func _change_paper(id: int, tint: int, origin: Vector2) -> void:
	_background.show_paper(id, tint, origin)
	_picker.show_paper(id, tint, _background.biome)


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


func _update_visuals(delta: float) -> void:
	var beat: float = _audio.get_clock_beat()
	var pulse := exp(-PULSE_DECAY * fposmod(beat, 1.0)) if _playing else 0.0
	stroke_material.set_shader_parameter("beat_pulse", pulse)
	_toolbar.show_pulse(pulse)
	_background.update(delta, pulse)
	stroke_material.set_shader_parameter("matter", _background.matter())
	for paint in [dry_material, water_material]:
		paint.set_shader_parameter("swell", 0.5 - 0.5 * cos(TAU * fposmod(beat / SWELL_BEATS, 1.0)))
		paint.set_shader_parameter("softness", _background.matter().x)
	_show_skin()
	var pending: int = _audio.get_pending_scene()
	_toolbar.show_queued_scene(_biomes[pending].body if pending >= 0 else Color.TRANSPARENT, pulse)
	_upload_fields()

	_halo.position = _manual_field.position + _manual_field.drag
	_halo.modulate.a = _manual_field.strength
	_halo.visible = _manual_field.strength > 0.0
	_halo_ink.position = _halo.position
	_halo_ink.modulate = Color(0.30, 0.22, 0.42, 0.45 * _manual_field.strength)
	_halo_ink.visible = _halo.visible


## La barra y sus paneles acompañan al fondo: papel de día, papel oscuro de noche.
func _show_skin() -> void:
	var night := _background.darkness()
	_eraser_cursor.night = night
	var land := Papers.at(maxi(_background.paper, 0)).land
	_toolbar.show_night(night, land)
	_paints.show_land(_on_land, land)
	if _strip.night != night or _picker.night != night or _paints.night != night:
		_strip.night = night
		_picker.night = night
		_paints.night = night
		_hint.show_night(night)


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
	for paint in [stroke_material, dry_material, water_material]:
		paint.set_shader_parameter("field_shape", shapes)
		paint.set_shader_parameter("field_drag", drags)
		paint.set_shader_parameter("field_twist", twists)
