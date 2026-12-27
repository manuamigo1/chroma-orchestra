extends Node
## Volver a ver: la pieza se pinta sola, con su música, en una obra aparte y encima del lienzo, que mientras tanto duerme.
## Lo que se oye es una partitura ya tocada, y ella lleva el reloj: el dibujo va siempre a donde vaya el sonido.
##
## Va en tres pasadas de la misma grabación (reel.gd), siempre a paso fijo: una a ciegas escribe la partitura; la que se ve
## la sigue, también hacia atrás; y la del vídeo (film.gd) la repite fotograma a fotograma.

const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const Painting := preload("res://scripts/painting.gd")
const Tape := preload("res://scripts/tape.gd")
const Reel := preload("res://scripts/reel.gd")
const ReplayAudio := preload("res://scripts/replay_audio.gd")
const Film := preload("res://scripts/film.gd")
const Brushes := preload("res://scripts/brushes.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")

const STEP := 1.0 / 30.0 # s. Como ReplaySound::kStepsPerSecond, y un fotograma del vídeo
const WRITE_BUDGET := 10.0 # ms por fotograma
const DRAW_BUDGET := 8.0
const SEEK_PAUSE := 0.07 # s entre dos saltos del sonido al recorrerla
const STILL := 0.12 # s: con el lápiz quieto, calla
const FADE_TIME := 0.22 # s en taparse y en descubrirse el lienzo
const NEAR_END := 0.02 # s
const DAB_POINTS := 24

## Un gesto en la tira: cuándo, a qué altura y con qué color de su caja (el de verdad depende del bioma y del papel).
class Dab:
	var kind: Tape.Kind
	var from := 0.0 ## s
	var to := 0.0
	var heights := PackedFloat32Array() ## En la obra: 0 arriba, 1 abajo
	var weight := 0.5 ## La presión media
	var mark := 0 ## El material, como en la barra
	var color := 0

var is_open := false
var is_ready := false ## Ya hay partitura: se puede ver, oír y recorrer
var has_arrived := false ## El dibujo ha alcanzado a `time`: si el salto es largo, tarda unos fotogramas
var playing := false
var time := 0.0 ## Por dónde va, en segundos
var duration := 0.0 ## Con la cola
var written := 0.0 ## Lo que lleva escrito de la partitura, en [0, 1]
var dabs: Array[Dab] = []
var turns := PackedFloat32Array() ## Cuándo cambia de sección, en segundos; empieza en la A
var painting: Painting ## La que se ve
var film := Film.new()
var has_diverged := false ## La cinta no da la obra que hay en el lienzo: es de otra versión, o de otro procesador (Work.may_differ)

var _audio: Node
var _live: Painting
var _tape: Tape
var _beats := {} # Lo que dura la pieza de cada escena, por id
var _pieces := {} # Las que llevan partitura
var _canvas := Vector2i.ONE # El tamaño de la obra
var _score: Node
var _writer: Painting # La que escribe a ciegas
var _writer_reel: Reel
var _reel: Reel
var _deaf: ReplayAudio
var _dragging := false
var _wanted := 0.0 # A dónde ha llevado el lápiz el arrastre
var _sought := 0.0
var _since_seek := 0.0
var _still := 0.0

@onready var _view: TextureRect = $Screen/View # En una CanvasLayer: el lienzo de la ventana está encajado, y esto no


func _ready() -> void:
	_view.visible = false
	add_child(film)
	get_viewport().size_changed.connect(_follow_window)


## Una obra vacía en su propia pantalla: `size`, sus píxeles, y `canvas`, sus unidades. Falta darle sus medidas (Painting.frame)
## si no son las de la pantalla.
static func new_painting(audio: Node, pace: MusicalStroke.Pace, home: SceneLibrary.Biome, size: Vector2i, canvas: Vector2i) -> Painting:
	var stage := SubViewport.new()
	stage.disable_3d = true
	stage.gui_disable_input = true
	stage.use_hdr_2d = true
	stage.size = size
	if size != canvas:
		stage.size_2d_override = canvas
		stage.size_2d_override_stretch = true
	stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var made: Painting = load("res://scenes/painting.tscn").instantiate()
	made.pace = pace
	made.audio = audio
	made.home = home
	stage.add_child(made)
	return made


func open(live: Painting, tape: Tape, audio: Node) -> void:
	if is_open:
		return
	_free_view() # La anterior aún podía estar desvaneciéndose
	is_open = true
	is_ready = false
	_live = live
	_tape = tape
	_audio = audio
	_canvas = Vector2i(live.canvas)
	var window := Vector2i(live.get_viewport_rect().size)
	for scene: Dictionary in audio.get_scenes():
		_beats[scene.id] = scene.beats
		if scene.has("written"):
			_pieces[scene.id] = scene
	var silence: Node = audio.new_score() # Mientras se escribe, el motor en vivo ya está callado y quieto
	audio.open_replay(silence)
	silence.free()

	_score = audio.new_score()
	add_child(_score)
	_writer = new_painting(_score, MusicalStroke.Pace.BLIND, live.home, _canvas, _canvas)
	add_child(_writer.get_parent())
	_writer.frame(live.canvas, live.room)
	_writer_reel = tape.reel(_beats, _pieces)
	_writer_reel.open(_writer)

	_deaf = ReplayAudio.new()
	add_child(_deaf)
	painting = new_painting(_deaf, MusicalStroke.Pace.STEPS, live.home, window, window)
	add_child(painting.get_parent())
	painting.frame(live.canvas, live.room) # Encajada como el lienzo vivo
	_reel = tape.reel(_beats, _pieces)
	_reel.open(painting)
	painting.get_parent().render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_view.texture = (painting.get_parent() as SubViewport).get_texture()
	_view.modulate.a = 0.0
	_view.visible = true
	written = 0.0
	time = 0.0
	duration = 0.0
	dabs = []
	turns = []
	playing = false
	_dragging = false


## El lienzo vivo vuelve tal como estaba, y su música, a la muestra en la que se quedó.
func close() -> void:
	if not is_open:
		return
	is_open = false
	is_ready = false
	playing = false
	film.cancel()
	_audio.close_replay()
	_live.sleep(false)
	_free_writer()
	_score.queue_free()


## La ventana ha cambiado mientras se ve: la obra se vuelve a encajar sola (Painting.fit).
func _follow_window() -> void:
	if painting != null:
		(painting.get_parent() as SubViewport).size = Vector2i(_live.get_viewport_rect().size).max(Vector2i.ONE)


func _exit_tree() -> void:
	if is_open:
		film.cancel()


func update(delta: float) -> void:
	_view.modulate.a = move_toward(_view.modulate.a, 1.0 if is_open else 0.0, delta / FADE_TIME)
	if not is_open:
		if _view.modulate.a == 0.0:
			_free_view()
		return
	if _view.modulate.a == 1.0 and _live.visible:
		_live.sleep(true)
	if _writer != null:
		_write()
	if is_ready:
		_follow(delta)
	painting.playing = playing or _dragging
	_deaf.move_to(time, _score, _audio)
	has_arrived = _reel.go_to(painting, _deaf.beat, DRAW_BUDGET)
	painting.advance(delta)
	painting.show_sound(delta)
	film.update()


func toggle_playing() -> void:
	if not is_ready or _dragging:
		return
	if not playing and time >= duration - NEAR_END:
		_seek(0.0)
	_set_playing(not playing)


## Recorrerla con el lápiz: la imagen va con él, y el sonido, a saltos cortos detrás.
func begin_drag(seconds: float) -> void:
	if is_ready:
		_dragging = true
		_since_seek = SEEK_PAUSE
		drag_to(seconds)


func drag_to(seconds: float) -> void:
	if _dragging:
		_wanted = clampf(seconds, 0.0, duration)
		_still = 0.0
		_audio.play_replay(true)


## Sigue desde ahí, si estaba sonando.
func end_drag() -> void:
	if _dragging:
		_dragging = false
		_seek(_wanted)
		_audio.play_replay(playing)


func is_dragging() -> bool:
	return _dragging


## Empieza a guardar el vídeo. False si no se puede.
func save_film(path: String) -> bool:
	return is_ready and film.start(path, _tape.reel(_beats, _pieces), _score, _audio, _live.home, _canvas, _live.room)


func _follow(delta: float) -> void:
	if not _dragging:
		time = _audio.get_replay_time()
		if playing and time >= duration - NEAR_END:
			_set_playing(false)
		return
	time = _wanted
	_since_seek += delta
	_still += delta
	if _wanted != _sought and _since_seek >= SEEK_PAUSE:
		_seek(_wanted)
	if _still >= STILL:
		_audio.play_replay(false)


func _set_playing(on: bool) -> void:
	playing = on
	_audio.play_replay(on)


func _seek(seconds: float) -> void:
	_sought = seconds
	_since_seek = 0.0
	_audio.seek_replay(seconds)
	time = seconds


## Un rato de la pasada a ciegas; al acabarla, empieza la música.
func _write() -> void:
	var began := Time.get_ticks_usec()
	while _score.get_clock_beat() < _writer_reel.beats:
		if Time.get_ticks_usec() - began > 1000.0 * WRITE_BUDGET:
			written = _score.get_clock_beat() / _writer_reel.beats
			return
		_writer_reel.play_to(_writer, _score.get_clock_beat())
		_writer.advance(STEP)
		_score.advance(STEP)
	_score.finish(_writer_reel.beats)
	has_diverged = _writer.outline() != _live.outline()
	if has_diverged:
		push_warning("Esta obra, repetida aquí, no queda exactamente igual.")
	written = 1.0
	duration = _score.get_duration()
	_audio.open_replay(_score)
	_read_dabs()
	_free_writer()
	is_ready = true
	_set_playing(true)


func _free_writer() -> void:
	if _writer != null:
		_writer.get_parent().queue_free()
		_writer = null


func _free_view() -> void:
	_view.visible = false
	if painting != null:
		_view.texture = null
		painting.get_parent().queue_free()
		painting = null
		_deaf.queue_free()


func _read_dabs() -> void:
	for take in _reel.takes:
		if take.is_setting():
			continue
		var dab := Dab.new()
		dab.kind = take.kind
		dab.from = _score.time_at(take.start)
		dab.to = _score.time_at(take.end)
		if not take.points.is_empty():
			var count := mini(take.points.size(), DAB_POINTS)
			dab.weight = 0.0
			for i in count:
				var at := i * (take.points.size() - 1) / maxi(count - 1, 1)
				dab.heights.append(clampf(take.points[at].y / _canvas.y, 0.0, 1.0))
				dab.weight += take.pressures[at] / count
		if take.kind == Tape.Kind.STROKE:
			dab.mark = Brushes.MEDIUM[take.settings.brush]
			dab.color = take.settings.pigment
		elif take.kind == Tape.Kind.SHAPE:
			dab.color = take.settings.color
		dabs.append(dab)
	var section := 0
	for i in ceili(duration / STEP):
		if _score.section_at(i * STEP) != section:
			section = _score.section_at(i * STEP)
			turns.append(i * STEP)
