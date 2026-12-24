extends Control
## La caja de acuarelas: 15 pastillas en cinco familias de color y tres filas, luces arriba, cuerpo en medio y
## tierras abajo. Sale encima de la gota de la barra. Al pintar el paisaje lleva sus colores, que no suenan.
## Solo avisa de lo que se toca.

signal pigment_chosen(id: int)
signal toggled(open: bool)

const PaperSheet := preload("res://ui/paper_sheet.gd")
const Palette := preload("res://scripts/stroke_palette.gd")
const Papers := preload("res://scripts/papers.gd")

const MARKS := preload("res://art/ui/marks.png")
const MARK := 1 # La aguada
const MARK_SIZE := 120.0 # px de cada dibujo en la hoja
const PAN := Vector2(50.0, 46.0) # px
const ROWS: Array[String] = ["tierras", "cuerpo", "luces"]
const LAND_ROWS: Array[String] = ["oscuros", "del fondo", "claros"]
const NAMES_WIDTH := 62.0
const EDGE := 26.0 # px que deja libres a cada lado de la pantalla
const RECOLOR_TIME := 0.5

@export var font: Font

var is_open := false
var night := 0.0:
	set(value):
		night = value
		if is_node_ready():
			_wear()

var _light := PackedColorArray()
var _ink := PackedColorArray()
var _tints := PackedColorArray() # Los que se ven
var _land := PackedColorArray() # Los del paisaje en el fondo actual
var _on_land := false
var _names: Array[Label] = [] # Por fila
var _recolor: Tween
var _picked := 0
var _opening := 0.0
var _pans: Array[Button] = [] # Por pigmento

@onready var _sheet: PaperSheet = %Sheet
@onready var _panel: Control = $Panel


func _ready() -> void:
	visible = false
	_pans.resize(Palette.COUNT)
	_tints.resize(Palette.COUNT)
	_names.resize(ROWS.size())
	for row in range(ROWS.size() - 1, -1, -1):
		var title := Label.new()
		title.text = ROWS[row]
		title.custom_minimum_size.x = NAMES_WIDTH
		title.add_theme_font_override("font", font)
		title.add_theme_font_size_override("font_size", 13)
		title.mouse_filter = MOUSE_FILTER_IGNORE
		%Grid.add_child(title)
		_names[row] = title
		for column in Palette.COLUMNS:
			var id := row * Palette.COLUMNS + column
			var pan := Button.new()
			pan.custom_minimum_size = PAN
			pan.flat = true
			pan.focus_mode = FOCUS_NONE
			pan.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			for style in ["normal", "pressed", "hover", "hover_pressed"]:
				pan.add_theme_stylebox_override(style, StyleBoxEmpty.new())
			pan.mouse_entered.connect(pan.queue_redraw)
			pan.mouse_exited.connect(pan.queue_redraw)
			pan.pressed.connect(pigment_chosen.emit.bind(id))
			pan.draw.connect(_draw_pan.bind(pan, id))
			%Grid.add_child(pan)
			_pans[id] = pan
	_wear()


func pan_of(id: int) -> Button:
	return _pans[id]


## El que lleva cargado la herramienta en uso.
func show_pigment(id: int) -> void:
	_picked = id
	_redraw()


## La caja de la música o la del paisaje, con los colores que este tiene en el fondo actual.
func show_land(on: bool, colors: PackedColorArray) -> void:
	if on == _on_land and colors == _land:
		return
	_on_land = on
	_land = colors
	for row in ROWS.size():
		_names[row].text = (LAND_ROWS if on else ROWS)[row]
	if _recolor != null:
		_recolor.kill()
	_wear()


## Los colores de la escena que suena, con una transición.
func show_palette(light: PackedColorArray, ink: PackedColorArray) -> void:
	_light = light
	_ink = ink
	if _recolor != null:
		_recolor.kill()
	var from := _tints.duplicate()
	_recolor = create_tween()
	_recolor.tween_method(func(t: float) -> void:
			for id in Palette.COUNT:
				_tints[id] = from[id].lerp(_color_of(id), t)
			_redraw(), 0.0, 1.0, RECOLOR_TIME)


func toggle() -> void:
	is_open = not is_open
	visible = true
	_panel.mouse_behavior_recursive = MOUSE_BEHAVIOR_INHERITED if is_open else MOUSE_BEHAVIOR_DISABLED
	toggled.emit(is_open)


func fold() -> void:
	if is_open:
		toggle()


## `above`: la X de la gota, sobre la que se abre.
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


func _color_of(id: int) -> Color:
	if _on_land:
		return Papers.swatch(_land[id], night)
	return _ink[id].lerp(_light[id], night)


func _wear() -> void:
	_sheet.night = night
	for child in %Grid.get_children():
		if child is Label:
			child.add_theme_color_override("font_color", Color(PaperSheet.ink_at(night), 0.78))
	if not _ink.is_empty() and (_recolor == null or not _recolor.is_running()):
		for id in Palette.COUNT:
			_tints[id] = _color_of(id)
	_redraw()


func _redraw() -> void:
	for pan in _pans:
		pan.queue_redraw()


func _draw_pan(pan: Button, id: int) -> void:
	var middle := 0.5 * pan.size
	var side := 42.0 if pan.is_hovered() else 38.0
	pan.draw_texture_rect_region(MARKS, Rect2(middle - Vector2.ONE * side * 0.5, Vector2.ONE * side),
			Rect2(MARK_SIZE * MARK, 0.0, MARK_SIZE, MARK_SIZE), _tints[id])
	if id == _picked: # Rodeada a lápiz
		var ring := PackedVector2Array()
		for i in 41:
			var a := i / 40.0 * TAU
			ring.append(middle + Vector2.from_angle(a) * 21.0 * (1.0 + 0.045 * sin(2.0 * a + id) + 0.03 * sin(3.0 * a + 1.0)))
		pan.draw_polyline(ring, PaperSheet.ink_at(night), 2.0, true)
