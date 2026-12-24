extends Control
## Bienvenida: las criaturas de los biomas, grandes y dormidas, sobre el lienzo vacío. Al tocar
## una, su bioma tiñe la pantalla, las demás se desvanecen y ella vuela a su sitio en la tira.
## Desde el toque ya se puede pintar. Solo se ve al abrir la app.

signal chosen(biome: SceneLibrary.Biome)
signal departed(biome: SceneLibrary.Biome) ## La elegida echa a volar: es el momento de enseñar la tira y la barra
signal landed(card: SceneCard)

const SceneLibrary := preload("res://scripts/scene_library.gd")
const SceneCard := preload("res://ui/scene_card.gd")

const CELL := Vector2(168.0, 184.0) # Tarjeta, nombre y aire, sin ampliar
const MAX_ZOOM := 2.2
const TOP := 0.17 # De la altura: la pregunta
const SIDE := 0.03
const FADE_TIME := 0.35 # s
const REST_TIME := 0.45 # Lo que la elegida celebra antes de volar
const FLIGHT_TIME := 0.60
const WAVE_TIME := 0.90
const PEEK_PAUSE := Vector2(0.8, 2.0) # s, al azar
const PEEK_TIME := 1.9

@export var font: Font

var _cards: Array[SceneCard] = []
var _zoom := 1.0
var _hovered: SceneCard
var _pressed: SceneCard
var _peeking: SceneCard # Sin nadie cerca, cada poco una abre los ojos
var _peek_left := 1.2

var _leaving: SceneCard
var _leave_time := 0.0
var _takeoff := Vector2.ZERO

@onready var _glow: TextureRect = $Glow
@onready var _wave: TextureRect = $Wave
@onready var _question: Label = $Question


func _ready() -> void:
	resized.connect(_arrange)
	mouse_exited.connect(func() -> void: _hovered = null)
	_glow.modulate.a = 0.0
	_wave.visible = false


func setup(biomes: Array[SceneLibrary.Biome]) -> void:
	for biome in biomes:
		var card := SceneCard.new()
		card.setup(biome, font)
		add_child(card)
		_cards.append(card)
	_arrange()


## Nadie ha elegido todavía.
func is_waiting() -> bool:
	return visible and _leaving == null


## Desde dónde se extiende el bioma elegido.
func takeoff() -> Vector2:
	return global_position + _takeoff


## `target` es el centro del sitio de la elegida en la tira.
func update(delta: float, beat_phase: float, target: Vector2) -> void:
	if not visible:
		return
	_peek(delta)
	for card in _cards:
		card.hovered = card == _hovered
		card.pressed = card == _pressed and card == _hovered
		card.peeking = card == _peeking
		card.is_active = card == _leaving
		card.animate(delta, beat_phase if card == _leaving else -1.0, 0.0)
	_update_glow(delta)
	if _leaving != null:
		_leave(delta, target)


## Las filas y columnas que dejan las tarjetas más grandes: con ocho, dos filas de cuatro.
func _arrange() -> void:
	if _cards.is_empty() or _leaving != null:
		return
	var area := Rect2(size.x * SIDE, size.y * TOP, size.x * (1.0 - 2.0 * SIDE), size.y * (1.0 - TOP - SIDE))
	var columns := 1
	_zoom = 0.0
	for count in range(1, _cards.size() + 1):
		var rows := ceili(float(_cards.size()) / count)
		var fits := minf(area.size.x / (count * CELL.x), area.size.y / (rows * CELL.y))
		if fits > _zoom:
			_zoom = fits
			columns = count
	_zoom = clampf(_zoom, 0.1, MAX_ZOOM)
	var lines := ceili(float(_cards.size()) / columns)
	for i in _cards.size():
		var row := i / columns
		var in_row := mini(columns, _cards.size() - row * columns)
		var cell := Vector2(area.size.x / columns, area.size.y / lines)
		var middle := Vector2(area.get_center().x + (i % columns - 0.5 * (in_row - 1)) * cell.x,
				area.position.y + (row + 0.5) * cell.y)
		_cards[i].set_zoom(_zoom)
		# El nombre va debajo: el conjunto se centra en su celda.
		_cards[i].position = middle - 0.5 * _cards[i].size - Vector2(0.0, 17.0 * _zoom)
	_question.add_theme_font_size_override("font_size", roundi(clampf(size.y * 0.055, 18.0, 64.0)))
	_question.position = Vector2(0.0, size.y * 0.055)
	_question.size = Vector2(size.x, size.y * 0.09)


func _peek(delta: float) -> void:
	if _hovered != null or _leaving != null:
		_peeking = null
		return
	_peek_left -= delta
	if _peek_left > 0.0:
		return
	if _peeking == null:
		_peeking = _cards.pick_random()
		_peek_left = PEEK_TIME
	else:
		_peeking = null
		_peek_left = randf_range(PEEK_PAUSE.x, PEEK_PAUSE.y)


## Una luz tenue del color de la que está despierta.
func _update_glow(delta: float) -> void:
	var lit := _hovered if _hovered != null else _peeking
	if _leaving != null:
		lit = null
	var follow := 1.0 - exp(-6.0 * delta)
	if lit != null:
		var center := lit.position + 0.5 * lit.size
		if _glow.modulate.a < 0.02: # Apagada: aparece ya en su sitio
			_glow.position = center - 0.5 * _glow.size
			_glow.modulate = Color(lit.biome.shade, _glow.modulate.a)
		_glow.size = Vector2.ONE * size.y * 1.3
		_glow.position = _glow.position.lerp(center - 0.5 * _glow.size, follow)
		_glow.modulate = _glow.modulate.lerp(Color(lit.biome.shade, 0.30), follow)
	else:
		_glow.modulate.a = lerpf(_glow.modulate.a, 0.0, follow)


func _leave(delta: float, target: Vector2) -> void:
	var before := _leave_time
	_leave_time += delta
	var gone := clampf(_leave_time / FADE_TIME, 0.0, 1.0)
	_question.modulate.a = 1.0 - gone
	for card in _cards:
		if card != _leaving:
			card.fade = 1.0 - gone
			card.scale = Vector2.ONE * (1.0 - 0.1 * gone)

	var spread := clampf(_leave_time / WAVE_TIME, 0.0, 1.0)
	_wave.visible = spread < 1.0
	_wave.size = Vector2.ONE * size.x * 2.4 * (1.0 - pow(1.0 - spread, 2.0))
	_wave.position = _takeoff - 0.5 * _wave.size
	_wave.modulate = Color(_leaving.biome.body, 0.38 * (1.0 - spread))

	if before < REST_TIME and _leave_time >= REST_TIME:
		departed.emit(_leaving.biome)
	var flown := smoothstep(0.0, 1.0, (_leave_time - REST_TIME) / FLIGHT_TIME)
	_leaving.scale = Vector2.ONE * lerpf(1.0, 1.0 / _zoom, flown)
	_leaving.position = _takeoff.lerp(target - global_position, flown) - 0.5 * _leaving.size
	if flown >= 1.0:
		visible = false
		landed.emit(_leaving)


func _gui_input(event: InputEvent) -> void:
	if _leaving != null:
		return
	if event is InputEventMouseMotion:
		_hovered = _card_at(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_hovered = _card_at(event.position)
		if event.pressed:
			_pressed = _hovered
			return
		var picked := _pressed if _pressed == _hovered else null
		_pressed = null
		if picked != null:
			_choose(picked)
		elif event.device == InputEvent.DEVICE_ID_EMULATION:
			_hovered = null # Un dedo no se queda flotando


func _choose(card: SceneCard) -> void:
	_leaving = card
	_hovered = null
	_takeoff = card.position + 0.5 * card.size
	move_child(card, -1)
	card.celebrate()
	mouse_filter = MOUSE_FILTER_IGNORE # Desde ya se puede pintar
	chosen.emit(card.biome)


## Incluye el nombre, que también se puede tocar.
func _card_at(pos: Vector2) -> SceneCard:
	for card in _cards:
		if Rect2(card.position, card.size + Vector2(0.0, 38.0 * _zoom)).grow(6.0).has_point(pos):
			return card
	return null
