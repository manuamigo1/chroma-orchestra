extends Node2D
## Lienzo: muchos trazos que se deforman con el lápiz y a los que se les pintan matices encima, en papel o de noche.
## Los cercanos de la misma herramienta comparten una de las 12 capas de audio (layer_pool.gd). Debajo va el
## paisaje (landscape.gd), que se pinta con las mismas manos pero no suena.

const StylusInput := preload("res://scripts/stylus_input.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const Mirror := preload("res://scripts/mirror.gd")
const MirrorGuides := preload("res://scripts/mirror_guides.gd")
const AudioLayer := preload("res://scripts/audio_layer.gd")
const LayerPool := preload("res://scripts/layer_pool.gd")
const RoleSound := preload("res://scripts/role_sound.gd")
const ForceField := preload("res://scripts/force_field.gd")
const FieldGroup := preload("res://scripts/field_group.gd")
const ManualForceField := preload("res://scripts/manual_force_field.gd")
const Shades := preload("res://scripts/shades.gd")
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
const BalanceSheet := preload("res://ui/balance_sheet.gd")
const Brushes := preload("res://scripts/brushes.gd")
const Hint := preload("res://ui/hint.gd")
const Mode := Toolbar.Mode

const MAX_STROKES := 128
const MAX_RIBBONS := 256 # Contando las copias de los simétricos: 32 trazos a 8x. Largos y a fondo, más no caben en un fotograma
const JOIN_DISTANCE := 0.24 # Del ancho de pantalla: más cerca, comparten capa
const MAX_ERASED := 128 # Trazos y formas borrados que se guardan para Deshacer
const TAP_DISTANCE := 8.0 # px: con la goma, menos es un toque suelto
const SHADE_STEP := 8.0 # px entre dos toques de un pincel de matices
const SHADE_EASE := 0.4 # Por muestra: la presión no da saltos dentro de una pasada
const SHAPE_PAUSE := 48.0 # px que avanza la goma entre dos formas del paisaje: se solapan mucho
const SWELL_BEATS := 2.0 # Lo que tarda la tinta en respirar una vez
const PULSE_DECAY := 4.0 # Por beat
const EXPORT_RUNNING := 1 # AudioBridge.get_export_state()
const EXPORT_DONE := 2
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

	func has_music() -> bool:
		return not strokes.is_empty() or not cuts.is_empty()


## Una pasada de un matiz, puesto o quitado: cómo estaba antes cada trazo que toca (MusicalStroke.shades).
class Shading:
	var before := {}

@export var stroke_material: ShaderMaterial ## De noche
@export var dry_material: ShaderMaterial ## En papel: todos menos la acuarela
@export var water_material: ShaderMaterial
@export var shade_materials: Array[ShaderMaterial] ## En el orden de StrokeShades.Paint
## Carpeta de escenas importadas; vacía, la de los documentos del usuario.
@export var scenes_folder := ""
@export var show_welcome := true
## Dónde se guarda la última escena de cada bioma.
@export var memory_path := "user://biomas.cfg"

var _strokes: Array[MusicalStroke] = [] # Terminados, del más antiguo al más reciente
var _drawing: MusicalStroke
# Lo que puede revertir Deshacer: trazos, formas, y pasadas de la goma y de los matices. Un trazo borrado
# conserva su sitio, porque la pasada que lo recupera está siempre después.
var _history := []
var _brush := Brushes.CHARCOAL
var _pigments: Array[int] = Brushes.HOME_PIGMENT.duplicate() # El que recuerda cada herramienta
var _on_land := false # Se pinta el paisaje y no la música
var _tool := LandShape.Tool.BLOT
var _land_pigments: Array[int] = LandShape.NATURAL_COLOR.duplicate() # El que recuerda cada una
var _on_shades := false # Se pintan matices sobre los trazos que ya hay
var _shade := Shades.WATER
var _fold := 1 # Copias de cada trazo nuevo (mirror.gd)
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
var _shading: Shading # El contacto en curso pone un matiz
var _lifting := false # o lo quita
var _shade_pos := Vector2.ZERO
var _shade_pressure := 0.0
var _erasing := false # El contacto en curso borra
var _erasing_land := false # y es el paisaje
var _erasure: Erasure # Lo que lleva borrado
var _eraser_pos := Vector2.ZERO
var _eraser_path := 0.0
var _since_shape := INF # px desde la última forma borrada
var _was_down := false

var _manual_field := ManualForceField.new()
var _fields: Array[ForceField] = [_manual_field]
var _field_groups: Array[FieldGroup] = [FieldGroup.new()] # Uno por simetría en uso; el primero, sin copias
var _brushes: Array[ShaderMaterial] = [] # Todo lo que pinta trazos
var _pool := LayerPool.new()
var _sent_shapes := {} # layer_id -> lo último que conoce el motor (AudioLayer.shape)
var _sent_masks := {} # Y de su máscara; las que faltan están enteras
var _exporting := "" # El archivo que se está guardando
var _choosing := false # Con el diálogo de guardar abierto
## Pregunta dónde guardar: (nombre sugerido, qué hacer con la ruta; vacía si no se elige). Los tests la sustituyen.
var choose_file: Callable = _open_save_dialog
var _save_folder := OS.get_system_dir(OS.SYSTEM_DIR_MUSIC) # La última que se eligió
var _biomes := {} # id de cada escena en el puente -> SceneLibrary.Biome
var _scene := 0 # La que suena
var _section := 0 # Y su sección: 0 = A, 1 = B

# Sin tipo concreto, para que los tests puedan sustituir el puente.
@onready var _audio: Node = $AudioBridge
@onready var _stylus: StylusInput = $StylusInput
@onready var _eraser_cursor: EraserCursor = $EraserCursor
@onready var _guides: MirrorGuides = $MirrorGuides
@onready var _background: CanvasBackground = $Background
@onready var _landscape: Landscape = _background.landscape
@onready var _halo: Sprite2D = $Halo
@onready var _halo_ink: Sprite2D = $HaloInk
@onready var _toolbar: Toolbar = %Toolbar
@onready var _strip: SceneStrip = %SceneStrip
@onready var _picker: PaperPicker = %PaperPicker
@onready var _paints: PaintBox = %PaintBox
@onready var _balance: BalanceSheet = %BalanceSheet
@onready var _welcome: Welcome = %Welcome
@onready var _hint: Hint = %Hint


func _ready() -> void:
	$NightSheet.add_child(_background.night_sheet)
	_brushes.assign([stroke_material, dry_material, water_material] + shade_materials)
	for paint in _brushes:
		Papers.dress_noise(paint)
	_stylus.sampled.connect(_on_stylus_sampled)
	_toolbar.brush_selected.connect(_on_brush_selected)
	_toolbar.pigment_pressed.connect(func() -> void:
			_open_only(_paints))
	_paints.toggled.connect(_toolbar.show_paints_open)
	_paints.pigment_chosen.connect(_on_pigment_chosen)
	_toolbar.mode_pressed.connect(func() -> void:
			_set_mode(Mode.DEFORM if _mode == Mode.PAINT else Mode.PAINT))
	_toolbar.shades_pressed.connect(func() -> void: _set_shades(not _on_shades))
	_toolbar.shade_selected.connect(func(kind: int) -> void:
			_shade = kind
			_toolbar.show_shades(true, _shade)
			_back_to_paint())
	_toolbar.erase_pressed.connect(func() -> void:
			_set_mode(Mode.PAINT if _mode == Mode.ERASE else Mode.ERASE))
	_toolbar.undo_pressed.connect(undo)
	_toolbar.clear_pressed.connect(wipe)
	_toolbar.play_pressed.connect(toggle_playing)
	_toolbar.touch_start_toggled.connect(func(on: bool) -> void: _sound_on_touch = on)
	_toolbar.scenes_pressed.connect(func() -> void:
			_open_only(_strip))
	_toolbar.paper_pressed.connect(func() -> void:
			_open_only(_picker))
	_toolbar.balance_pressed.connect(func() -> void: _open_only(_balance))
	_balance.toggled.connect(_toolbar.show_balance_open)
	_balance.level_changed.connect(_audio.set_instrument_level)
	_balance.save_pressed.connect(_ask_where_to_save)
	_toolbar.mirror_pressed.connect(_next_mirror)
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
		layer.volume = _balance.levels[layer.role]
		layer.show_level(delta, levels[layer.id], _playing)
	_update_scene(delta)
	var erasing := _active_mode() == Mode.ERASE
	_eraser_cursor.wet = _on_shades and not erasing
	_eraser_cursor.update(delta, (erasing or _on_shades and _active_mode() == Mode.PAINT) and not _welcome.is_waiting()
			and (pen.is_down or _stylus.can_hover), _stylus.hover_pos, _erasing or _shading != null)
	_guides.update(delta, _fold > 1 and _active_mode() == Mode.PAINT and not _on_shades and not _welcome.is_waiting(),
			_background.darkness())
	_update_balance(delta)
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


## Solo un panel abierto a la vez; con null, ninguno.
func _open_only(panel: Control) -> void:
	for other: Control in [_strip, _picker, _paints, _balance]:
		if other != panel:
			other.fold()
	if panel != null:
		panel.toggle()


# --- Equilibrio y exportación ----------------------------------------------------


func _update_balance(delta: float) -> void:
	var playing := PackedFloat32Array([-1.0, -1.0, -1.0, -1.0, -1.0])
	for layer in _pool.layers:
		playing[layer.role] = maxf(playing[layer.role], layer.activity() if _playing else 0.0)
	var busy := not _exporting.is_empty()
	var progress: float = _audio.get_export_progress() if busy else -1.0
	_balance.show_playing(playing)
	_balance.show_saving(_can_save(), progress)
	_balance.update(delta, _toolbar.balance_button_center().x)
	_toolbar.show_saving(progress)
	_hint.ceiling = _balance.top()
	# Lo cuenta cuando se puede leer: con el lápiz apoyado no salen avisos.
	if busy and _audio.get_export_state() != EXPORT_RUNNING and not _stylus.current.is_down and _toolbar.is_visible_in_tree():
		_toolbar.announce_saved(_exporting if _audio.get_export_state() == EXPORT_DONE else "")
		_exporting = ""


## Hace falta algo que se oiga: al menos una capa que no esté callada del todo.
func _can_save() -> bool:
	return _exporting.is_empty() and not _choosing and _pool.layers.any(func(layer: AudioLayer) -> bool: return _balance.levels[layer.role] > 0.0)


func _ask_where_to_save() -> void:
	if not _can_save():
		return
	_choosing = true
	choose_file.call("chroma_%s_%s.wav" % [_file_word(_dressed().title), Time.get_date_string_from_system()], _save_to)


## La foto del lienzo se hace aquí, al aceptar.
func _save_to(path: String) -> void:
	_choosing = false
	if path.is_empty() or not _can_save(): # Se ha cancelado
		return
	if path.get_extension().to_lower() != "wav":
		path += ".wav"
	_save_folder = path.get_base_dir()
	if _audio.start_export(path):
		_exporting = path.get_file()
	else:
		_toolbar.announce_saved("")


func _open_save_dialog(suggested: String, done: Callable) -> void:
	var asked := ERR_UNAVAILABLE
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		asked = DisplayServer.file_dialog_show("Guardar tu música", _save_folder, suggested, false, DisplayServer.FILE_DIALOG_MODE_SAVE_FILE,
				PackedStringArray(["*.wav;Música WAV;audio/wav"]), func(ok: bool, paths: PackedStringArray, _filter: int) -> void:
					done.call(paths[0] if ok and not paths.is_empty() else ""))
	if asked != OK: # Sin diálogo del sistema, a la carpeta de música
		done.call(_save_folder.path_join(suggested))


## Un título como parte de un nombre de archivo: «Clásica» es «clasica».
static func _file_word(title: String) -> String:
	var word := ""
	for letter in title.to_lower():
		var plain := "áéíóúüñ".find(letter)
		letter = "aeiouun"[plain] if plain >= 0 else letter
		word += letter if letter in "abcdefghijklmnopqrstuvwxyz0123456789-" else "_"
	while word.contains("__"):
		word = word.replace("__", "_")
	word = word.trim_prefix("_").trim_suffix("_")
	return word if not word.is_empty() else "musica"


# --- Entrada -----------------------------------------------------------------


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_echo():
		return
	if event.keycode == KEY_SPACE:
		_space_held = event.pressed
		_mode_changed()
	elif event.keycode == KEY_Z and event.pressed and event.is_command_or_control_pressed():
		undo()
	elif event.keycode == KEY_M and event.pressed:
		_next_mirror()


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


## Elegir herramienta, color o matiz con la goma activa es querer volver a pintar.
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
	if _mode == Mode.ERASE:
		_set_mode(Mode.PAINT)


## Pasa de la música al paisaje mudo, o al revés.
func _set_land(on: bool) -> void:
	_finish_drawing()
	_on_land = on
	_on_shades = false
	_paints.fold()
	_toolbar.show_shades(false, _shade)
	_toolbar.show_land(on)
	_show_brush()
	_set_mode(Mode.PAINT)


## Pasa a pintar matices sobre los trazos, o vuelve a pintar trazos.
func _set_shades(on: bool) -> void:
	_finish_drawing()
	_on_shades = on
	_on_land = false
	_paints.fold()
	_toolbar.show_land(false)
	_toolbar.show_shades(on, _shade)
	_show_brush()
	_set_mode(Mode.PAINT)


## Al pasar a Deformar con el lápiz apoyado, el trazo (o el matiz) se queda como está
## y el mismo contacto empieza a deformar. A la inversa hay que volver a apoyar.
func _mode_changed() -> void:
	if _active_mode() == _shown_mode:
		return
	_shown_mode = _active_mode()
	_finish_drawing()
	_shading = null
	_stop_erasing()
	_toolbar.show_mode(_shown_mode)


func _on_stylus_sampled(sample: StylusInput.Sample) -> void:
	var began := sample.is_down and not _was_down
	_was_down = sample.is_down
	if began:
		_open_only(null)
	if sample.eraser and _shown_mode != Mode.ERASE:
		# Se ha sabido con el lápiz ya apoyado: lo que empezó no era un trazo.
		began = sample.is_down
		if _drawing != null:
			_discard(_drawing)
			_drawing = null
		_landscape.cancel()
		_revert_shading()
		_mode_changed()
		_show_count()
	if _erasing:
		if sample.is_down:
			_eraser_cursor.press(sample.pressure)
			_erase_to(sample.pos)
		else:
			_stop_erasing()
	elif _shading != null:
		if sample.is_down:
			_shade_to(sample.pos, sample.pressure)
		else:
			_stop_shading()
	elif began and _on_shades and _active_mode() in [Mode.PAINT, Mode.ERASE]:
		_shading = Shading.new()
		_lifting = _active_mode() == Mode.ERASE
		_shade_pos = sample.pos
		_shade_pressure = sample.pressure
		_shade_to(sample.pos, sample.pressure)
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
	elif _landscape.sketch != null:
		if sample.is_down:
			_landscape.extend_to(sample.pos, sample.pressure)
		else:
			_finish_drawing()
	elif _drawing == null:
		if began and _active_mode() == Mode.PAINT:
			if _on_land:
				if not _landscape.begin(_tool, _land_pigments[_tool], sample.pos, sample.pressure,
						Mirror.copies(_fold, get_viewport_rect().get_center())):
					_toolbar.flash_count()
			else:
				_begin_drawing(sample)
	elif sample.is_down:
		_drawing.extend_to(sample.pos, sample.pressure)
	else:
		_finish_drawing()


# --- Trazos --------------------------------------------------------------------


func toggle_playing() -> void:
	_waiting = false
	_set_playing(not _playing)


func _set_playing(playing: bool) -> void:
	_playing = playing
	_audio.set_playing(playing)
	_toolbar.show_playing(playing, _waiting)


## La simetría siguiente, para lo próximo que se pinte: 2x, 4x, 6x, 8x y ninguna.
func _next_mirror() -> void:
	_fold = Mirror.FOLDS[(Mirror.FOLDS.find(_fold) + 1) % Mirror.FOLDS.size()]
	_guides.show_fold(_fold)
	_toolbar.show_mirror(_fold)
	_toolbar.announce_mirror(_fold)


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
	_shading = null
	if _drawing != null:
		_discard(_drawing)
		_drawing = null
	elif _landscape.sketch != null:
		_landscape.cancel()
	elif not _history.is_empty():
		var last: Object = _history.back()
		if last is Erasure:
			_history.pop_back()
			_restore(last)
		elif last is Shading:
			_history.pop_back()
			_unshade(last)
		elif last is LandShape:
			_history.pop_back()
			_landscape.remove(last)
			_landscape.forget(last)
		else:
			_strokes.erase(last)
			_discard(last)
	_show_count()


## La papelera: deja limpia la capa en la que se está o, si ya lo está, la otra. Es una pasada de goma que se lo lleva
## todo, así que Deshacer lo devuelve de una vez.
func wipe() -> void:
	_erasing = false
	_shading = null
	_finish_drawing()
	var land := _land_to_clear()
	_erasure = null
	if land:
		for shape: LandShape in _landscape.shapes.duplicate():
			_open_erasure()
			_erasure.shapes.append(shape)
			_erasure.shape_places.append(_landscape.remove(shape))
	else:
		for stroke: MusicalStroke in _strokes.duplicate():
			_erase(stroke)
	if _erasure == null: # Ya no había nada
		return
	_erasure = null
	_erased_something()
	_toolbar.announce_cleared(land, _has_music() if land else _has_land())


## La capa en la que se está, salvo que esté vacía.
func _land_to_clear() -> bool:
	return not _on_land if (not _has_land() if _on_land else not _has_music()) else _on_land


## Como wipe(), pero lo suelta todo para siempre, con su historial y lo que se esté dibujando. No tiene botón: lo usan
## los tests para empezar de cero.
func clear() -> void:
	_erasing = false
	_shading = null
	var land := _land_to_clear()
	if land:
		_clear_land()
	else:
		_clear_music()
	_toolbar.announce_cleared(land, _has_music() if land else _has_land())
	_show_count()


func _has_music() -> bool:
	return not _strokes.is_empty() or _drawing != null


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
	_strokes.clear()
	_field_groups.resize(1)
	_pool.layers.clear()
	_sent_shapes.clear()
	_sent_masks.clear()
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
	if _strokes.size() >= MAX_STROKES or _ribbons() + _fold > MAX_RIBBONS:
		_toolbar.flash_count()
		return
	_drawing = MusicalStroke.new()
	_drawing.setup(_brushes, CanvasBackground.LIGHT_LAYER, CanvasBackground.INK_LAYER)
	$Strokes.add_child(_drawing)
	_drawing.set_brush(_brush, _pigments[_brush], _dressed().palette, _dressed().ink)
	_drawing.set_mirror(_fold, get_viewport_rect().get_center())
	_drawing.set_fields(_field_group(_fold, get_viewport_rect().get_center()).span())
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


## Los campos que siente un trazo con esas copias.
func _field_group(fold: int, center: Vector2) -> FieldGroup:
	if fold < 2:
		return _field_groups[0]
	var last := _field_groups[-1]
	var same: FieldGroup = null
	for group in _field_groups:
		if group.fold == fold:
			same = group
			if group.center == center:
				return group
	var first := last.first + last.fold
	if first + fold > ForceField.MAX_FIELDS: # Solo tras cambiar varias veces el tamaño de la ventana sin limpiar
		return same if same != null else _field_groups[0]
	_field_groups.append(FieldGroup.new(fold, center, first))
	_field_groups[-1].follow(_manual_field)
	return _field_groups[-1]


## Las cintas que hay a la vista: cada trazo cuenta con sus copias.
func _ribbons() -> int:
	var count := 0
	for stroke in _strokes:
		count += stroke.copies.size()
	return count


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


## De los trazos se va el trozo que toca, con sus matices; un trazo entero, solo cuando no queda nada de él.
func _erase_music(at: Vector2) -> bool:
	var erased := false
	var whole := false
	for stroke: MusicalStroke in _strokes.duplicate():
		var before := stroke.gone
		if stroke.cut(at, _eraser_cursor.radius, not _background.is_night()):
			_open_erasure()
			if not _erasure.cuts.has(stroke):
				_erasure.cuts[stroke] = before
			if stroke.is_gone():
				_erase(stroke)
				whole = true
			erased = true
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
	for stroke: MusicalStroke in erasure.cuts:
		stroke.show_only(erasure.cuts[stroke])
	var reopened: Array[AudioLayer] = []
	var woken: Array[AudioLayer] = [] # Un aviso por capa, no por trazo: en la cola del audio caben 64
	for i in range(erasure.strokes.size() - 1, -1, -1):
		var stroke := erasure.strokes[i]
		var layer := erasure.layers[i]
		_strokes.insert(erasure.places[i], stroke)
		stroke.restore(_dressed().palette, _dressed().ink)
		stroke.layer_id = -1
		if layer == null:
			continue
		if layer in _pool.layers:
			if layer not in woken:
				_audio.touch_layer(layer.id)
				woken.append(layer)
		elif not _pool.reopen(layer):
			continue
		elif not _audio.add_stroke(layer.id, layer.role, stroke.pan):
			_pool.layers.erase(layer)
			continue
		else:
			reopened.append(layer)
			woken.append(layer)
		layer.strokes.insert(mini(erasure.turns[i], layer.strokes.size()), stroke)
		stroke.layer_id = layer.id
	for layer in reopened: # Ya con todos los suyos: vuelven a su sitio, sin deslizarse hasta él
		layer.place()
	for layer in woken:
		_update_layer(layer, 0.0)
	_send_gestures()


## Los borrados hace mucho se liberan y dejan de poder recuperarse.
func _forget_oldest() -> void:
	var erasures := _history.filter(func(entry: Object) -> bool: return entry is Erasure)
	var kept := 0
	for erasure: Erasure in erasures:
		kept += erasure.strokes.size() + erasure.shapes.size()
	while kept > MAX_ERASED and erasures.size() > 1:
		var oldest: Erasure = erasures.pop_front()
		_history.erase(oldest)
		for stroke in oldest.strokes:
			_history.erase(stroke)
			stroke.fade_out()
		for shape in oldest.shapes:
			_history.erase(shape)
			_landscape.forget(shape)
		_forget_shading(oldest.strokes)
		kept -= oldest.strokes.size() + oldest.shapes.size()


## El contador es el de lo que se está creando: trazos o formas.
func _show_count() -> void:
	if _on_land:
		_toolbar.show_shape_count(_landscape.shapes.size(), Landscape.MAX_SHAPES)
	else:
		_toolbar.show_stroke_count(_strokes.size(), MAX_STROKES,
				_pool.layers.size(), LayerPool.MAX_LAYERS)
	_toolbar.show_can_undo(not _history.is_empty(),
			_has_music() or _has_land())


# --- Matices ----------------------------------------------------------------------


## Pasa el pincel del matiz elegido, o la goma, por los trazos que haya entre dos muestras del lápiz. La goma solo
## quita el matiz que se lleva en la mano: el trazo y los demás se quedan.
func _shade_to(pos: Vector2, pressure: float) -> void:
	_shade_pressure = lerpf(_shade_pressure, pressure, SHADE_EASE)
	_eraser_cursor.press(_shade_pressure)
	var in_ink := not _background.is_night()
	var steps := maxi(ceili(_shade_pos.distance_to(pos) / SHADE_STEP), 1)
	for i in range(1, steps + 1):
		var at := _shade_pos.lerp(pos, float(i) / steps)
		for stroke in _strokes:
			var before := stroke.shades
			var changed := (stroke.lift_shade(_shade, at, _eraser_cursor.radius, in_ink) if _lifting
					else stroke.paint_shade(_shade, at, _eraser_cursor.radius, _shade_pressure, in_ink))
			if changed and not _shading.before.has(stroke):
				_shading.before[stroke] = before
	_shade_pos = pos
	if not _shading.before.is_empty() and not _history.has(_shading):
		_history.append(_shading)
		_show_count()


func _stop_shading() -> void:
	if _shading.before.is_empty():
		_toolbar.announce_missed(_shade, _lifting)
	_shading = null


## El lápiz se había apoyado del revés: lo que ha pintado no cuenta.
func _revert_shading() -> void:
	if _shading == null:
		return
	_history.erase(_shading)
	_unshade(_shading)
	_shading = null


func _unshade(shading: Shading) -> void:
	for stroke: MusicalStroke in shading.before:
		stroke.show_shades(shading.before[stroke])


## Estos trazos ya no volverán: tampoco sus matices.
func _forget_shading(strokes: Array[MusicalStroke]) -> void:
	for entry: Object in _history:
		if entry is Shading:
			for stroke in strokes:
				entry.before.erase(stroke)
	_history = _history.filter(func(entry: Object) -> bool: return not entry is Shading or not entry.before.is_empty())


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
	_open_only(null)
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
	var section: int = _audio.get_section()
	if active != _scene:
		var before: SceneLibrary.Biome = _biomes[_scene]
		_scene = active
		_biomes[active].hear(active)
		SceneLibrary.remember(_biomes[active], active, memory_path)
		if _biomes[active] != before:
			_dress(_biomes[active], _strip.center_of(active) if _strip.is_open else _toolbar.scenes_button_center())
	elif section != _section: # La pieza gira: lo dicen la luz del fondo y un saltito
		_toolbar.cheer()
		_strip.cheer()
	_section = section
	_background.section = section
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
	_balance.show_palette(biome.palette, biome.ink)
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
	_audio.set_layer_sends(layer.id, modulation.sends.x, modulation.sends.y, modulation.sends.z)
	_audio.set_layer_pan(layer.id, layer.pan, layer.spread)


func _update_visuals(delta: float) -> void:
	var beat: float = _audio.get_clock_beat()
	var pulse := exp(-PULSE_DECAY * fposmod(beat, 1.0)) if _playing else 0.0
	stroke_material.set_shader_parameter("beat_pulse", pulse)
	_toolbar.show_pulse(pulse)
	_background.update(delta, pulse)
	stroke_material.set_shader_parameter("matter", _background.matter())
	var turn := fposmod(beat / SWELL_BEATS, 1.0)
	for paint in _brushes:
		paint.set_shader_parameter("swell", 0.5 - 0.5 * cos(TAU * turn))
		paint.set_shader_parameter("turn", turn)
		paint.set_shader_parameter("beat", fposmod(beat, 1024.5)) # Un múltiplo del paso del Eco: no pierde precisión ni da saltos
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
	if _strip.night != night or _picker.night != night or _paints.night != night or _balance.night != night:
		_strip.night = night
		_picker.night = night
		_paints.night = night
		_balance.night = night
		_hint.show_night(night)


func _upload_fields() -> void:
	var shapes := PackedVector4Array()
	var drags := PackedVector2Array()
	shapes.resize(ForceField.MAX_FIELDS)
	drags.resize(ForceField.MAX_FIELDS)
	for group in _field_groups:
		group.follow(_manual_field)
		for k in group.fold:
			var at := group.positions[k]
			shapes[group.first + k] = Vector4(at.x, at.y, _manual_field.radius, _manual_field.strength)
			drags[group.first + k] = group.drags[k]
	for paint in _brushes:
		paint.set_shader_parameter("field_shape", shapes)
		paint.set_shader_parameter("field_drag", drags)
