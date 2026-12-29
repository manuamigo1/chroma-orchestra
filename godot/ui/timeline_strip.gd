extends "res://ui/hinted_bar.gd"
## La tira de papel de «Volver a ver»: ocupa el sitio de la barra. Cada gesto es una manchita de su color, a la altura en
## la que se pintó, y en la B el papel cambia de luz, como el fondo. Se recorre arrastrando el lápiz por ella. Solo enseña
## lo que hay en replay.gd y avisa de lo que se toca.

signal closed
signal play_pressed
signal sound_pressed
signal film_pressed
signal drag_began(seconds: float)
signal dragged(seconds: float)
signal drag_ended

const IconButton := preload("res://ui/icon_button.gd")
const PaperSheet := preload("res://ui/paper_sheet.gd")
const Replay := preload("res://scripts/replay.gd")
const Papers := preload("res://scripts/papers.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const Tape := preload("res://scripts/tape.gd")

const MARKS := preload("res://art/ui/marks.png")
const MARK_SIZE := 120.0 # px de cada dibujo en la hoja
const EDGE := 40.0 # px libres a cada lado de la pantalla
const WIDEST := 1240.0
const ROOM := Vector2(14.0, 13.0) # px de papel alrededor de las manchas
const DAB := Vector2(9.0, 22.0) # Tamaño de una mancha, del roce a fondo
const DAB_STEP := 6.0 # px entre dos huellas de la misma
const LONGEST := 14 # Huellas
const AHEAD := 0.34 # Lo que se ve de lo que aún no se ha pintado
const APPEAR_TIME := 0.25 # Constante de tiempo, en segundos
# La hoja en cada sección, de día y de noche: la misma luz de tarde o de luna que toma el fondo.
const PAPER_A: Array[Color] = [Color("f6ecd6"), Color("2c2455")]
const PAPER_B: Array[Color] = [Color("fbd9a0"), Color("2f4a72")]
const DUSK := 16.0 # px en los que una luz pasa a la otra

var night := 0.0:
	set(value):
		if night != value:
			night = value
			_wear()

var biome: SceneLibrary.Biome ## Los que se ven en este momento: dan su color a las manchas, como a la obra
var land := PackedColorArray()

var _dabs: Array[Replay.Dab] = []
var _turns := PackedFloat32Array()
var _duration := 0.0
var _time := 0.0
var _shown := 0.0 # Las manchas aparecen cuando ya se sabe cuándo es cada una
var _held := false

@onready var _back_button: IconButton = %BackButton
@onready var _play_button: IconButton = %PlayButton
@onready var _sound_button: IconButton = %SoundButton
@onready var _film_button: IconButton = %FilmButton
@onready var _track: Control = %Track


func _ready() -> void:
	_back_button.pressed.connect(closed.emit)
	_play_button.pressed.connect(play_pressed.emit)
	_sound_button.pressed.connect(sound_pressed.emit)
	_film_button.pressed.connect(film_pressed.emit)
	_track.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_track.gui_input.connect(_on_track_input)
	_track.draw.connect(_draw_track)
	_explain(_back_button, "Volver al lienzo", "sigue pintando donde lo dejaste")
	_explain(_track, "Tu pieza", "arrastra para recorrerla")
	show_playing(false)
	show_muted(false)
	show_film(true, true, -1.0)
	_wear()


## Una pieza recién abierta: todavía sin manchas.
func open() -> void:
	_dabs = []
	_turns = []
	_duration = 0.0
	_time = 0.0
	_shown = 0.0
	_held = false
	hovered = null
	visible = true


func show_piece(dabs: Array[Replay.Dab], turns: PackedFloat32Array, duration: float) -> void:
	_dabs = dabs
	_turns = turns
	_duration = duration


func show_playing(playing: bool) -> void:
	_play_button.icon_kind = IconButton.Icon.PAUSE if playing else IconButton.Icon.PLAY
	if playing:
		_explain(_play_button, "Pausa", "se queda en este momento")
	else:
		_explain(_play_button, "Ver", "tu pieza se pinta sola desde aquí")


func show_muted(muted: bool) -> void:
	_sound_button.icon_kind = IconButton.Icon.MUTED if muted else IconButton.Icon.SOUND
	_sound_button.set_pressed_no_signal(muted)
	_explain(_sound_button, "En silencio" if muted else "Sonido", "toca para volver a oírla; el vídeo lleva siempre su música" if muted
			else "toca para verla en silencio; el vídeo lleva siempre su música")


## `able`: este ordenador sabe hacer vídeos. `progress`, en [0, 1], mientras se guarda uno; -1 si no.
func show_film(able: bool, ready_now: bool, progress: float) -> void:
	_film_button.disabled = not able or not ready_now or progress >= 0.0
	_film_button.progress = progress
	if not able:
		_explain(_film_button, "Guardar vídeo", "en la tablet todavía no se puede; lo demás funciona igual" if OS.has_feature("mobile")
				else "a este Windows le falta Media Foundation; lo demás funciona igual")
	elif progress >= 0.0:
		_explain(_film_button, "Guardando el vídeo", "puedes seguir mirando; si vuelves al lienzo, se cancela")
	else:
		_explain(_film_button, "Guardar vídeo", "tu pieza pintándose, con su música, en un .mp4")


func announce_filmed(file: String) -> void:
	if file.is_empty():
		_announce("No se ha podido guardar el vídeo", "prueba en otra carpeta", _film_button)
	else:
		_announce("Vídeo guardado", file, _film_button)


func update(delta: float, time: float) -> void:
	if not visible:
		return
	_time = time
	if _duration > 0.0:
		_shown = lerpf(_shown, 1.0, 1.0 - exp(-delta / APPEAR_TIME))
	var width := minf(get_viewport_rect().size.x - 2.0 * EDGE, WIDEST)
	custom_minimum_size.x = width
	_track.queue_redraw()


## Dónde cae un momento en la hoja, y al revés.
func x_at(seconds: float) -> float:
	return ROOM.x + (_track.size.x - 2.0 * ROOM.x) * seconds / maxf(_duration, 0.001)


func seconds_at(x: float) -> float:
	return clampf((x - ROOM.x) / maxf(_track.size.x - 2.0 * ROOM.x, 1.0), 0.0, 1.0) * _duration


func color_of(dab: Replay.Dab) -> Color:
	return biome.ink[dab.color].lerp(biome.palette[dab.color], night) if dab.kind == Tape.Kind.STROKE else Papers.swatch(land[dab.color], night)


func _on_track_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and _duration > 0.0:
			_held = true
			hovered = null
			drag_began.emit(seconds_at(event.position.x))
		elif not event.pressed and _held:
			_held = false
			drag_ended.emit()
	elif event is InputEventMouseMotion and _held:
		dragged.emit(seconds_at(event.position.x))
	else:
		return
	_track.accept_event()


func _notification(what: int) -> void:
	# Si la ventana pierde el foco, el evento de soltar puede no llegar nunca.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and _held:
		_held = false
		drag_ended.emit()


func _wear() -> void:
	if not is_node_ready():
		return
	%Sheet.night = night
	for button: IconButton in [_back_button, _play_button, _sound_button, _film_button]:
		button.night = night


# --- La hoja ------------------------------------------------------------------------------


func _draw_track() -> void:
	var ink := PaperSheet.ink_at(night)
	var box := Rect2(Vector2.ZERO, _track.size)
	PaperSheet.paint(_track, box, 12.0, 3.0, night, PaperSheet.shade(PAPER_A, night))
	_draw_light(box)
	for dab in _dabs:
		_draw_dab(dab, ink)
	var edge := PaperSheet.cut(box, 12.0, 3.0)
	edge.append(edge[0])
	_track.draw_polyline(edge, Color(ink, 0.34), 1.2, true)
	if _duration > 0.0:
		_draw_pencil(ink)


## La luz de la B, por encima del papel, con los bordes difuminados.
func _draw_light(box: Rect2) -> void:
	var other := Color(PaperSheet.shade(PAPER_B, night), _shown)
	var none := Color(other, 0.0)
	var limits := Array(_turns)
	if limits.size() % 2 == 1:
		limits.append(_duration)
	for i in range(0, limits.size(), 2):
		var from := x_at(limits[i])
		var last: bool = limits[i + 1] >= _duration
		var to := box.end.x - 6.0 if last else x_at(limits[i + 1])
		var stops := [[from - 0.5 * DUSK, none], [from + 0.5 * DUSK, other], [to if last else to - 0.5 * DUSK, other], [to if last else to + 0.5 * DUSK, none]]
		for k in 3:
			var a: float = stops[k][0]
			var b: float = stops[k + 1][0]
			if b - a > 0.1:
				_track.draw_polygon(PackedVector2Array([Vector2(a, 1.5), Vector2(b, 1.5), Vector2(b, box.end.y - 1.5), Vector2(a, box.end.y - 1.5)]),
						PackedColorArray([stops[k][1], stops[k + 1][1], stops[k + 1][1], stops[k][1]]))


func _draw_dab(dab: Replay.Dab, ink: Color) -> void:
	var from := x_at(dab.from)
	var to := x_at(dab.to)
	if dab.kind == Tape.Kind.WIPE: # La papelera, de arriba abajo
		_track.draw_dashed_line(Vector2(from, 7.0), Vector2(from, _track.size.y - 7.0), Color(ink, 0.36 * _reached(from)), 1.3, 4.0, true, true)
		return
	var side := lerpf(DAB.x, DAB.y, clampf(dab.weight, 0.0, 1.0))
	var steps := clampi(roundi((to - from) / DAB_STEP), 1, LONGEST)
	for i in steps:
		var along := (i + 0.5) / steps
		var at := Vector2(lerpf(from, to, along), _height(dab, along))
		var there := _reached(at.x)
		match dab.kind:
			Tape.Kind.STROKE:
				_track.draw_texture_rect_region(MARKS, Rect2(at - Vector2.ONE * 0.5 * side, Vector2.ONE * side), Rect2(MARK_SIZE * dab.mark, 0.0, MARK_SIZE, MARK_SIZE), Color(color_of(dab), there))
			Tape.Kind.SHAPE: # El paisaje, una aguada por detrás de todo
				_track.draw_circle(at, 0.62 * side, Color(color_of(dab), 0.42 * there), true, -1.0, true)
			Tape.Kind.ERASE:
				_track.draw_arc(at, 4.0, 0.0, TAU, 16, Color(ink, 0.34 * there), 1.2, true)
			Tape.Kind.SHADE:
				_track.draw_arc(at, 3.0, PI, TAU, 10, Color(ink, 0.42 * there), 1.4, true)
			Tape.Kind.MUTE:
				_track.draw_circle(at, 2.4, Color(ink, 0.40 * there), true, -1.0, true)
			Tape.Kind.PUSH:
				_track.draw_arc(at, 3.0, 0.0, PI, 10, Color(ink, 0.24 * there), 1.2, true)


func _height(dab: Replay.Dab, along: float) -> float:
	var place := along * (dab.heights.size() - 1)
	var low := int(place)
	var high := lerpf(dab.heights[low], dab.heights[mini(low + 1, dab.heights.size() - 1)], place - low)
	return lerpf(ROOM.y, _track.size.y - ROOM.y, high)


## Lo que aún no se ha pintado se adivina.
func _reached(x: float) -> float:
	return _shown * lerpf(AHEAD, 1.0, smoothstep(-2.0, 4.0, x_at(_time) - x))


func _draw_pencil(ink: Color) -> void:
	var x := x_at(_time)
	var line := PackedVector2Array()
	for i in 13: # Con pulso
		line.append(Vector2(x + 0.7 * sin(i * 1.7), lerpf(5.0, _track.size.y - 5.0, i / 12.0)))
	_track.draw_polyline(line, Color(ink, _shown), 2.0, true)
	_track.draw_circle(Vector2(x, 5.0), 5.0 if _held else 4.0, Color(ink, _shown), true, -1.0, true)
