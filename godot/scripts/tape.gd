extends RefCounted
## Lo que se ha hecho en el lienzo, en gestos y no en sonido, para poder volver a verlo y oírlo. Cada toma guarda las
## muestras del lápiz con su instante: repetirlas en una obra vacía (reel.gd) da el mismo dibujo, punto a punto.
##
## El tiempo se cuenta en beats, y también corre en pausa, al paso de la escena. Con la música en marcha va siempre al
## mismo punto del compás que ella; así reel() puede quitar los ratos muertos por compases enteros.
##
## Deshacer retira la toma de lo que se deshace, y Rehacer la devuelve a su sitio con sus beats. Lo que no se dibuja
## (niveles, fondos y escenas) no se deshace: se queda.

const Reel := preload("res://scripts/reel.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")

const BAR := 4.0 # Beats
const SAME_DRAG := 4.0 # Beats: dos cambios seguidos de lo mismo son uno, el último
const IN_STEP := 1.0e-4 # Beats que no cuentan como ir a destiempo

enum Kind {
	STROKE, SHAPE, ERASE, SHADE, WIPE, ## Se pueden deshacer. En ERASE, `pressures` es el radio de la goma; en SHADE, `extras`
	PUSH, ## Empujar los trazos; en `extras`, la velocidad
	LEVEL, PAPER, DRESS, ## El nivel de un instrumento, el fondo y el bioma del que se viste el lienzo
	ASK_SCENE, ENTER_SCENE, ## Pedir una escena, y el instante en que entró
	MUTE, ## Apagar o encender un trazo, con los de su capa. También se puede deshacer. En `settings`, cuál es (Painting.strokes) y cómo queda
}

class Take:
	var kind: Kind
	var settings := {} ## Lo que hay que saber además de las muestras
	var from_blank := false ## El lienzo estaba vacío
	var start := 0.0 ## En beats
	var end := 0.0
	var sound_at := INF ## Cuándo empezó a sonar un trazo
	var times := PackedFloat64Array() ## De cada muestra
	var points := PackedVector2Array()
	var pressures := PackedFloat64Array() ## Sin redondear, para que repetirlo sea exacto
	var extras := PackedFloat64Array()
	var made := 0 # Lo que dejó en el historial de la obra (get_instance_id)
	var page := "" ## El archivo de la obra que empieza con ella, y cuándo se empezó (work_keeper.gd)
	var born := 0

	func is_setting() -> bool:
		return kind >= Kind.LEVEL and kind != Kind.MUTE

	func has_ink() -> bool:
		return kind < Kind.PUSH or kind == Kind.MUTE

var takes: Array[Take] = [] ## Por orden de comienzo
var beat := 0.0 ## Ahora
var bpm := 120.0 ## Solo para las pausas
var opening := 0.0 ## Dónde espera el reloj, parado, si la escena es una pieza escrita: en su primera nota
var seed_value := 0 ## La de la respiración del motor: la misma da siempre la misma música
var changes := 0 ## Crece con cada cosa que se graba o se retira: dice si hay algo nuevo que guardar

var _last := 0.0 # El reloj de la música en el paso anterior
var _playing := false
var _open: Take # El contacto en curso
var _pushing: Take
var _undone := [] # [toma, la que iba justo delante o null], por orden de deshacer


# --- El reloj ---------------------------------------------------------------------------


func advance(delta: float, clock: float, playing: bool) -> void:
	beat += maxf(clock - _last, 0.0) if playing and _playing else delta * bpm / 60.0
	_last = clock
	_playing = playing
	if playing and _open == null and _pushing == null:
		_fall_in_step()


## Tras una pausa, espera al punto del compás por el que va la música.
func _fall_in_step() -> void:
	var late := fposmod(_last - beat, BAR)
	if late > IN_STEP and late < BAR - IN_STEP:
		beat += late


# --- Gestos -----------------------------------------------------------------------------


func begin(kind: Kind, from_blank: bool, settings: Dictionary) -> void:
	close(null)
	if _playing or _last == 0.0 or opening > 0.0 and is_equal_approx(fposmod(_last - opening, BAR), 0.0): # Este trazo pone la música en marcha
		_fall_in_step()
	_open = _add(kind, settings)
	_open.from_blank = from_blank


func sample(pos: Vector2, pressure: float, extra := 0.0) -> void:
	if _open != null:
		_keep(_open, pos, pressure, extra)


## El trazo en curso empieza a sonar.
func mark_sound() -> void:
	if _open != null:
		_open.sound_at = beat


## Lo que ha medido el lápiz en un trazo de arco o de gotas sueltas (bow.gd). Es el mismo dato que lleva el trazo: al repetirlo no se
## vuelve a medir. `struck`: ha sonado bajo el lápiz con la música en marcha. Solo se apunta en un toque tan breve que el reloj no se ha
## movido, que si no parecería tocado en pausa.
func keep_bow(bow: Dictionary, struck := false) -> void:
	if _open != null:
		_open.settings.bow = bow
		if struck and _open.sound_at == beat:
			_open.settings.struck = true


## El contacto termina. `made` es lo que ha quedado en el historial de la obra; sin nada, no se graba.
func close(made: Object) -> void:
	if _open == null:
		return
	if made == null:
		takes.erase(_open)
	else:
		_open.end = beat
		_open.made = made.get_instance_id()
		changes += 1
	_open = null


func undo(made: Object) -> void:
	for i in range(takes.size() - 1, -1, -1):
		if takes[i].has_ink() and takes[i].made == made.get_instance_id():
			_undone.append([takes[i], takes[i - 1] if i > 0 else null])
			takes.remove_at(i)
			changes += 1
			return


## Lo último que se deshizo vuelve a estar donde estaba, delante de lo que se haya cambiado entretanto.
func redo(made: Object) -> void:
	if _undone.is_empty() or _undone[-1][0].made != made.get_instance_id():
		return
	var back: Array = _undone.pop_back()
	takes.insert(takes.find(back[1]) + 1, back[0])
	changes += 1


func forget_undone() -> void:
	_undone.clear()


## Lo próximo que devuelve Rehacer es la papelera.
func redoes_wipe() -> bool:
	return not _undone.is_empty() and _undone[-1][0].kind == Kind.WIPE


## En cada paso, mientras el lápiz empuja.
func push(pos: Vector2, pressure: float, speed: float) -> void:
	if _pushing == null:
		_pushing = _add(Kind.PUSH, {})
	_keep(_pushing, pos, pressure, speed)
	_pushing.end = beat


func end_push() -> void:
	changes += int(_pushing != null)
	_pushing = null


## No empujaba: era un toque.
func drop_push() -> void:
	takes.erase(_pushing)
	_pushing = null


# --- Lo que no se dibuja ------------------------------------------------------------------


func set_level(role: int, level: float) -> void:
	_replace(Kind.LEVEL, func(settings: Dictionary) -> bool: return settings.role == role)
	_add(Kind.LEVEL, {role = role, level = level})


func change_paper(id: int, tint: int, origin: Vector2) -> void:
	_replace(Kind.PAPER, func(_settings: Dictionary) -> bool: return true)
	_add(Kind.PAPER, {paper = id, tint = tint, origin = origin})


func dress(biome: SceneLibrary.Biome, origin: Vector2) -> void:
	_add(Kind.DRESS, {biome = biome, origin = origin})


func ask_scene(id: int) -> void:
	_add(Kind.ASK_SCENE, {scene = id})


func enter_scene(id: int, scene_bpm: float) -> void:
	bpm = scene_bpm
	_add(Kind.ENTER_SCENE, {scene = id})


# --- Leerla -------------------------------------------------------------------------------


func is_empty() -> bool:
	return not takes.any(func(take: Take) -> bool: return take.has_ink())


## Los gestos que se ven.
func count_ink() -> int:
	return takes.filter(func(take: Take) -> bool: return take.has_ink()).size()


## La toma con la que empezó lo que hay en el lienzo: la última que lo encontró en blanco. null si no hay nada.
func first_take() -> Take:
	for i in range(takes.size() - 1, -1, -1):
		if takes[i].from_blank:
			return takes[i]
	return null


## Lo último ha sido la papelera, y aún no se ha pintado nada después.
func ends_in_wipe() -> bool:
	for i in range(takes.size() - 1, -1, -1):
		if not takes[i].is_setting():
			return takes[i].kind == Kind.WIPE
	return false


## Lo que hace falta para repetir la obra que hay en el lienzo, y nada de las anteriores. Lo que esté a medias, tampoco.
## Las tomas ya no cambian, así que se pueden leer desde otro hilo.
func finished_takes() -> Array[Take]:
	var from := takes.find(first_take())
	var finished: Array[Take] = []
	for i in takes.size():
		if takes[i] != _open and takes[i] != _pushing and (i >= from or takes[i].is_setting()):
			finished.append(takes[i])
	return finished


## Sigue grabando a continuación de una obra guardada.
func resume(recorded: Array[Take], seed_: int, scene_bpm: float) -> void:
	_open = null
	_pushing = null
	forget_undone()
	takes = recorded
	seed_value = seed_
	bpm = scene_bpm
	beat = 0.0
	for take in takes:
		beat = maxf(beat, take.end)
	changes += 1


## Olvida lo dibujado; los niveles, el fondo y la escena siguen siendo los que son.
func forget_drawing() -> void:
	_open = null
	_pushing = null
	forget_undone()
	takes = takes.filter(func(take: Take) -> bool: return take.is_setting())


## La grabación lista para repetirla: desde el último lienzo en blanco y sin ratos muertos. `scene_beats` da lo que dura
## la pieza de cada escena, por su id; `pieces`, las que llevan partitura, tal como las da el puente.
func reel(scene_beats: Dictionary, pieces := {}) -> Reel:
	return Reel.new(takes, scene_beats, pieces)


func _add(kind: Kind, settings: Dictionary) -> Take:
	var take := Take.new()
	take.kind = kind
	take.settings = settings
	take.start = beat
	take.end = beat
	takes.append(take)
	changes += int(take.is_setting())
	return take


func _keep(take: Take, pos: Vector2, pressure: float, extra: float) -> void:
	take.times.append(beat)
	take.points.append(pos)
	take.pressures.append(pressure)
	take.extras.append(extra)


## Un arrastre son docenas de cambios: se queda el último. Lo que haya antes de un gesto no se toca, tampoco si está deshecho:
## puede volver.
func _replace(kind: Kind, same: Callable) -> void:
	for i in range(takes.size() - 1, -1, -1):
		var take := takes[i]
		if (not take.is_setting() or beat - take.start > SAME_DRAG
				or _undone.any(func(back: Array) -> bool: return back[1] == take)):
			return
		if take.kind == kind and same.call(take.settings):
			takes.remove_at(i)
			return
