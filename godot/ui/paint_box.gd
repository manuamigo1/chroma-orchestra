extends Control
## La caja de acuarelas: 15 pastillas en cinco familias de color y tres filas, luces arriba, cuerpo en medio y
## tierras abajo. Sale encima de la gota de la barra. Al pintar el paisaje lleva sus colores, que no suenan.
## Debajo, las tres puntas, para las herramientas que las tienen, y los dos toques, para las que saben frotar o pulsar. Solo avisa de lo
## que se toca.

signal pigment_chosen(id: int)
signal nib_chosen(nib: int)
signal touch_chosen(touch: int)
signal toggled(open: bool)

const PaperSheet := preload("res://ui/paper_sheet.gd")
const Palette := preload("res://scripts/stroke_palette.gd")
const Papers := preload("res://scripts/papers.gd")
const Brushes := preload("res://scripts/brushes.gd")

const MARKS := preload("res://art/ui/marks.png")
const MARK := 1 # La aguada
const MARK_SIZE := 120.0 # px de cada dibujo en la hoja
const PAN := Vector2(50.0, 46.0) # px
const ROWS: Array[String] = ["tierras", "cuerpo", "luces"]
const LAND_ROWS: Array[String] = ["oscuros", "del fondo", "claros"]
const NAMES_WIDTH := 62.0
const EDGE := 26.0 # px que deja libres a cada lado de la pantalla
const RECOLOR_TIME := 0.5
const NIB_ROOM := Vector2(83.0, 40.0) # px de cada muestra
const TOUCH_ROOM := Vector2(124.5, 40.0)
const HAIRS := 5 # Las cerdas de la muestra del arco
const BEADS: Array[Vector3] = [Vector3(-29.0, 4.0, 2.6), Vector3(-11.0, -4.0, 4.8), Vector3(9.0, 3.5, 3.4), Vector3(27.0, -2.5, 5.6)] # Y las gotas de las sueltas: dónde y su radio
const NIB_HALF_WIDTH: Array[float] = [1.6, 5.0, 10.0]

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
var _nib := 0
var _touch := 0
var _blows := false # Su arco es un soplo
var _opening := 0.0
var _pans: Array[Button] = [] # Por pigmento
var _nibs: Array[Button] = []
var _touches: Array[Button] = [] # Por Brushes.Touch; a la vista, el bucle y el que tenga además la herramienta

@onready var _sheet: PaperSheet = %Sheet
@onready var _panel: Control = $Panel


func _ready() -> void:
	visible = false
	_pans.resize(Palette.COUNT)
	_tints.resize(Palette.COUNT)
	_names.resize(ROWS.size())
	for row in range(ROWS.size() - 1, -1, -1):
		_names[row] = _title(ROWS[row])
		%Grid.add_child(_names[row])
		for column in Palette.COLUMNS:
			var id := row * Palette.COLUMNS + column
			var pan := _button(PAN)
			pan.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			pan.pressed.connect(pigment_chosen.emit.bind(id))
			pan.draw.connect(_draw_pan.bind(pan, id))
			%Grid.add_child(pan)
			_pans[id] = pan
	%Nibs.add_child(_title("punta"))
	for nib in NIB_HALF_WIDTH.size():
		var sample := _button(NIB_ROOM)
		sample.pressed.connect(nib_chosen.emit.bind(nib))
		sample.draw.connect(_draw_nib.bind(sample, nib))
		%Nibs.add_child(sample)
		_nibs.append(sample)
	%Touches.add_child(_title("toque"))
	for touch in Brushes.Touch.size():
		var sample := _button(TOUCH_ROOM)
		sample.pressed.connect(touch_chosen.emit.bind(touch))
		sample.draw.connect(_draw_touch.bind(sample, touch))
		%Touches.add_child(sample)
		_touches.append(sample)
	_wear()


func _title(text: String) -> Label:
	var title := Label.new()
	title.text = text
	title.custom_minimum_size.x = NAMES_WIDTH
	title.add_theme_font_override("font", font)
	title.add_theme_font_size_override("font_size", 13)
	title.mouse_filter = MOUSE_FILTER_IGNORE
	return title


func _button(room: Vector2) -> Button:
	var button := Button.new()
	button.custom_minimum_size = room
	button.flat = true
	button.focus_mode = FOCUS_NONE
	for style in ["normal", "pressed", "hover", "hover_pressed"]:
		button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	button.mouse_entered.connect(button.queue_redraw)
	button.mouse_exited.connect(button.queue_redraw)
	return button


func pan_of(id: int) -> Button:
	return _pans[id]


## El que lleva cargado la herramienta en uso.
func show_pigment(id: int) -> void:
	_picked = id
	_redraw()


func nib_of(id: int) -> Button:
	return _nibs[id]


## La punta de la herramienta en uso; -1 si no tiene.
func show_nib(id: int) -> void:
	%Nibs.visible = id >= 0
	_nib = id
	_redraw()


func touch_of(id: int) -> Button:
	return _touches[id]


## El toque de la herramienta en uso y el que tiene además del bucle, si tiene otro. Con -1, ninguno. `blows`: su arco es un soplo.
func show_touch(id: int, other := Brushes.Touch.LOOP, blows := false) -> void:
	_blows = blows
	%Touches.visible = id >= 0 and other != Brushes.Touch.LOOP
	for touch in _touches.size():
		_touches[touch].visible = touch == Brushes.Touch.LOOP or touch == other
	_touch = id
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
	for child in %Grid.get_children() + %Nibs.get_children() + %Touches.get_children():
		if child is Label:
			child.add_theme_color_override("font_color", Color(PaperSheet.ink_at(night), 0.78))
	if not _ink.is_empty() and (_recolor == null or not _recolor.is_running()):
		for id in Palette.COUNT:
			_tints[id] = _color_of(id)
	_redraw()


func _redraw() -> void:
	for button: Button in _pans + _nibs + _touches:
		button.queue_redraw()


func _draw_pan(pan: Button, id: int) -> void:
	var middle := 0.5 * pan.size
	var side := 42.0 if pan.is_hovered() else 38.0
	pan.draw_texture_rect_region(MARKS, Rect2(middle - Vector2.ONE * side * 0.5, Vector2.ONE * side),
			Rect2(MARK_SIZE * MARK, 0.0, MARK_SIZE, MARK_SIZE), _tints[id])
	if id == _picked:
		_circle(pan, Vector2(21.0, 21.0), id)


## Una pincelada con esa punta, del color cargado.
func _draw_nib(sample: Button, id: int) -> void:
	var middle := 0.5 * sample.size
	var wide := NIB_HALF_WIDTH[id] * (1.12 if sample.is_hovered() else 1.0)
	var above := PackedVector2Array()
	var below := PackedVector2Array()
	for i in 25:
		var t := i / 24.0
		var at := middle + Vector2(lerpf(-24.0, 24.0, t), 4.0 * sin(TAU * t))
		var half := wide * (0.25 + 0.75 * pow(sin(PI * t), 0.5))
		above.append(at - Vector2(0.0, half))
		below.append(at + Vector2(0.0, half))
	below.reverse()
	var outline := above + below
	sample.draw_colored_polygon(outline, _tints[_picked])
	outline.append(outline[0])
	sample.draw_polyline(outline, _tints[_picked], 1.0, true) # Sin dientes en el borde
	if id == _nib:
		_circle(sample, Vector2(36.0, 17.5), id)


## El bucle, una línea que vuelve sobre sí misma; el arco, sus cerdas, que se juntan en las puntas; el soplo, una línea y su vaho; y las gotas sueltas, ensartadas en su
## hilo.
func _draw_touch(sample: Button, id: int) -> void:
	var middle := 0.5 * sample.size
	var wide := 1.12 if sample.is_hovered() else 1.0
	if id == Brushes.Touch.PLUCK:
		_draw_beads(sample, middle, wide)
	var lines: int = [1, HAIRS, 0][id]
	if id == Brushes.Touch.BOW and _blows:
		_draw_breath(sample, middle, wide)
		lines = 0
	for hair in lines:
		var line := PackedVector2Array()
		for i in 49:
			var t := i / 48.0
			if id == 1:
				var apart := (hair - 0.5 * (HAIRS - 1)) * 3.4 * pow(sin(PI * t), 0.6)
				line.append(middle + Vector2(lerpf(-33.0, 33.0, t), (4.5 * cos(PI * (t - 0.5)) - 3.0 + apart) * wide))
			else:
				var turn := TAU * (t - 0.25) * 2.0
				line.append(middle + Vector2(lerpf(-24.0, 24.0, t) + 9.0 * cos(turn), 9.0 * sin(turn) * wide))
		sample.draw_polyline(line, _tints[_picked], (1.5 if id == 1 else 3.0) * wide, true)
	if id == _touch:
		_circle(sample, Vector2(46.0, 17.5), id)


## Capas cada vez más estrechas: juntas se deshacen hacia fuera.
func _draw_breath(sample: Button, middle: Vector2, wide: float) -> void:
	var line := PackedVector2Array()
	for i in 49:
		var t := i / 48.0
		line.append(middle + Vector2(lerpf(-33.0, 33.0, t), (4.5 * cos(PI * (t - 0.5)) - 3.0) * wide))
	for layer in 6:
		var above := PackedVector2Array()
		var below := PackedVector2Array()
		for i in range(4, 45):
			var half := (1.6 + 1.7 * (5 - layer)) * pow(sin(PI * (i - 4) / 40.0), 0.7) * (0.85 + 0.25 * sin(0.37 * i + 1.3)) * wide + 0.05
			above.append(line[i] - Vector2(0.0, half))
			below.append(line[i] + Vector2(0.0, half))
		below.reverse()
		sample.draw_colored_polygon(above + below, Color(_tints[_picked], 0.10))
	sample.draw_polyline(line, _tints[_picked], 1.6 * wide, true)


func _draw_beads(sample: Button, middle: Vector2, wide: float) -> void:
	var thread := Curve2D.new()
	for i in BEADS.size():
		var lean := Vector2(9.0, 0.0)
		thread.add_point(middle + Vector2(BEADS[i].x, BEADS[i].y * wide), -lean, lean)
	sample.draw_polyline(thread.tessellate(), _tints[_picked], 1.3, true)
	for bead in BEADS:
		sample.draw_circle(middle + Vector2(bead.x, bead.y * wide), bead.z * wide, _tints[_picked], true, -1.0, true)


## Rodeado a lápiz: es lo que se lleva.
func _circle(button: Button, reach: Vector2, id: int) -> void:
	var ring := PackedVector2Array()
	for i in 41:
		var a := i / 40.0 * TAU
		ring.append(0.5 * button.size + Vector2.from_angle(a) * reach * (1.0 + 0.045 * sin(2.0 * a + id) + 0.03 * sin(3.0 * a + 1.0)))
	button.draw_polyline(ring, PaperSheet.ink_at(night), 2.0, true)
