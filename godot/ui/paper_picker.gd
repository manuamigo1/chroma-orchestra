extends Control
## Los fondos: una fila de papeles de día y otra de cielos de noche, en miniatura. Con «Papel» elegido, debajo
## sale la carta de color de la hoja. Solo avisa de lo que se toca.

signal paper_chosen(id: int)
signal tint_chosen(id: int)
signal toggled(open: bool)

const Papers := preload("res://scripts/papers.gd")
const PaperSheet := preload("res://ui/paper_sheet.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")

const THUMB := Vector2(116.0, 70.0) # px
const DETAIL := 2.0
const TINT_CELL := Vector2(74.0, 54.0)
const NIGHT_LIFT := 2.6 # Las miniaturas de noche, aclaradas: en pequeño no se distinguirían

@export var font: Font

var is_open := false
var night := 0.0:
	set(value):
		night = value
		if is_node_ready():
			_wear()

var _biome: SceneLibrary.Biome
var _paper := -1
var _tint := 0
var _opening := 0.0
var _thumbs := {} # id -> SubViewport
var _buttons := {} # id -> Button
var _tints: Array[Button] = []
var _to_paint: Array[int] = [] # Miniaturas pendientes: una por fotograma, para no dar tirones

@onready var _sheet: PaperSheet = %Sheet
@onready var _panel: Control = $Panel


func _ready() -> void:
	visible = false
	for id in Papers.count():
		var button := _button(%Nights if Papers.at(id).night else %Days, THUMB + Vector2(12.0, 28.0))
		button.pressed.connect(paper_chosen.emit.bind(id))
		button.draw.connect(_draw_thumb.bind(button, id))
		_buttons[id] = button
		_to_paint.append(id)
	for id in Papers.TINTS.size():
		var button := _button(%Tints, TINT_CELL + Vector2(10.0, 6.0))
		button.pressed.connect(tint_chosen.emit.bind(id))
		button.draw.connect(_draw_tint.bind(button, id))
		_tints.append(button)
	_wear()


## «Pétalos» solo se ofrece si es el fondo propio del bioma: toma los colores de su flor.
func show_paper(id: int, tint: int, biome: SceneLibrary.Biome) -> void:
	var other_flower := biome != _biome and biome.paper == Papers.PETALS
	_biome = biome
	_paper = id
	_tint = tint
	_buttons[Papers.PETALS].visible = biome.paper == Papers.PETALS
	if other_flower and not _to_paint.has(Papers.PETALS):
		_to_paint.append(Papers.PETALS)
	%Card.visible = id == Papers.SHEET
	_redraw()


func toggle() -> void:
	is_open = not is_open
	visible = true
	_panel.mouse_behavior_recursive = MOUSE_BEHAVIOR_INHERITED if is_open else MOUSE_BEHAVIOR_DISABLED
	toggled.emit(is_open)


func fold() -> void:
	if is_open:
		toggle()


func update(delta: float) -> void:
	if not _to_paint.is_empty() and _biome != null:
		_paint_thumb(_to_paint.pop_front())
	if not visible:
		return
	_opening = lerpf(_opening, 1.0 if is_open else 0.0, 1.0 - exp(-(16.0 if is_open else 22.0) * delta))
	if not is_open and _opening < 0.02:
		_opening = 0.0
		visible = false
	_panel.modulate.a = _opening
	_panel.reset_size()
	_panel.position = Vector2(0.5 * (size.x - _panel.size.x), size.y - _panel.size.y + 22.0 * (1.0 - _opening))


## Centro en pantalla de lo que se ha tocado: desde ahí se extiende el fondo nuevo.
func center_of(id: int) -> Vector2:
	return _buttons[id].get_global_rect().get_center()


func tint_center(id: int) -> Vector2:
	return _tints[id].get_global_rect().get_center()


func _button(row: Container, box: Vector2) -> Button:
	var button := Button.new()
	button.custom_minimum_size = box
	button.flat = true
	button.focus_mode = FOCUS_NONE
	button.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	for style in ["normal", "pressed", "hover", "hover_pressed"]:
		button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	button.mouse_entered.connect(button.queue_redraw)
	button.mouse_exited.connect(button.queue_redraw)
	row.add_child(button)
	return button


func _wear() -> void:
	_sheet.night = night
	%CardTitle.add_theme_color_override("font_color", PaperSheet.ink_at(night))
	%CardLine.color = Color(PaperSheet.ink_at(night), 0.22)
	_redraw()


func _redraw() -> void:
	for button: Button in _buttons.values() + _tints:
		button.queue_redraw()


func _paint_thumb(id: int) -> void:
	var paper := Papers.at(id)
	var stage: SubViewport = _thumbs.get(id)
	if stage == null:
		stage = SubViewport.new()
		stage.size = THUMB * DETAIL
		stage.disable_3d = true
		stage.use_hdr_2d = paper.night
		stage.gui_disable_input = true
		var view := ColorRect.new()
		view.size = stage.size
		view.material = ShaderMaterial.new()
		stage.add_child(view)
		add_child(stage)
		_thumbs[id] = stage
	var paint: ShaderMaterial = stage.get_child(0).material
	paint.shader = load(paper.shader_path)
	Papers.dress_noise(paint)
	# Se pinta como si fuera la pantalla entera, para que los detalles no salgan gigantes.
	if paper.night:
		paint.set_shader_parameter("clock", 200.0)
		paint.set_shader_parameter("aspect", THUMB.x / THUMB.y)
		paint.set_shader_parameter("height", 420.0)
		for part: String in ["body", "shade", "sky_top", "sky_bottom"]:
			paint.set_shader_parameter(part, Papers.raw(_biome.get(part)))
	else:
		paint.set_shader_parameter("size", stage.size * 1.0)
		paint.set_shader_parameter("tint", Papers.raw(Color(Papers.TINTS[0][1])))
		if id == Papers.HILLS:
			paint.set_shader_parameter("sky", load("res://art/papers/hills_sky.webp"))
			paint.set_shader_parameter("land", load("res://art/papers/hills_land.webp"))
	stage.render_target_update_mode = SubViewport.UPDATE_ONCE
	_buttons[id].queue_redraw()


func _draw_thumb(button: Button, id: int) -> void:
	var ink := PaperSheet.ink_at(night)
	if id == _paper:
		PaperSheet.paint(button, Rect2(Vector2.ZERO, button.size), 14.0, id, night, PaperSheet.shade(PaperSheet.PICKED, night))
	var box := Rect2(Vector2(6.0, 5.0), THUMB)
	if button.is_hovered():
		box.position.y -= 1.5
	if _thumbs.has(id):
		var edge := PaperSheet.cut(box, 8.0, id)
		var uvs := PackedVector2Array()
		for point in edge:
			uvs.append(((point - box.position) / box.size).clamp(Vector2.ZERO, Vector2.ONE))
		var lift := NIGHT_LIFT if Papers.at(id).night else 1.0
		button.draw_colored_polygon(edge, Color(lift, lift, lift), uvs, _thumbs[id].get_texture())
		edge.append(edge[0])
		button.draw_polyline(edge, ink, 1.6, true)
	var title := Papers.at(id).title
	var width := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	button.draw_string(font, Vector2(0.5 * (button.size.x - width), box.end.y + 17.0), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, ink)


func _draw_tint(button: Button, id: int) -> void:
	var sheet := preload("res://art/ui/tints.webp")
	var cell := Vector2(198.0, 144.0)
	var box := Rect2(0.5 * (button.size - TINT_CELL), TINT_CELL)
	if button.is_hovered():
		box = box.grow(2.0)
	button.draw_texture_rect_region(sheet, box, Rect2(Vector2(id % 6, id / 6) * cell, cell))
	if id == _tint: # Rodeada a lápiz
		var ring := PackedVector2Array()
		for i in 49:
			var a := i / 48.0 * TAU
			ring.append(button.size * 0.5 + Vector2(cos(a), sin(a)) * (button.size * 0.5 - Vector2.ONE * 2.0) * (1.0 + 0.03 * sin(3.0 * a + id)))
		button.draw_polyline(ring, PaperSheet.ink_at(night), 2.2, true)
