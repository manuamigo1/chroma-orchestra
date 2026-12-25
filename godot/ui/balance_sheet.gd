extends Control
## El equilibrio: una mancha por instrumento, pintada con su material. Se agranda o se encoge arrastrándola arriba o
## abajo, y con ella lo que se oye; al mínimo solo queda su cerco seco. El anillo a lápiz es su tamaño natural: un
## toque la devuelve ahí. Aquí está también «Guardar». Solo avisa de lo que se toca.

signal level_changed(role: int, level: float)
signal save_pressed
signal toggled(open: bool)

const IconButton := preload("res://ui/icon_button.gd")
const PaperSheet := preload("res://ui/paper_sheet.gd")
const Brushes := preload("res://scripts/brushes.gd")

const MARKS := preload("res://art/ui/marks.png")
const MARK_SIZE := 120.0 # px de cada dibujo en la hoja
const MAX_LEVEL := 1.35 ## Como kMaxLevel en modulation.h
const NATURAL := 1.0

# Por papel: cello, viola, arpa, clarinete y celesta. Se colocan como las herramientas de la barra.
const PLACES: Array[int] = [0, 1, 3, 2, 4]
const MARK: Array[int] = [0, 1, 4, 3, 5] # La celesta, una sola gota: se distingue del arpa de un vistazo
const PIGMENT: Array[int] = [0, 6, 7, 8, 14] # El de cada herramienta al empezar; el de la celesta, una luz
const TITLES: Array[String] = ["Carbón", "Acuarela", "Gotas", "Lápiz", "Destellos"]
const NIGHT_TITLES: Array[String] = ["Tiza", "Spray", "Puntos", "Lápiz", "Destellos"]

const CELL := Vector2(86.0, 104.0) # px
const SIDE := 54.0 # px de una mancha a su tamaño natural
const TRAVEL := 78.0 # px de lápiz entre el natural y el silencio
const MAGNET := 0.05 # Cerca del natural se queda en él, y cerca de cero, en cero
const TAP := 5.0 # px: menos es un toque
const EDGE := 26.0 # px que deja libres a cada lado de la pantalla
const RECOLOR_TIME := 0.5

@export var font: Font

var is_open := false
var night := 0.0:
	set(value):
		night = value
		if is_node_ready():
			_wear()
var levels: PackedFloat32Array = [NATURAL, NATURAL, NATURAL, NATURAL, NATURAL] ## Por papel

var _stains: Array[Control] = [] # Por papel
var _shown: PackedFloat32Array = levels.duplicate() # El tamaño que se ve, que va detrás del nivel
var _awake: PackedFloat32Array = [0.0, 0.0, 0.0, 0.0, 0.0] # Si tiene trazos en el lienzo
var _pulse: PackedFloat32Array = [0.0, 0.0, 0.0, 0.0, 0.0] # Lo que suena ahora
var _held := -1 # La que se está arrastrando
var _pressed_at := 0.0 # Altura en pantalla a la que se apoyó el lápiz
var _farthest := 0.0
var _from := NATURAL
var _light := PackedColorArray()
var _ink := PackedColorArray()
var _tints := PackedColorArray() # Los que se ven
var _recolor: Tween
var _opening := 0.0

@onready var _sheet: PaperSheet = %Sheet
@onready var _panel: Control = $Panel
@onready var _even_button: IconButton = %EvenButton
@onready var _save_button: IconButton = %SaveButton


func _ready() -> void:
	visible = false
	_tints.resize(Brushes.Palette.COUNT)
	_stains.resize(PLACES.size())
	for role in PLACES:
		var stain := Control.new()
		stain.custom_minimum_size = CELL
		stain.mouse_default_cursor_shape = CURSOR_VSIZE
		stain.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		stain.gui_input.connect(_on_stain_input.bind(role))
		stain.draw.connect(_draw_stain.bind(stain, role))
		%Stains.add_child(stain)
		_stains[role] = stain
	_even_button.pressed.connect(even)
	_save_button.pressed.connect(save_pressed.emit)
	_wear()


func stain_of(role: int) -> Control:
	return _stains[role]


## Todas a su tamaño natural.
func even() -> void:
	for role in levels.size():
		_set_level(role, NATURAL)


func toggle() -> void:
	is_open = not is_open
	visible = true
	_held = -1
	_panel.mouse_behavior_recursive = MOUSE_BEHAVIOR_INHERITED if is_open else MOUSE_BEHAVIOR_DISABLED
	toggled.emit(is_open)


func fold() -> void:
	if is_open:
		toggle()


## Lo alto que llega la hoja en pantalla; si está cerrada, INF.
func top() -> float:
	return _panel.global_position.y if is_open else INF


## Los colores de la escena que suena, con una transición.
func show_palette(light: PackedColorArray, ink: PackedColorArray) -> void:
	_light = light
	_ink = ink
	if _recolor != null:
		_recolor.kill()
	var from := _tints.duplicate()
	_recolor = create_tween()
	_recolor.tween_method(func(t: float) -> void:
			for id in _tints.size():
				_tints[id] = from[id].lerp(_ink[id].lerp(_light[id], night), t), 0.0, 1.0, RECOLOR_TIME)


## Por papel, lo que suena en este momento, en [0, 1]; -1 si no tiene ningún trazo.
func show_playing(playing: PackedFloat32Array) -> void:
	_pulse = playing


## `progress`, en [0, 1], cierra un trazo a lápiz alrededor del botón; -1 si no se está guardando nada.
func show_saving(can_save: bool, progress: float) -> void:
	_save_button.disabled = not can_save
	_save_button.progress = progress
	%SaveLabel.modulate.a = 1.0 if can_save or progress >= 0.0 else 0.4


## `above`: la X de su botón, sobre el que se abre.
func update(delta: float, above: float) -> void:
	if not visible:
		return
	_opening = lerpf(_opening, 1.0 if is_open else 0.0, 1.0 - exp(-(16.0 if is_open else 22.0) * delta))
	if not is_open and _opening < 0.02:
		_opening = 0.0
		visible = false
	_panel.modulate.a = _opening
	_panel.reset_size()
	_panel.position = Vector2(clampf(above - 0.5 * _panel.size.x, EDGE, maxf(size.x - _panel.size.x - EDGE, EDGE)),
			size.y - _panel.size.y + 22.0 * (1.0 - _opening))
	var follow := 1.0 - exp(-18.0 * delta)
	for role in levels.size():
		_shown[role] = lerpf(_shown[role], levels[role], follow)
		_awake[role] = lerpf(_awake[role], 1.0 if _pulse[role] >= 0.0 else 0.0, follow)
		_stains[role].queue_redraw()
	_even_button.disabled = levels.count(NATURAL) == levels.size()


func _on_stain_input(event: InputEvent, role: int) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_held = role
			_from = levels[role]
			_pressed_at = event.global_position.y
			_farthest = 0.0
		elif _held == role:
			_held = -1
			if _farthest < TAP:
				_set_level(role, NATURAL)
	elif event is InputEventMouseMotion and _held == role:
		var pulled: float = _pressed_at - event.global_position.y
		_farthest = maxf(_farthest, absf(pulled))
		if _farthest >= TAP:
			_set_level(role, _settle(_from + pulled / TRAVEL))
	else:
		return
	_stains[role].accept_event()


## El natural y el silencio atraen un poco: se llega a ellos sin puntería.
func _settle(level: float) -> float:
	if absf(level - NATURAL) < MAGNET:
		return NATURAL
	return 0.0 if level < MAGNET else minf(level, MAX_LEVEL)


func _set_level(role: int, level: float) -> void:
	if levels[role] != level:
		levels[role] = level
		level_changed.emit(role, level)


func _wear() -> void:
	_sheet.night = night
	var ink := PaperSheet.ink_at(night)
	for button: IconButton in [_even_button, _save_button]:
		button.night = night
	for label: Label in [%EvenLabel, %SaveLabel]:
		label.add_theme_color_override("font_color", Color(ink, 0.78))
	%Line.color = Color(ink, 0.22)
	if not _ink.is_empty() and (_recolor == null or not _recolor.is_running()):
		for id in _tints.size():
			_tints[id] = _ink[id].lerp(_light[id], night)


func _draw_stain(stain: Control, role: int) -> void:
	var ink := PaperSheet.ink_at(night)
	var middle := Vector2(0.5 * CELL.x, 0.5 * (CELL.y - 18.0))
	var color := _tints[PIGMENT[role]]
	var there := lerpf(0.38, 1.0, _awake[role]) # Sin trazos en el lienzo, tenue
	var source := Rect2(MARK_SIZE * MARK[role], 0.0, MARK_SIZE, MARK_SIZE)
	var level := _shown[role]
	var dry := Rect2(middle - Vector2.ONE * 0.5 * SIDE, Vector2.ONE * SIDE)
	stain.draw_texture_rect_region(MARKS, dry, source, Color(color, 0.15 * there)) # El cerco que deja al encogerse
	if level > 0.02:
		var side := SIDE * level * (1.0 + 0.05 * maxf(_pulse[role], 0.0))
		stain.draw_texture_rect_region(MARKS, Rect2(middle - Vector2.ONE * 0.5 * side, Vector2.ONE * side), source, Color(color, color.a * there))
	var ring := PackedVector2Array()
	for i in 49:
		var a := i / 48.0 * TAU
		ring.append(middle + Vector2.from_angle(a) * 0.55 * SIDE * (1.0 + 0.035 * sin(2.0 * a + role) + 0.02 * sin(3.0 * a + 1.0)))
	stain.draw_polyline(ring, Color(ink, (0.75 if _held == role else 0.42) * there), 1.6, true)
	var title := (NIGHT_TITLES if night > 0.5 else TITLES)[role]
	var width := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	stain.draw_string(font, Vector2(0.5 * (CELL.x - width), CELL.y - 5.0), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(ink, 0.86 * there))
