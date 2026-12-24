extends Control
## Tira de biomas, sobre la barra, con una tarjeta por cada uno. Se abre y se cierra con un muelle; si las tarjetas no
## caben, se desplaza arrastrando o con la rueda. Se pliega sola tras la bienvenida y al empezar
## a pintar, para dejar libre el lienzo. Solo muestra el estado que le dan y avisa
## del bioma elegido: quien manda es el motor.

signal biome_chosen(biome: SceneLibrary.Biome)
signal toggled(open: bool)

const SceneLibrary := preload("res://scripts/scene_library.gd")
const SceneCard := preload("res://ui/scene_card.gd")

const HEIGHT := 186.0
const MARGIN := 24.0 # Del panel a las tarjetas
const GAP := 18.0
const SCREEN_MARGIN := 12.0
const DRAG_START := 10.0 # px; menos es el temblor del lápiz al tocar
const WHEEL_STEP := 90.0
const EDGE_FADE := 60.0
const BEATS_PER_BAR := 4.0
const FOLD_PAUSE := 0.8 # s que se queda abierta tras aterrizar la criatura

@export var font: Font

var is_open := false

var _cards: Array[SceneCard] = []
var _opening := 0.0 # 0 cerrada, 1 abierta; el muelle puede pasarse un poco
var _opening_speed := 0.0
var _scroll := 0.0
var _scroll_target := 0.0
var _active := -1
var _pending := -1
var _awaited: SceneCard # Su sitio sigue vacío: viene volando desde la bienvenida
var _fold_left := INF # s hasta plegarse sola
var _queued_from := 0.0
var _queued_to := 0.0

var _hovered: SceneCard
var _pressed: SceneCard
var _pressed_here := false # El contacto en curso empezó en la tira
var _dragging := false
var _press_x := 0.0
var _press_scroll := 0.0

@onready var _panel: ColorRect = $Panel
@onready var _track: Control = $Panel/Track


func _ready() -> void:
	visible = false
	_track.gui_input.connect(_on_track_input)
	_track.mouse_exited.connect(func() -> void: _hovered = null)


func setup(biomes: Array[SceneLibrary.Biome]) -> void:
	for biome in biomes:
		var card := SceneCard.new()
		card.setup(biome, font)
		_track.add_child(card)
		_cards.append(card)


func toggle() -> void:
	is_open = not is_open
	if is_open:
		visible = true
		_reveal(_card_of(_active))
	else:
		_hovered = null
		_pressed = null
	# Mientras se cierra ya no estorba al lápiz.
	var filter := MOUSE_FILTER_STOP if is_open else MOUSE_FILTER_IGNORE
	_panel.mouse_filter = filter
	_track.mouse_filter = filter
	_fold_left = INF
	toggled.emit(is_open)


## El lienzo entero para pintar. Si la elegida aún viene volando, espera a que llegue.
func fold() -> void:
	if _awaited != null:
		_fold_left = 0.0
	elif is_open:
		toggle()


## Con la bienvenida: enseña dónde vive la elegida y, en cuanto llega, se pliega.
func await_landing(biome: SceneLibrary.Biome) -> void:
	_awaited = _card_of(biome.scenes[0])
	_fold_left = FOLD_PAUSE


func landing_center() -> Vector2:
	return _awaited.get_global_rect().get_center() if _awaited != null else Vector2.ZERO


func land(flown: SceneCard) -> void:
	if _awaited != null:
		_awaited.take_over(flown)
		_awaited.celebrate()
	_awaited = null


## Centro en pantalla de la tarjeta de una escena.
func center_of(id: int) -> Vector2:
	var card := _card_of(id)
	return card.get_global_rect().get_center() if card != null else get_global_rect().get_center()


## `active` y `pending` son escenas; `pending` es -1 si no hay ninguna en cola. Las dos pueden
## ser del mismo bioma.
func update(delta: float, beat: float, playing: bool, active: int, pending: int) -> void:
	if pending >= 0 and _pending < 0:
		_queued_from = beat
		_queued_to = BEATS_PER_BAR * floorf(beat / BEATS_PER_BAR) + BEATS_PER_BAR
	_pending = pending
	if active != _active:
		if _active >= 0 and _card_of(active) != null:
			_card_of(active).celebrate()
		_active = active
	if not visible:
		return

	if _awaited == null and is_open:
		_fold_left -= delta
		if _pressed_here:
			_fold_left = INF # La está usando: ya la cerrará
		elif _fold_left <= 0.0:
			toggle()
	_move(delta)
	var phase := fposmod(beat, 1.0) if playing else -1.0
	var progress := clampf(inverse_lerp(_queued_from, _queued_to, beat), 0.0, 1.0)
	for card in _cards:
		card.hovered = card == _hovered and not _dragging
		card.pressed = card == _pressed and card == _hovered and not _dragging
		card.is_active = card.biome.scenes.has(_active)
		card.is_queued = card.biome.scenes.has(_pending)
		if card.visible:
			card.animate(delta, phase, progress)


func _move(delta: float) -> void:
	var left := minf(delta, 0.1)
	while left > 0.0:
		var step := minf(left, SceneCard.MAX_STEP)
		_opening_speed += (((1.0 if is_open else 0.0) - _opening) * 210.0 - _opening_speed * 19.0) * step
		_opening += _opening_speed * step
		left -= step
	if not is_open and _opening < 0.01:
		_opening = 0.0
		_opening_speed = 0.0
		visible = false

	var content := _content_width()
	var width := minf(size.x - 2.0 * SCREEN_MARGIN, content + 2.0 * MARGIN)
	_panel.size = Vector2(width, HEIGHT)
	_panel.position = Vector2((size.x - width) * 0.5, (1.0 - _opening) * 34.0)
	_track.size = Vector2(width - 6.0, HEIGHT)
	var shown := clampf(_opening * 1.2, 0.0, 1.0)
	_panel.material.set_shader_parameter("quad_size", _panel.size)
	_panel.material.set_shader_parameter("fade", shown)

	var furthest := _max_scroll()
	if not _dragging:
		_scroll_target = clampf(_scroll_target, 0.0, furthest)
	_scroll = lerpf(_scroll, _scroll_target, 1.0 - exp(-16.0 * delta))
	for i in _cards.size():
		var card := _cards[i]
		var x := _card_x(i) - _scroll - _track.position.x
		# Se abren en abanico, una detrás de otra.
		var late := (1.0 - minf(_opening, 1.15)) * (16.0 + 9.0 * minf(i, 12))
		card.position = Vector2(x, MARGIN + late)
		var edge := minf(x + SceneCard.SIZE.x, _track.size.x - x) / EDGE_FADE
		card.fade = clampf(_opening * 1.6 - 0.08 * minf(i, 7), 0.0, 1.0) * clampf(edge, 0.0, 1.0)
		card.visible = card.fade > 0.0 and card != _awaited


func _content_width() -> float:
	return _card_x(_cards.size() - 1) + SceneCard.SIZE.x - MARGIN if not _cards.is_empty() else 0.0


## Dentro del panel, sin desplazar.
func _card_x(index: int) -> float:
	return MARGIN + index * (SceneCard.SIZE.x + GAP)


func _max_scroll() -> float:
	return maxf(_content_width() + 2.0 * MARGIN - _panel.size.x, 0.0)


func _reveal(card: SceneCard) -> void:
	if card == null:
		return
	var width := minf(size.x - 2.0 * SCREEN_MARGIN, _content_width() + 2.0 * MARGIN)
	_scroll_target = _card_x(_cards.find(card)) + (SceneCard.SIZE.x - width) * 0.5
	_scroll = clampf(_scroll_target, 0.0, maxf(_content_width() + 2.0 * MARGIN - width, 0.0))


func _card_of(id: int) -> SceneCard:
	for card in _cards:
		if card.biome.scenes.has(id):
			return card
	return null


## Incluye el nombre, que también se puede tocar.
func _card_at(pos: Vector2) -> SceneCard:
	for card in _cards:
		if card.visible and Rect2(card.position, SceneCard.SIZE + Vector2(0.0, 38.0)).grow(4.0).has_point(pos):
			return card
	return null


func _on_track_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if _pressed_here:
			var moved: float = event.position.x - _press_x
			if absf(moved) > DRAG_START and _max_scroll() > 0.0:
				_dragging = true
			if _dragging:
				# Más allá de los topes ofrece resistencia; al soltar, vuelve.
				var wanted := _press_scroll - moved
				var inside := clampf(wanted, 0.0, _max_scroll())
				_scroll_target = inside + (wanted - inside) * 0.35
		elif event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			return # Un trazo que empezó en el lienzo pasa por encima
		_hovered = _card_at(event.position)
	elif event is InputEventMouseButton:
		_on_track_button(event)
	elif event is InputEventPanGesture:
		_scroll_target += (event.delta.x + event.delta.y) * WHEEL_STEP * 0.3


func _on_track_button(event: InputEventMouseButton) -> void:
	match event.button_index:
		MOUSE_BUTTON_LEFT when event.pressed:
			_pressed_here = true
			_press_x = event.position.x
			_press_scroll = _scroll
			_hovered = _card_at(event.position)
			_pressed = _hovered
		MOUSE_BUTTON_LEFT:
			var chosen := _pressed if not _dragging and _card_at(event.position) == _pressed else null
			_pressed_here = false
			_dragging = false
			_pressed = null
			if event.device == InputEvent.DEVICE_ID_EMULATION:
				_hovered = null # Un dedo no se queda flotando
			if chosen != null:
				biome_chosen.emit(chosen.biome)
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT when event.pressed:
			_scroll_target -= WHEEL_STEP
		MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_RIGHT when event.pressed:
			_scroll_target += WHEEL_STEP
