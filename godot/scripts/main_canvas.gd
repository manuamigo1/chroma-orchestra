extends Node2D
## Lienzo: lleva el lápiz, la barra y la música hasta la obra (painting.gd), que es quien tiene los trazos y el paisaje.
## Aquí se decide qué hace cada contacto, qué escena suena y qué enseña la interfaz.

const StylusInput := preload("res://scripts/stylus_input.gd")
const Painting := preload("res://scripts/painting.gd")
const Tape := preload("res://scripts/tape.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const Mirror := preload("res://scripts/mirror.gd")
const MirrorGuides := preload("res://scripts/mirror_guides.gd")
const AudioLayer := preload("res://scripts/audio_layer.gd")
const Shades := preload("res://scripts/shades.gd")
const Toolbar := preload("res://ui/toolbar.gd")
const SceneStrip := preload("res://ui/scene_strip.gd")
const Welcome := preload("res://ui/welcome.gd")
const Notebook := preload("res://ui/notebook.gd")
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
const Replay := preload("res://scripts/replay.gd")
const TimelineStrip := preload("res://ui/timeline_strip.gd")
const Work := preload("res://scripts/work.gd")
const WorkFile := preload("res://scripts/work_file.gd")
const WorkKeeper := preload("res://scripts/work_keeper.gd")
const Snapshot := preload("res://scripts/snapshot.gd")
const Tablet := preload("res://scripts/tablet.gd")
const Diagnostics := preload("res://scripts/diagnostics.gd")
const Mode := Toolbar.Mode

const SHADE_EASE := 0.4 # Por muestra: la presión no da saltos dentro de una pasada
const EXPORT_RUNNING := 1 # AudioBridge.get_export_state()
const EXPORT_DONE := 2
const TAP_TIME := 0.25 # s: en Deformar, un contacto más corto y quieto es un toque, que apaga o enciende el trazo
const TAP_DISTANCE := 8.0 # px de la ventana
const ADMIRE_TIME := 0.9 # s que se ve terminada una obra de la app antes de pintarse sola

## Un contacto que empieza en Deformar: si es corto y quieto, no era para empujar.
class Tap:
	var pos: Vector2 # En la ventana
	var _began := Time.get_ticks_msec()
	var _moved := false

	func _init(at: Vector2) -> void:
		pos = at

	func follow(at: Vector2) -> void:
		_moved = _moved or at.distance_to(pos) >= TAP_DISTANCE

	func is_done() -> bool:
		return not _moved and Time.get_ticks_msec() - _began < 1000.0 * TAP_TIME


## Carpeta de escenas importadas; vacía, la de los documentos del usuario.
@export var scenes_folder := ""
@export var show_welcome := true
## Dónde se guarda la última escena de cada bioma.
@export var memory_path := "user://biomas.cfg"
## Donde se guardan solas las obras; vacía, no se guardan ni hay cuaderno. Los tests ponen siempre la suya.
var works_folder := WorkKeeper.default_folder()

var tape := Tape.new() ## Lo que se ha hecho en este lienzo

var _brush := Brushes.CHARCOAL
var _pigments: Array[int] = Brushes.HOME_PIGMENT.duplicate() # El que recuerda cada herramienta
var _nibs: Array[Brushes.Nib] = [Brushes.Nib.NORMAL, Brushes.Nib.NORMAL, Brushes.Nib.NORMAL, Brushes.Nib.NORMAL] # Y su punta
var _touches: Array[Brushes.Touch] = [Brushes.Touch.LOOP, Brushes.Touch.LOOP, Brushes.Touch.LOOP, Brushes.Touch.LOOP] # Y su toque
var _on_land := false # Se pinta el paisaje y no la música
var _tool := LandShape.Tool.BLOT
var _land_pigments: Array[int] = LandShape.NATURAL_COLOR.duplicate() # El que recuerda cada una
var _graphite_nib := Brushes.Nib.NORMAL # La única herramienta muda con punta
var _on_shades := false # Se pintan matices sobre los trazos que ya hay
var _shade := Shades.WATER
var _fold := 1 # Copias de cada trazo nuevo (mirror.gd)
var _muted := false
var _playing := true
var _meter: Diagnostics # Solo existe mientras se ve
var _waiting := false # La música no ha empezado: espera a Play o al primer trazo
var _woken_by: MusicalStroke # El trazo en curso que la ha puesto en marcha
var _sound_on_touch := true

# El modo de la barra; mantener Espacio o el botón derecho deforma sea cual sea.
var _mode := Mode.PAINT
var _space_held := false
var _right_held := false
var _right_tip := false # El lápiz dibuja con su botón lateral apretado
var _tap: Tap # El contacto en curso, mientras pueda ser un toque
var _click: Tap # Lo mismo del botón derecho, si nada toca el lienzo
var _shown_mode := Mode.PAINT
var _shade_pressure := 0.0
var _bow_pressure := 0.0 # La última que conoce el arco en curso
var _was_down := false

var _exporting := "" # El archivo que se está guardando
var _choosing := false # Con el diálogo de guardar abierto
## Pregunta dónde guardar: (nombre sugerido, qué hacer con la ruta; vacía si no se elige). Los tests la sustituyen.
var choose_file: Callable = _open_save_dialog
# La última que se eligió para cada cosa.
var _save_folders := {"wav": OS.get_system_dir(OS.SYSTEM_DIR_MUSIC), "mp4": OS.get_system_dir(OS.SYSTEM_DIR_MOVIES)}
var _filming := "" # El vídeo que se está guardando
var _biomes := {} # id de cada escena en el puente -> SceneLibrary.Biome
var _scene := 0 # La que suena
var _section := 0 # Y su sección: 0 = A, 1 = B
var _keeper := WorkKeeper.new()
var _admiring := -1.0 # Lo que falta para que se pinte sola la obra de la app que se acaba de abrir; -1 si no toca
var _cued := PackedInt32Array() # Los papeles que en esta escena solo tocan en sus tramos
var _opening_scene := false # El motor aún no ha dicho que ya está en la escena de la obra que se ha abierto

# Sin tipo concreto, para que los tests puedan sustituir el puente.
@onready var _audio: Node = $AudioBridge
@onready var _stylus: StylusInput = $StylusInput
@onready var _eraser_cursor: EraserCursor = $EraserCursor
@onready var _guides: MirrorGuides = $MirrorGuides
@onready var _painting: Painting = $Painting
@onready var _background: CanvasBackground = _painting.background
@onready var _toolbar: Toolbar = %Toolbar
@onready var _strip: SceneStrip = %SceneStrip
@onready var _picker: PaperPicker = %PaperPicker
@onready var _paints: PaintBox = %PaintBox
@onready var _balance: BalanceSheet = %BalanceSheet
@onready var _welcome: Welcome = %Welcome
@onready var _notebook: Notebook = %Notebook
@onready var _hint: Hint = %Hint
@onready var _replay: Replay = $Replay
@onready var _timeline: TimelineStrip = %TimelineStrip


func _enter_tree() -> void: # Antes de que la barra y la obra midan la ventana
	if Tablet.is_here():
		Tablet.enlarge(get_window())


func _ready() -> void:
	_painting.audio = _audio
	_painting.tape = tape
	tape.seed_value = _audio.get_variation_seed()
	_painting.changed.connect(_show_count)
	_painting.erased_whole.connect(_eraser_cursor.ripple)
	_painting.discarded.connect(func(stroke: MusicalStroke) -> void:
			if stroke == _woken_by: # Era un roce, no el primer trazo
				_hold_music())
	_stylus.sampled.connect(_on_stylus_sampled)
	_toolbar.brush_selected.connect(_on_brush_selected)
	_toolbar.pigment_pressed.connect(func() -> void:
			_open_only(_paints))
	_paints.toggled.connect(_toolbar.show_paints_open)
	_paints.pigment_chosen.connect(_on_pigment_chosen)
	_paints.nib_chosen.connect(_on_nib_chosen)
	_paints.touch_chosen.connect(_on_touch_chosen)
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
	_toolbar.redo_pressed.connect(redo)
	_toolbar.clear_pressed.connect(wipe)
	_toolbar.play_pressed.connect(toggle_playing)
	_toolbar.replay_pressed.connect(_open_replay)
	_timeline.closed.connect(_close_replay)
	_timeline.play_pressed.connect(_replay.toggle_playing)
	_timeline.sound_pressed.connect(_toggle_sound)
	_timeline.film_pressed.connect(_ask_where_to_film)
	_timeline.drag_began.connect(_replay.begin_drag)
	_timeline.dragged.connect(_replay.drag_to)
	_timeline.drag_ended.connect(_replay.end_drag)
	_timeline.announced.connect(_hint.tell.bind(_timeline))
	_replay.film.ended.connect(_on_film_ended)
	_toolbar.touch_start_toggled.connect(func(on: bool) -> void: _sound_on_touch = on)
	_toolbar.scenes_pressed.connect(func() -> void:
			_open_only(_strip))
	_toolbar.paper_pressed.connect(func() -> void:
			_open_only(_picker))
	_toolbar.balance_pressed.connect(func() -> void: _open_only(_balance))
	_balance.toggled.connect(_toolbar.show_balance_open)
	_balance.level_changed.connect(func(role: int, level: float) -> void:
			_audio.set_instrument_level(role, level)
			tape.set_level(role, level))
	_balance.save_pressed.connect(_ask_where_to_save)
	_toolbar.mirror_pressed.connect(_next_mirror)
	_toolbar.land_pressed.connect(func() -> void: _set_land(not _on_land))
	_toolbar.tool_selected.connect(func(tool: int) -> void:
			_tool = tool as LandShape.Tool
			_show_brush()
			_show_count()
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
	_welcome.book_pressed.connect(_open_notebook)
	_notebook.changed.connect(func() -> void: _welcome.show_book(_notebook.has_works(), _notebook.front()))
	_notebook.work_chosen.connect(_on_work_chosen)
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
	_keeper.folder = works_folder
	_keeper.capture = func() -> WorkFile: return Work.capture(_painting, tape, _audio, _biomes, _scene, _balance.levels)
	_keeper.setup(_painting, tape)
	add_child(_keeper)
	_keeper.saved.connect(func(path: String, ok: bool) -> void:
			if ok and _welcome.is_waiting():
				_notebook.renew(path))
	if show_welcome:
		_notebook.look_in(works_folder, _biomes)
	_toolbar.meter_asked.connect(toggle_meter)
	if Tablet.wants_diagnostics():
		toggle_meter()


## Pone o quita el medidor (diagnostics.gd). Quitado, no existe: no mide ni cuesta nada.
func toggle_meter() -> void:
	if _meter != null:
		if _meter.is_busy():
			return
		_meter.close()
		_meter = null
		return
	_meter = Diagnostics.new()
	_meter.setup(_painting, _audio, _stylus, func() -> bool: return not _welcome.is_waiting() and not _replay.is_open, func() -> void:
			if not _playing:
				toggle_playing())
	add_child(_meter)


func _process(delta: float) -> void:
	_replay.update(delta)
	if _replay.is_open:
		_show_replay(delta)
		return
	_mode_changed() # El lápiz puede haberse dado la vuelta sin llegar a tocar
	var pen := _stylus.current
	_painting.playing = _playing
	_painting.levels = _balance.levels
	if _painting.drawing != null and _painting.drawing.is_bowed and pen.is_down and pen.pressure != _bow_pressure: # Con el ratón cambia sin avisar
		_bow_pressure = pen.pressure
		_painting.extend_to(_painting.from_window(pen.pos), pen.pressure)
	_painting.push(pen.is_down and is_deforming(), _painting.from_window(pen.pos), pen.pressure, pen.velocity.length() / _painting.zoom)
	_painting.advance(delta)
	_update_scene(delta)
	var erasing := _active_mode() == Mode.ERASE
	_eraser_cursor.wet = _on_shades and not erasing
	_eraser_cursor.update(delta, (erasing or _on_shades and _active_mode() == Mode.PAINT) and not _welcome.is_waiting()
			and (pen.is_down or _stylus.can_hover), _painting.from_window(_stylus.hover_pos), _painting.erasing or _painting.shading != null)
	_guides.canvas = _painting.canvas
	_guides.view = _painting.view
	_guides.update(delta, _fold > 1 and _active_mode() == Mode.PAINT and not _on_shades and not _welcome.is_waiting(),
			_background.darkness())
	_update_balance(delta)
	_toolbar.show_can_replay(not tape.is_empty())
	_hint.update(delta, _toolbar, _stylus.can_hover and not pen.is_down)
	_picker.update(delta)
	_paints.update(delta, _toolbar.pigment_button_center().x)
	_update_visuals(delta)
	_keeper.update(delta, pen.is_down)
	_notebook.update(delta, _painting.is_appearing() and not pen.is_down)
	_admire(delta, pen.is_down)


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


# --- Volver a ver ---------------------------------------------------------------


## La obra se repite aparte. El lienzo, la cinta y el motor en vivo se quedan como están hasta que se cierre.
func _open_replay() -> void:
	_finish_drawing()
	if tape.is_empty():
		return
	_open_only(null)
	_space_held = false # Sus eventos de soltar ya no llegarán aquí
	_release_right()
	_toolbar.visible = false
	_guides.visible = false
	_eraser_cursor.visible = false
	_replay.open(_painting, tape, _audio)
	_timeline.open()
	_timeline.show_muted(_muted)


func _close_replay() -> void:
	_filming = ""
	_replay.close()
	_timeline.visible = false
	_toolbar.visible = true
	_hint.show_night(_background.darkness())


func _show_replay(delta: float) -> void:
	if _replay.is_ready:
		_timeline.show_piece(_replay.dabs, _replay.turns, _replay.duration)
	var background := _replay.painting.background
	_timeline.night = background.darkness()
	_timeline.biome = _replay.painting.dressed()
	_timeline.land = Papers.at(maxi(background.paper, 0)).land
	_timeline.show_playing(_replay.playing)
	_timeline.show_film(_audio.can_write_video(), _replay.is_ready and not _choosing, _replay.film.progress() if _replay.film.is_running else -1.0)
	_timeline.update(delta, _replay.time)
	_hint.show_night(_timeline.night)
	_hint.ceiling = INF
	_hint.update(delta, _timeline, _stylus.can_hover and not _replay.is_dragging())
	# Lo que estuviera abierto termina de plegarse.
	_strip.update(delta, _audio.get_clock_beat(), false, _scene, _audio.get_pending_scene())
	_picker.update(delta)
	_paints.update(delta, _toolbar.pigment_button_center().x)
	_balance.update(delta, _toolbar.balance_button_center().x)


func _ask_where_to_film() -> void:
	if _choosing or _replay.film.is_running or not _replay.is_ready:
		return
	_choosing = true
	choose_file.call("chroma_%s_%s.mp4" % [_file_word(_painting.dressed().title), Time.get_date_string_from_system()], _film_to)


func _film_to(path: String) -> void:
	_choosing = false
	if path.is_empty() or not _replay.is_open: # Se ha cancelado, o se ha vuelto al lienzo
		return
	path = _with_extension(path, "mp4")
	if _replay.save_film(path):
		_filming = path.get_file()
	else:
		_timeline.announce_filmed("")


func _on_film_ended(ok: bool) -> void:
	_timeline.announce_filmed(_filming if ok else "")
	_filming = ""


## La ruta con su extensión, y su carpeta, recordada para la próxima vez.
func _with_extension(path: String, extension: String) -> String:
	if path.get_extension().to_lower() != extension:
		path += "." + extension
	_save_folders[extension] = path.get_base_dir()
	return path


# --- Obras guardadas ------------------------------------------------------------


func _open_notebook() -> void:
	_keeper.flush(true) # Lo que se acaba de pintar también está
	_notebook.look_in(works_folder, _biomes)
	_notebook.open(_welcome.book_center())


## Su miniatura ya ocupa toda la pantalla: debajo se cambia lo demás.
func _on_work_chosen(path: String) -> void:
	var opened := open_work(path)
	if opened:
		_welcome.close()
		_toolbar.visible = true
		_admiring = ADMIRE_TIME if WorkKeeper.is_classic(path) else -1.0
	_notebook.arrive(opened)


## Las que trae la app son para verlas pintarse: un momento con el cuadro terminado y empieza sola. Si se apoya antes el lápiz
## o se le da a Play, se queda en el lienzo.
func _admire(delta: float, is_touched: bool) -> void:
	if _admiring < 0.0:
		return
	if is_touched or _playing or _welcome.is_waiting():
		_admiring = -1.0
	elif not _notebook.visible:
		_admiring -= delta
		if _admiring < 0.0:
			_open_replay()


## Deja la que hay, ya guardada, y sigue con esa: en silencio, como al elegir un bioma, hasta Play o el primer trazo. False,
## sin tocar nada, si no se puede leer.
func open_work(path: String) -> bool:
	if _replay.is_open:
		_close_replay()
	_stylus.release()
	_finish_drawing()
	_keeper.flush(true)
	var file: WorkFile = WorkFile.read(path)
	var ids := Work.load_scenes(file, _audio, _biomes) if file != null else PackedInt32Array()
	if ids.is_empty():
		return false
	_open_only(null)
	_put_away()
	_audio.set_variation_seed(int(file.head.seed))
	_audio.set_scene(ids[file.state.scene])
	_scene = ids[file.state.scene]
	_follow_score()
	_opening_scene = true
	_balance.levels = file.state.levels.duplicate()
	_painting.levels = _balance.levels
	for role in _balance.levels.size():
		_audio.set_instrument_level(role, _balance.levels[role])
	var biome := SceneLibrary.wearing(file.state.biome, _biomes.values())
	_toolbar.show_creature(biome)
	_show_biome(biome, Vector2.ZERO, true)
	_background.show_paper(file.state.paper, file.state.tint, Vector2.ZERO, true)
	_picker.show_paper(file.state.paper, file.state.tint, biome)
	_painting.frame(Work.canvas_of(file.head))
	Snapshot.put(_painting, file.state)
	_painting.fit() # Ya se sabe si hay algo en los márgenes
	_painting.sound_all()
	tape.resume(Work.takes_of(file, ids, _biomes), int(file.head.seed), _audio.get_scenes()[_scene].bpm)
	_painting.tape = tape
	_keeper.follow(path, file)
	_show_count()
	return true


## Otra obra, en un lienzo en blanco y en silencio: con su propia cinta, su semilla, su archivo y los niveles en su sitio. La
## que había se queda en el cuaderno. False, sin tocar nada, si no se ha podido guardar.
func _start_anew() -> bool:
	_set_land(false)
	_keeper.flush(true)
	if _keeper.is_due():
		return false
	_put_away()
	_balance.even()
	var fresh := randi()
	_audio.set_variation_seed(fresh)
	tape.resume([], fresh, _audio.get_scenes()[_scene].bpm)
	_painting.tape = tape
	_keeper.turn_over()
	_show_count()
	return true


## Vacía el lienzo sin que quede nada que deshacer. Nada de esto es un gesto: hay que volver a darle su cinta.
func _put_away() -> void:
	_painting.tape = null
	_painting.clear(false)
	_painting.clear(true)
	_painting.history.clear()
	_painting.fit() # En blanco, vuelve a medir lo que la ventana
	_background.hour = 0.0 # Toda pieza empieza por la A
	_hold_music()


# --- Equilibrio y exportación ----------------------------------------------------


func _update_balance(delta: float) -> void:
	var playing := PackedFloat32Array([-1.0, -1.0, -1.0, -1.0, -1.0])
	for layer in _painting.pool.layers:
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


## Hace falta algo que se oiga: al menos una capa con algo encendido y un instrumento que no esté callado del todo.
func _can_save() -> bool:
	return _exporting.is_empty() and not _choosing and _painting.pool.layers.any(func(layer: AudioLayer) -> bool: return layer.is_lit() and _balance.levels[layer.role] > 0.0)


func _ask_where_to_save() -> void:
	if not _can_save():
		return
	_choosing = true
	choose_file.call("chroma_%s_%s.wav" % [_file_word(_painting.dressed().title), Time.get_date_string_from_system()], _save_to)


## La foto del lienzo se hace aquí, al aceptar.
func _save_to(path: String) -> void:
	_choosing = false
	if path.is_empty() or not _can_save(): # Se ha cancelado
		return
	path = _with_extension(path, "wav")
	if _audio.start_export(path):
		_exporting = path.get_file()
	else:
		_toolbar.announce_saved("")


func _open_save_dialog(suggested: String, done: Callable) -> void:
	var asked := ERR_UNAVAILABLE
	var film := suggested.get_extension() == "mp4"
	var folder: String = _save_folders[suggested.get_extension()]
	if OS.has_feature("mobile"): # Su diálogo no da una ruta en la que el motor pueda escribir
		folder = Tablet.save_folder(OS.SYSTEM_DIR_MOVIES if film else OS.SYSTEM_DIR_MUSIC)
	elif DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		asked = DisplayServer.file_dialog_show("Guardar tu vídeo" if film else "Guardar tu música", folder, suggested, false, DisplayServer.FILE_DIALOG_MODE_SAVE_FILE,
				PackedStringArray(["*.mp4;Vídeo MP4;video/mp4" if film else "*.wav;Música WAV;audio/wav"]), func(ok: bool, paths: PackedStringArray, _filter: int) -> void:
					done.call(paths[0] if ok and not paths.is_empty() else ""))
	if asked != OK: # Sin diálogo del sistema, a la carpeta de música o de vídeos
		done.call(folder.path_join(suggested))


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
	if event.keycode == KEY_F3 and event.pressed:
		toggle_meter()
		return
	if _replay.is_open:
		if event.pressed and event.keycode == KEY_ESCAPE:
			_close_replay()
		elif event.pressed and event.keycode == KEY_SPACE:
			_replay.toggle_playing()
		return
	if _notebook.is_open:
		if event.pressed and event.keycode == KEY_ESCAPE:
			_notebook.close()
		return
	if event.keycode == KEY_SPACE:
		_space_held = event.pressed
		_mode_changed()
	elif event.keycode == KEY_Z and event.pressed and event.is_command_or_control_pressed():
		if event.shift_pressed:
			redo()
		else:
			undo()
	elif event.keycode == KEY_Y and event.pressed and event.is_command_or_control_pressed():
		redo()
	elif event.keycode == KEY_M and event.pressed:
		_next_mirror()


func _unhandled_input(event: InputEvent) -> void:
	if (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT
			and event.pressed and not _replay.is_open):
		_right_held = true
		_click = null if _stylus.current.is_down else Tap.new(event.position)
		_mode_changed()


func _input(event: InputEvent) -> void:
	if not _right_held:
		return
	if event is InputEventMouseMotion:
		if _click != null:
			_click.follow(event.position)
		_follow_right_tip(event)
	elif (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT
			and not event.pressed):
		var click := _click
		_release_right()
		if click != null and click.is_done():
			_toggle(click.pos)


func _notification(what: int) -> void:
	# Si la ventana pierde el foco, los eventos de soltar pueden no llegar nunca.
	if not is_node_ready():
		return
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_space_held = false
		_tap = null
		_release_right()
		_stylus.release()
		_keeper.flush(false)
	elif what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST: # Puede no haber otro momento
		_stylus.release()
		_keeper.flush(true)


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
	_click = null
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


func _on_nib_chosen(nib: Brushes.Nib) -> void:
	if _on_land:
		_graphite_nib = nib
	else:
		_nibs[_brush] = nib
	_show_brush()
	_back_to_paint()


func _on_touch_chosen(touch: Brushes.Touch) -> void:
	_touches[_brush] = touch
	_show_brush()
	_back_to_paint()


func _show_brush() -> void:
	var nib := (_graphite_nib if _tool == LandShape.Tool.GRAPHITE else -1) if _on_land else _nibs[_brush]
	if _on_land:
		_toolbar.show_tool(_tool, _land_pigments[_tool], nib)
	else:
		_toolbar.show_brush(_brush, _pigments, _nibs[_brush], _touches)
	_paints.show_nib(nib)
	_paints.show_touch(-1 if _on_land else _touches[_brush], Brushes.hand_of(_brush), Brushes.blows(_brush))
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
	if _painting.shading != null:
		_painting.end_shade()
	_painting.end_erase()
	_toolbar.show_mode(_shown_mode)


func _on_stylus_sampled(sample: StylusInput.Sample) -> void:
	if _replay.is_open: # El lienzo está dormido debajo
		return
	var began := sample.is_down and not _was_down
	_was_down = sample.is_down
	var pos := _painting.from_window(sample.pos)
	if began:
		_open_only(null)
		_click = null # El botón lateral, con el lápiz apoyado: es un solo toque, el del lápiz
	_follow_tap(sample, began)
	if sample.eraser and _shown_mode != Mode.ERASE:
		# Se ha sabido con el lápiz ya apoyado: lo que empezó no era un trazo.
		began = sample.is_down
		_painting.cancel_drawing()
		_painting.revert_shading()
		_mode_changed()
		_show_count()
	if _painting.erasing:
		if sample.is_down:
			_eraser_cursor.press(sample.pressure)
			_painting.erase_to(pos, _eraser_cursor.radius)
		else:
			_painting.end_erase()
	elif _painting.shading != null:
		if sample.is_down:
			_shade_with(sample.pressure)
			_painting.shade_to(pos, _shade_pressure, _eraser_cursor.radius)
		elif not _painting.end_shade():
			_toolbar.announce_missed(_shade, _active_mode() == Mode.ERASE)
	elif began and _on_shades and _active_mode() in [Mode.PAINT, Mode.ERASE]:
		_shade_pressure = sample.pressure
		_shade_with(sample.pressure)
		_painting.begin_shade(_shade, _active_mode() == Mode.ERASE, pos, _shade_pressure, _eraser_cursor.radius)
	elif began and _active_mode() == Mode.ERASE:
		_eraser_cursor.press(sample.pressure)
		_painting.begin_erase(pos, _eraser_cursor.radius, _on_land)
	elif not _painting.is_drawing():
		if began and _active_mode() == Mode.PAINT:
			var touch := _touches[_brush]
			_bow_pressure = sample.pressure
			if not (_painting.begin_shape(_tool, _land_pigments[_tool], _graphite_nib, _fold, pos, sample.pressure, randf(), 0.5 * _painting.canvas, true) if _on_land
					else _painting.begin_stroke(_brush, _pigments[_brush], _nibs[_brush], _fold, pos, sample.pressure, randf(),
							0.5 * _painting.canvas, touch == Brushes.Touch.LOOP and Brushes.role_of(_brush, _pigments[_brush]) in _cued, touch)):
				_toolbar.flash_count()
			elif not _on_land:
				_sound_first_touch()
	elif sample.is_down:
		_bow_pressure = sample.pressure
		_painting.extend_to(pos, sample.pressure)
	else:
		_finish_drawing()


func _follow_tap(sample: StylusInput.Sample, began: bool) -> void:
	if began:
		_tap = Tap.new(sample.pos) if is_deforming() else null
	if _tap == null:
		return
	_tap.follow(sample.pos)
	if sample.eraser:
		_tap = null
	elif not sample.is_down:
		var tap := _tap
		_tap = null
		if tap.is_done():
			_toggle(tap.pos)


## Apaga o enciende el trazo que haya ahí. Una obra de la app que iba a pintarse sola se queda en el lienzo.
func _toggle(at: Vector2) -> void:
	if _painting.toggle(_painting.from_window(at)):
		_admiring = -1.0


func _shade_with(pressure: float) -> void:
	_shade_pressure = lerpf(_shade_pressure, pressure, SHADE_EASE)
	_eraser_cursor.press(_shade_pressure)


## El primer trazo pone la música en marcha; los demás suenan ya, salvo que se haya pedido que no.
func _sound_first_touch() -> void:
	var due := false
	if _waiting:
		_waiting = false
		_woken_by = _painting.drawing
		_set_playing(true)
		# En el beat 0 el motor toca lo escrito, y el clarinete tarda medio segundo en entrar.
		# Un instante después, en cambio, toda capa nueva suena al momento.
		due = _audio.get_clock_beat() <= 0.0
	if _sound_on_touch:
		_painting.sound_drawing(due)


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
	_timeline.show_muted(_muted)
	_welcome.show_muted(_muted)


## Prepara el bioma en silencio: la música empezará con Play o con el primer trazo.
func _hold_music() -> void:
	_waiting = true
	_woken_by = null
	_set_playing(false)


func undo() -> void:
	_painting.undo()


func redo() -> void:
	if tape.redoes_wipe():
		_keeper.flush(false) # Como en wipe()
	_painting.redo()


## La papelera: deja limpia la capa en la que se está o, si ya lo está, la otra. Es una pasada de goma que se lo lleva
## todo, así que Deshacer lo devuelve de una vez.
func wipe() -> void:
	_finish_drawing()
	_keeper.flush(false) # Lo último que se le hizo, antes de pasar página
	var land := _land_to_clear()
	if _painting.wipe(land):
		_toolbar.announce_cleared(land, _painting.has_music() if land else _painting.has_land())


## La capa en la que se está, salvo que esté vacía.
func _land_to_clear() -> bool:
	return not _on_land if (not _painting.has_land() if _on_land else not _painting.has_music()) else _on_land


## Como wipe(), pero lo suelta todo para siempre, con su historial y lo que se esté dibujando. No tiene botón: lo usan
## los tests para empezar de cero.
func clear() -> void:
	var land := _land_to_clear()
	_painting.clear(land)
	_toolbar.announce_cleared(land, _painting.has_music() if land else _painting.has_land())
	_show_count()


func _finish_drawing() -> void:
	_painting.finish_drawing()
	_woken_by = null


## El contador es el de lo que se está creando: trazos, formas o líneas de Grafito.
func _show_count() -> void:
	if _on_land:
		var lines := _tool == LandShape.Tool.GRAPHITE
		_toolbar.show_shape_count(_painting.landscape.count(lines), Landscape.MAX_LINES if lines else Landscape.MAX_SHAPES, lines)
	else:
		_toolbar.show_stroke_count(_painting.strokes.size(), Painting.MAX_STROKES,
				_painting.pool.layers.size(), Painting.LayerPool.MAX_LAYERS)
	_toolbar.show_can_undo(not _painting.history.is_empty(), not _painting.undone.is_empty(), not _painting.is_blank())


# --- Escenas ----------------------------------------------------------------------


func _load_scenes() -> void:
	var folder := scenes_folder if not scenes_folder.is_empty() else SceneLibrary.default_folder()
	var biomes := SceneLibrary.load_all(_audio, folder)
	for biome in biomes:
		for id in biome.scenes:
			_biomes[id] = biome
	_painting.home = _biomes[_scene]
	_biomes[_scene].hear(_scene)
	SceneLibrary.recall(biomes, memory_path)
	_strip.setup(SceneLibrary.choices(biomes))
	if show_welcome:
		_welcome.setup(SceneLibrary.choices(biomes))


## Tocar una criatura es siempre empezar una obra. Con el reloj parado la escena entra en el acto, así que lo primero que se
## pinte ya es suyo; la música, en cambio, espera a ese primer trazo o a Play.
func _on_welcome_chosen(biome: SceneLibrary.Biome) -> void:
	if _background.biome != null and not _start_anew():
		# Con el disco lleno, antes que perder el dibujo, sigue en este bioma.
		if biome != _painting.dressed():
			_on_biome_chosen(biome)
			_dress(biome, _welcome.takeoff())
		return
	var id := biome.next_scene()
	_ask_scene(id)
	if id == _scene: # Es la que ya había: no se la verá entrar
		tape.enter_scene(id, _audio.get_scenes()[id].bpm)
	_show_biome(biome, _welcome.takeoff(), true)


func _on_welcome_departed(biome: SceneLibrary.Biome) -> void:
	_toolbar.show_creature(biome)
	_toolbar.await_creature()
	_toolbar.visible = true
	_toolbar.modulate.a = 0.0
	create_tween().tween_property(_toolbar, "modulate:a", 1.0, 0.4)


## Vuelve al panorama. El dibujo queda guardado, y la música sigue hasta que se elija otra cosa.
func _on_cover_chosen() -> void:
	_finish_drawing()
	_open_only(null)
	_toolbar.visible = false
	_keeper.flush(true)
	_notebook.look_in(works_folder, _biomes)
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
		if not _painting.has_music():
			_hold_music()
		_ask_scene(id)


## Entrará cuando le toque al motor.
func _ask_scene(id: int) -> void:
	_audio.set_scene(id)
	tape.ask_scene(id)


## Los papeles que tocan una partitura en la escena que suena tienen una sola capa (layer_pool.gd).
func _follow_score() -> void:
	var scene: Dictionary = _audio.get_scenes()[_scene]
	_painting.pool.written = scene.get("written", PackedInt32Array())
	_cued = scene.get("cued", PackedInt32Array())
	tape.opening = scene.get("opening", 0.0)


## El motor decide cuándo entra la escena; la imagen lo sigue.
func _update_scene(delta: float) -> void:
	var active: int = _audio.get_active_scene()
	var pending: int = _audio.get_pending_scene()
	var section: int = _audio.get_section()
	_opening_scene = _opening_scene and pending >= 0
	if _opening_scene: # Tarda un bloque de audio en entrar
		active = _scene
	if active != _scene:
		var before: SceneLibrary.Biome = _biomes[_scene]
		_scene = active
		_follow_score()
		tape.enter_scene(active, _audio.get_scenes()[active].bpm)
		_biomes[active].hear(active)
		SceneLibrary.remember(_biomes[active], active, memory_path)
		if _biomes[active] != before:
			_dress(_biomes[active], _strip.center_of(active) if _strip.is_open else _toolbar.scenes_button_center())
	elif section != _section: # La pieza gira: lo dicen la luz del fondo y un saltito
		_toolbar.cheer()
		_strip.cheer()
	_section = section
	var beat: float = _audio.get_clock_beat()
	var phase := fposmod(beat, 1.0) if _playing else -1.0
	_strip.update(delta, beat, _playing, active, pending)
	_toolbar.animate(delta, phase)
	_welcome.update(delta, _toolbar.scenes_button_center())


## El lienzo cambia de bioma: el fondo entra desde `origin` y los trazos, que siguen vivos, toman los colores
## nuevos en una ola que sale de ahí. Aquí los orígenes son de la ventana, donde está la barra.
func _dress(biome: SceneLibrary.Biome, origin: Vector2) -> void:
	_toolbar.show_creature(biome)
	if _background.biome != biome:
		_show_biome(biome, origin)
	_painting.recolor(biome, _painting.from_window(origin))


func _show_biome(biome: SceneLibrary.Biome, origin: Vector2, at_once := false) -> void:
	_painting.show_biome(biome, _painting.from_window(origin), at_once)
	_toolbar.show_palette(biome.palette, biome.ink)
	_paints.show_palette(biome.palette, biome.ink)
	_balance.show_palette(biome.palette, biome.ink)
	_picker.show_paper(biome.paper, _background.tint, biome)


## Otro fondo para el mismo bioma: la música no se entera.
func _change_paper(id: int, tint: int, origin: Vector2) -> void:
	_painting.show_paper(id, tint, _painting.from_window(origin))
	_picker.show_paper(id, tint, _background.biome)


# --- Imagen -----------------------------------------------------------------------


func _update_visuals(delta: float) -> void:
	var pulse := _painting.show_sound(delta)
	_toolbar.show_pulse(pulse)
	_show_skin()
	var pending: int = _audio.get_pending_scene()
	_toolbar.show_queued_scene(_biomes[pending].body if pending >= 0 else Color.TRANSPARENT, pulse)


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
