extends Node
## Guarda la obra sola, sin preguntar ni avisar, un rato después de levantar el lápiz. El hilo principal solo reúne los datos
## (work.gd); comprimirlos y escribirlos es cosa de otro, de baja prioridad.
##
## Cada lienzo en blanco empieza un archivo nuevo, desde la portada o tras la papelera: lo de antes se queda como estaba. Deshacerla
## vuelve al suyo. Un lienzo vacío no se guarda, ni lo que deja la papelera hasta que se pinte algo más: vaciar música y
## paisaje son dos toques, y entre uno y otro se perdería la obra guardada.
##
## Las que trae la app no se tocan: lo que se pinte encima de una va a un archivo nuevo, y hasta entonces no se guarda nada.

const Work := preload("res://scripts/work.gd")
const WorkFile := preload("res://scripts/work_file.gd")
const WorkCover := preload("res://scripts/work_cover.gd")
const Painting := preload("res://scripts/painting.gd")
const Tape := preload("res://scripts/tape.gd")

const FOLDER := "Chroma Orchestra/obras"
const REST := 1.5 # s con el lápiz levantado
const LONGEST := 20.0 # s: pintando sin parar, se guarda en cuanto se levante
const COVER_WAIT := 0.5 # s: minimizada, la gráfica no dibuja, y se guarda con la miniatura de antes

signal saved(path: String, ok: bool)

var folder := "" ## Vacía: no se guarda nada
var capture: Callable ## Da la obra de este momento (Work.capture), sin miniatura
var take_cover: Callable ## (a quién darle los píxeles). Los tests sin ventana la sustituyen

var _painting: Painting
var _tape: Tape
var _cover := WorkCover.new()
var _thread: Thread
var _path := "" # La del archivo en curso
var _owner: Tape.Take # y la toma con la que empieza
var _view := PackedByteArray() # Su última miniatura
var _writing := "" # Lo que tiene entre manos el hilo
var _kept := 0 # Tape.changes de lo último que se ha guardado
var _seen := 0
var _still := 0.0
var _waiting := 0.0 # Desde el primer cambio sin guardar
var _cover_due := -1.0 # Lo que lleva esperando la miniatura; -1 si no la espera
var _asked := 0 # Para no hacer caso de una que llegue tarde
var _lent := -1 # Si el lienzo es una obra de la app, los gestos que trae; -1 si no
var _view_late := false # Se guardó con prisa, y la miniatura es de antes o no hay


func _ready() -> void:
	add_child(_cover)


## En una tablet, la carpeta de la propia app: los documentos exigirían permisos.
static func default_folder() -> String:
	if OS.has_feature("mobile"):
		return OS.get_user_data_dir().path_join("obras")
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join(FOLDER)


func setup(painting: Painting, tape: Tape) -> void:
	_painting = painting
	_tape = tape
	_kept = tape.changes
	if not take_cover.is_valid():
		take_cover = func(done: Callable) -> void: _cover.ask(painting, done)


## Una vez por fotograma. `busy`: el lápiz está apoyado.
func update(delta: float, busy: bool) -> void:
	_finish_writing(false)
	if not is_due() and not (_view_late and _has_work()):
		_waiting = 0.0
		return
	if _tape.changes != _seen or busy:
		_seen = _tape.changes
		_still = 0.0
	_still += delta
	_waiting += delta
	if _cover_due >= 0.0:
		_cover_due += delta
		if _cover_due > COVER_WAIT:
			_on_cover([], _asked)
	elif not busy and (_still >= REST or _waiting >= LONGEST) and _thread == null:
		_cover_due = 0.0
		_asked += 1
		take_cover.call(_on_cover.bind(_asked))


## Hay algo que guardar.
func is_due() -> bool:
	return _tape.changes != _kept and _has_work()


func _has_work() -> bool:
	return (not folder.is_empty() and not _tape.ends_in_wipe()
			and not (_painting.strokes.is_empty() and _painting.landscape.shapes.is_empty()) and _tape.first_take() != null
			and not (_path.is_empty() and _tape.count_ink() == _lent)) # Empujar una obra de la app o cambiarle el fondo no es pintarla


## Guarda ya lo que falte, con la última miniatura. Con `wait` no vuelve hasta que esté en el disco: después puede no haber
## otra oportunidad.
func flush(wait: bool) -> void:
	if is_due():
		_finish_writing(true)
		_write([])
		_view_late = true # Si la app sigue, enseguida se guarda otra vez con la suya
		_seen = _tape.changes
		_still = REST
	if wait:
		_finish_writing(true)


## Es de las que trae la app: en `res://` no se escribe.
static func is_classic(path: String) -> bool:
	return path.begins_with("res://")


## Lo que hay en el lienzo es esta obra, recién abierta.
func follow(path: String, file: WorkFile) -> void:
	if is_classic(path):
		turn_over()
		_lent = _tape.count_ink()
		return
	_lent = -1
	_path = path
	_owner = _tape.first_take()
	if _owner != null:
		_owner.page = path
		_owner.born = int(file.head.get("born", 0))
	_view = file.view
	_view_late = _view.is_empty()
	_kept = _tape.changes


## Lo siguiente que se pinte es otra obra, con su propio archivo.
func turn_over() -> void:
	_lent = -1
	_path = ""
	_owner = null
	_view = []
	_view_late = false
	_cover_due = -1.0
	_kept = _tape.changes


func _exit_tree() -> void:
	flush(true)


func _on_cover(pixels: PackedByteArray, asked: int) -> void:
	if asked != _asked or _cover_due < 0.0:
		return
	_cover_due = -1.0
	_view_late = false # Haya llegado o no: sin ventana no llegaría nunca
	if is_due() or _has_work() and not pixels.is_empty():
		_write(pixels)


func _write(pixels: PackedByteArray) -> void:
	_cover_due = -1.0
	_turn_page()
	_kept = _tape.changes
	_waiting = 0.0
	_writing = _path
	var file: WorkFile = capture.call()
	file.head.born = _owner.born
	file.view = _view
	_thread = Thread.new()
	_thread.start(_save.bind(file, pixels, _painting.get_viewport_rect().size, _path), Thread.PRIORITY_LOW)


## A qué archivo le toca.
func _turn_page() -> void:
	var first := _tape.first_take()
	if first == _owner and not _path.is_empty():
		return
	if first.page.is_empty():
		var undone := _owner != null and _owner not in _tape.takes # Su archivo es para la que la sustituye
		first.page = _path if undone else _new_path()
		first.born = int(Time.get_unix_time_from_system())
	if first.page != _path: # Otra obra, o la de antes de la papelera, que se ha deshecho
		_view = []
	_path = first.page
	_owner = first


func _new_path() -> String:
	var now := Time.get_datetime_dict_from_system()
	var title := "%04d-%02d-%02d %02d%02d%02d" % [now.year, now.month, now.day, now.hour, now.minute, now.second]
	var path := folder.path_join(title + "." + WorkFile.EXTENSION)
	var turn := 2
	while FileAccess.file_exists(path):
		path = folder.path_join("%s %d.%s" % [title, turn, WorkFile.EXTENSION])
		turn += 1
	return path


## En el otro hilo. Devuelve si ha podido y la miniatura.
static func _save(file: WorkFile, pixels: PackedByteArray, canvas: Vector2, path: String) -> Array:
	var view := WorkCover.compress(pixels, canvas)
	if not view.is_empty():
		file.view = view
	DirAccess.make_dir_recursive_absolute(path.get_base_dir()) # Cada vez: puede haberse borrado con la app abierta
	return [SafeFile.write(path, file.to_bytes()), file.view]


func _finish_writing(wait: bool) -> void:
	if _thread == null or _thread.is_alive() and not wait:
		return
	var result: Array = _thread.wait_to_finish()
	_thread = null
	if _writing == _path:
		_view = result[1]
	if not result[0]:
		_kept = -1 # Disco lleno, o sin permiso: se volverá a intentar
		_still = -REST
	saved.emit(_writing, result[0])
