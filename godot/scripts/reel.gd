extends RefCounted
## Una grabación (tape.gd) preparada para repetirse: empieza en el último lienzo en blanco, en el beat 0 (o en la primera
## nota, si la escena es una pieza escrita: ahí empieza también el reloj), y entre dos cosas que pasan nunca hay más de un
## compás. Lo que sobra se quita por compases enteros, así que todo entra en el mismo punto del compás en el que se hizo. No
## cambia la cinta.

const Brushes := preload("res://scripts/brushes.gd")
const Tape := preload("res://scripts/tape.gd")
const Painting := preload("res://scripts/painting.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")

const BAR := 4.0 # Beats
const LAST_LOOK := 16.0 # Beats de obra terminada, como poco
const ROUNDING := 1.0e-6
const LATE := 0.25 # Beats: en directo, lo que puede tardar el lienzo en ver que ha entrado una escena
const HURRY := 2.0 # Beats: con más camino por delante, los fondos cambian de golpe
const LOOK_AT_CLOCK := 16 # Pasos entre dos miradas al reloj, con el tiempo limitado

enum Step { SET, BEGIN, SOUND, EXTEND, CLOSE }

## Lo que no se dibuja, en un momento dado: antes del primer gesto o en cualquier otro.
class Setting:
	var levels := PackedFloat32Array([1.0, 1.0, 1.0, 1.0, 1.0]) # Por papel
	var scene := 0
	var biome: SceneLibrary.Biome # null si nunca se ha vestido
	var paper := -1 # -1 = el de su bioma
	var tint := 0

	func take_in(take: Tape.Take) -> void:
		match take.kind:
			Tape.Kind.LEVEL:
				levels[take.settings.role] = take.settings.level
			Tape.Kind.ENTER_SCENE:
				scene = take.settings.scene
			Tape.Kind.DRESS:
				biome = take.settings.biome
				paper = -1
			Tape.Kind.PAPER:
				paper = take.settings.paper
				tint = take.settings.tint

	func copy() -> Setting:
		var same := Setting.new()
		for field: String in ["levels", "scene", "biome", "paper", "tint"]:
			same.set(field, get(field))
		same.levels = levels.duplicate()
		return same

	func dress(painting: Painting) -> void:
		painting.levels = levels.duplicate()
		if biome != null:
			painting.show_biome(biome, Vector2.ZERO, true)
			painting.recolor(biome, Vector2.ZERO, true)
			if paper >= 0:
				painting.show_paper(paper, tint, Vector2.ZERO, true)

var opening := Setting.new()
var takes: Array[Tape.Take] = [] ## Copias, con los beats de la repetición
var beats := 0.0 ## Lo que dura: hasta el final de una vuelta de la pieza, sin contar la cola

var _steps := [] # [beat, turno, Step, toma, muestra], en orden
var _next := 0
var _played := 0.0 # El beat de lo último que se ha repetido
var _depths := PackedInt32Array() # Por paso, lo que tenía el historial de la obra antes de darlo
var _begins := {} # Toma -> el paso en que empieza
var _pieces := {} # id de escena -> {written, opening}, solo las que llevan partitura


func _init(recorded: Array[Tape.Take], scene_beats: Dictionary, pieces := {}) -> void:
	_pieces = pieces
	var first := 0
	for i in recorded.size():
		if recorded[i].from_blank:
			first = i
	var answered := _answered(recorded)
	for i in recorded.size():
		var take := recorded[i]
		if take.kind == Tape.Kind.ASK_SCENE and (not answered.has(i) or answered[i] < first):
			continue
		if i < first and take.kind != Tape.Kind.ASK_SCENE:
			opening.take_in(take)
			continue
		takes.append(_copy(take))
		if i < first: # Se pidió antes de empezar a pintar y entró después
			takes[-1].start = recorded[first].start
			takes[-1].end = takes[-1].start
	_squeeze()
	_settle_scenes()
	_measure(scene_beats)
	_plan()


## El estado en el que hay que dejar una obra vacía antes de repetir nada.
func open(painting: Painting) -> void:
	_next = 0
	_played = 0.0
	for role in opening.levels.size():
		painting.audio.set_instrument_level(role, opening.levels[role])
	painting.audio.set_scene(opening.scene)
	_follow_score(painting, opening.scene)
	opening.dress(painting)


## Repite en la obra todo lo que pasa hasta `beat`, incluido. Va antes de cada paso (Painting.advance). Con `budget`, en
## milisegundos, lo deja cuando se acaba: devuelve si ha llegado.
func play_to(painting: Painting, beat: float, budget := INF) -> bool:
	var hurry := beat - _played > HURRY
	var began := Time.get_ticks_usec()
	var first := _next
	while _next < _steps.size() and _steps[_next][0] <= beat + ROUNDING:
		if _next > first and (_next - first) % LOOK_AT_CLOCK == 0 and Time.get_ticks_usec() - began > 1000.0 * budget:
			return false
		var step: Array = _steps[_next]
		_depths[_next] = painting.history.size()
		_next += 1
		if step[0] > _played: # Entre estas dos muestras hubo un fotograma
			painting.tidy()
		_played = step[0]
		painting.moment = step[0]
		_play(painting, step[3], step[2], step[4], hurry)
	return true


## Como play_to(), pero también hacia atrás: deshace lo que vino después y, si cae en mitad de un gesto, lo empieza de nuevo.
func go_to(painting: Painting, beat: float, budget := INF) -> bool:
	if _next > 0 and _steps[_next - 1][0] > beat + ROUNDING:
		_rewind(painting, beat)
	return play_to(painting, beat, budget)


func _rewind(painting: Painting, beat: float) -> void:
	var to := _next
	while to > 0 and _steps[to - 1][0] > beat + ROUNDING:
		to -= 1
	for i in range(to - 1, -1, -1):
		if _steps[i][2] != Step.SET:
			if _steps[i][2] != Step.CLOSE:
				to = _begins[_steps[i][3]]
			break
	painting.rewind(_depths[to])
	_next = to
	_played = _steps[to - 1][0] if to > 0 else 0.0
	var now := opening.copy()
	for i in to:
		if _steps[i][2] == Step.SET:
			now.take_in(_steps[i][3])
	_follow_score(painting, now.scene)
	now.dress(painting)


func is_over() -> bool:
	return _next == _steps.size()


# --- Prepararla ---------------------------------------------------------------------------


## Las peticiones de escena que llegaron a entrar, con el sitio en el que entraron. Las demás se retiraron o las sustituyó otra.
func _answered(recorded: Array[Tape.Take]) -> Dictionary:
	var answered := {}
	var asked := -1
	for i in recorded.size():
		if recorded[i].kind == Tape.Kind.ASK_SCENE:
			asked = i
		elif recorded[i].kind == Tape.Kind.ENTER_SCENE:
			if asked >= 0 and recorded[asked].settings.scene == recorded[i].settings.scene:
				answered[asked] = i
			asked = -1
	return answered


## Quita los ratos muertos. Cuenta todo lo que pasa, también cada muestra: un lápiz apoyado y quieto es otro rato muerto.
func _squeeze() -> void:
	var before := PackedFloat64Array()
	for take in takes:
		before.append(take.start)
		before.append(take.end)
		before.append_array(take.times)
		if take.sound_at < INF:
			before.append(take.sound_at)
	if before.is_empty():
		return
	before.sort()
	var clock: float = _pieces.get(opening.scene, {}).get("opening", 0.0)
	var after := PackedFloat64Array([clock + fposmod(before[0] - clock, BAR)])
	for i in range(1, before.size()):
		var gap := before[i] - before[i - 1]
		if gap > BAR + ROUNDING:
			gap -= BAR * (ceilf(gap / BAR - ROUNDING) - 1.0)
		after.append(after[-1] + gap)
	var moved := func(time: float) -> float: return after[before.bsearch(time)]
	for take in takes:
		take.start = moved.call(take.start)
		take.end = moved.call(take.end)
		if take.sound_at < INF:
			take.sound_at = moved.call(take.sound_at)
		for i in take.times.size():
			take.times[i] = moved.call(take.times[i])


## Cada escena entra justo en su compás, y se pide a tiempo para ello. En directo, el lienzo lo ve unos milisegundos tarde;
## y en pausa entró en el acto, en cualquier punto del compás.
func _settle_scenes() -> void:
	var asked: Tape.Take
	for i in takes.size():
		if takes[i].kind == Tape.Kind.ASK_SCENE:
			asked = takes[i]
		if takes[i].kind != Tape.Kind.ENTER_SCENE:
			continue
		var seen := takes[i].start
		var bar := BAR * maxf(ceilf((seen - LATE) / BAR), 0.0)
		if asked != null:
			asked.start = clampf(asked.start, maxf(bar - BAR + LATE, 0.0), maxf(bar - LATE, 0.0))
			asked.end = asked.start
		for j in range(i, takes.size()):
			if takes[j].start == seen and takes[j].kind in [Tape.Kind.ENTER_SCENE, Tape.Kind.DRESS]: # Entran juntos
				takes[j].start = bar
				takes[j].end = bar


func _measure(scene_beats: Dictionary) -> void:
	var done := 0.0
	var scene := opening.scene
	var since := 0.0
	for take in takes:
		done = maxf(done, take.end)
		if take.kind == Tape.Kind.ENTER_SCENE:
			scene = take.settings.scene
			since = take.start
	var turn: float = scene_beats.get(scene, 16.0 * BAR)
	beats = since + turn * ceilf((done + LAST_LOOK - since) / turn - ROUNDING)


func _plan() -> void:
	for take in takes:
		if take.is_setting() or take.kind in [Tape.Kind.WIPE, Tape.Kind.MUTE]: # De una vez
			_add_step(take.start, Step.SET, take)
			continue
		_add_step(take.times[0], Step.BEGIN, take)
		if take.sound_at < take.end or take.settings.has("struck"): # Si no, suena al terminarlo
			_add_step(take.sound_at, Step.SOUND, take)
		for i in range(1, take.times.size()):
			_add_step(take.times[i], Step.EXTEND, take, i)
		_add_step(take.end, Step.CLOSE, take)
	_steps.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or a[0] == b[0] and a[1] < b[1])
	_depths.resize(_steps.size())
	for i in _steps.size():
		if _steps[i][2] == Step.BEGIN:
			_begins[_steps[i][3]] = i


func _add_step(beat: float, what: Step, take: Tape.Take, sample := 0) -> void:
	_steps.append([beat, _steps.size(), what, take, sample])


static func _copy(take: Tape.Take) -> Tape.Take:
	var copy := Tape.Take.new()
	for field: String in ["kind", "settings", "from_blank", "start", "end", "sound_at", "points", "pressures", "extras", "made"]:
		copy.set(field, take.get(field))
	copy.times = take.times.duplicate()
	return copy


# --- Repetirla ------------------------------------------------------------------------------


func _play(painting: Painting, take: Tape.Take, what: Step, i: int, hurry: bool) -> void:
	var with := take.settings
	if what == Step.SET:
		_apply(painting, take.kind, with, hurry)
		return
	if what == Step.SOUND:
		painting.sound_drawing()
		return
	var pos := take.points[i]
	var pressure := take.pressures[i]
	var extra := take.extras[i]
	match take.kind:
		Tape.Kind.STROKE, Tape.Kind.SHAPE:
			if what == Step.CLOSE:
				painting.finish_drawing()
			elif what == Step.EXTEND:
				painting.extend_to(pos, pressure)
			elif take.kind == Tape.Kind.STROKE:
				painting.begin_stroke(with.brush, with.pigment, with.get("nib", Brushes.Nib.NORMAL), with.fold, pos, pressure, with.grain, with.center, with.get("free", false),
						with.get("touch", Brushes.Touch.LOOP), with.get("bow", {}))
			else:
				painting.begin_shape(with.tool, with.color, with.get("nib", Brushes.Nib.NORMAL), with.fold, pos, pressure, with.grain, with.center, with.get("sorted", false))
		Tape.Kind.ERASE:
			if what == Step.CLOSE:
				painting.end_erase()
			elif what == Step.EXTEND:
				painting.erase_to(pos, pressure)
			else:
				painting.begin_erase(pos, pressure, with.land)
		Tape.Kind.SHADE:
			if what == Step.CLOSE:
				painting.end_shade()
			elif what == Step.EXTEND:
				painting.shade_to(pos, pressure, extra)
			else:
				painting.begin_shade(with.shade, with.lifting, pos, pressure, extra)
		Tape.Kind.PUSH:
			painting.push(what != Step.CLOSE, pos, pressure, extra)


## Los papeles escritos de la escena, que se reparten de otra manera (layer_pool.gd).
func _follow_score(painting: Painting, scene: int) -> void:
	painting.pool.written = _pieces.get(scene, {}).get("written", PackedInt32Array())


func _apply(painting: Painting, kind: Tape.Kind, with: Dictionary, hurry: bool) -> void:
	match kind:
		Tape.Kind.WIPE:
			painting.wipe(with.land)
		Tape.Kind.MUTE:
			if with.stroke < painting.strokes.size():
				painting.mute(painting.strokes[with.stroke], with.muted)
		Tape.Kind.LEVEL:
			painting.levels[with.role] = with.level
			painting.audio.set_instrument_level(with.role, with.level)
		Tape.Kind.PAPER:
			painting.show_paper(with.paper, with.tint, with.origin, hurry)
		Tape.Kind.DRESS:
			painting.show_biome(with.biome, with.origin, hurry)
			painting.recolor(with.biome, with.origin, hurry)
		Tape.Kind.ASK_SCENE:
			painting.audio.set_scene(with.scene) # Cuándo entra lo decide el motor
		Tape.Kind.ENTER_SCENE:
			_follow_score(painting, with.scene)
