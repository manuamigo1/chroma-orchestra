extends Node
## El paisaje mudo, por debajo de la música: las formas de land_shape.gd y sus dos versiones pintadas, la del
## fondo actual y la del que se va. Nunca habla con el puente de audio. Solo se vuelve a pintar cuando algo
## cambia; el resto del tiempo es una imagen quieta que lee el fondo.

const LandShape := preload("res://scripts/land_shape.gd")
const Papers := preload("res://scripts/papers.gd")

const MAX_SHAPES := 64
const MASK_DETAIL := 0.5 # Resolución de las máscaras respecto a la pantalla
const GRASS_DETAIL := 1.0 # Las briznas son finas

var shapes: Array[LandShape] = [] ## De la más antigua, debajo, a la más reciente
var sketch: LandShape ## La que se está dibujando

var _size := Vector2.ONE
var _detail := 1.0 # Píxeles por cada uno del lienzo
var _papers: Array[int] = [0, 0]
var _front := 0
var _stages: Array[SubViewport] = [] # El paisaje pintado, con cada fondo
var _masks := {} # LandShape -> SubViewport
var _live := SubViewport.new() # La forma en curso, sola
var _live_mask := SubViewport.new()
var _live_view := ColorRect.new()
var _live_node := Node2D.new()
var _soft := GradientTexture2D.new()
var _repaint_in := -1 # Fotogramas hasta repintar: una máscara nueva tarda uno en estar lista
var _live_shown := false


func _ready() -> void:
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.75), Color(1, 1, 1, 0)])
	_soft.gradient = fade
	_soft.fill = GradientTexture2D.FILL_RADIAL
	_soft.fill_from = Vector2(0.5, 0.5)
	_soft.fill_to = Vector2(1.0, 0.5)
	_soft.width = 128
	_soft.height = 128
	for stage: SubViewport in [SubViewport.new(), SubViewport.new(), _live]:
		_prepare(stage, true)
		add_child(stage)
		if stage != _live:
			_stages.append(stage)
	_prepare(_live_mask, false)
	_live.add_child(_live_mask) # Dentro: así se pinta siempre antes
	_live_mask.add_child(_live_node)
	_live_node.draw.connect(func() -> void:
			if sketch != null:
				sketch.draw_mask(_live_node, _soft))
	_live_view.material = _new_material()
	_live.add_child(_live_view)


func texture(front: bool) -> ViewportTexture:
	return _stages[_front if front else 1 - _front].get_texture()


func live_texture() -> ViewportTexture:
	return _live.get_texture()


## Hay algo en la capa de la forma en curso.
func is_live() -> bool:
	return _live_shown


func resize(size: Vector2, detail := 1.0) -> void:
	_size = size
	_detail = detail
	for stage: SubViewport in _stages + [_live]:
		stage.size = (size * detail).ceil()
		stage.size_2d_override = Vector2i.ZERO if detail == 1.0 else Vector2i(size.round())
		stage.size_2d_override_stretch = true
	_live_mask.size = (size * detail * MASK_DETAIL).ceil()
	_live_node.scale = Vector2.ONE * detail * MASK_DETAIL
	for shape: LandShape in _masks.keys(): # También las borradas, que pueden volver
		shape.fit(size)
		_make_mask(shape)
	_repaint_in = 2


## Entra otro fondo: los pigmentos del paisaje cambian con él.
func dress(paper: int) -> void:
	_front = 1 - _front
	_papers[_front] = paper
	_rebuild(_front)


func update() -> void:
	if _repaint_in >= 0:
		_repaint_in -= 1
		if _repaint_in < 0:
			_rebuild(0)
			_rebuild(1)
			if sketch == null and _live_shown:
				_live_shown = false


# --- Dibujar -------------------------------------------------------------------------


## False si no caben más. `copies`, dónde se repite (mirror.gd); `grain`, el azar de su aguada.
func begin(tool: LandShape.Tool, color: int, pos: Vector2, pressure: float, copies: Array[Transform2D], grain := randf()) -> bool:
	if shapes.size() >= MAX_SHAPES:
		return false
	sketch = LandShape.new(tool, color, _size, copies)
	sketch.seed_value = 50.0 * grain
	sketch.extend_to(pos, pressure)
	_show_sketch()
	return true


func extend_to(pos: Vector2, pressure: float) -> void:
	if sketch.extend_to(pos, pressure):
		_show_sketch()


## Devuelve la forma terminada, o null si era un roce.
func finish() -> LandShape:
	var shape := sketch
	sketch = null
	if shape == null:
		return null
	if not shape.is_long_enough():
		_live_shown = false
		return null
	insert(shape, shapes.size())
	return shape


func cancel() -> void:
	sketch = null
	_live_shown = false


# --- Quitar y devolver -----------------------------------------------------------------


func insert(shape: LandShape, place: int) -> void:
	shapes.insert(mini(place, shapes.size()), shape)
	if not _masks.has(shape):
		_make_mask(shape)
		_repaint_in = maxi(_repaint_in, 1)
	else:
		_repaint_in = maxi(_repaint_in, 0)


## Devuelve su sitio, por si vuelve.
func remove(shape: LandShape) -> int:
	var place := shapes.find(shape)
	shapes.erase(shape)
	_repaint_in = maxi(_repaint_in, 0)
	return place


## Ya no volverá: suelta su máscara.
func forget(shape: LandShape) -> void:
	if _masks.has(shape):
		_masks[shape].queue_free()
		_masks.erase(shape)


## La de más arriba que haya ahí, o null.
func shape_at(pos: Vector2, radius: float) -> LandShape:
	for i in range(shapes.size() - 1, -1, -1):
		if shapes[i].touches(pos, radius):
			return shapes[i]
	return null


# --- Pintar ------------------------------------------------------------------------------


func _show_sketch() -> void:
	_live_shown = true
	_live_node.queue_redraw()
	_dress_view(_live_view, sketch, _papers[_front], _live_mask.get_texture(), Rect2(Vector2.ZERO, _size))
	_live_mask.render_target_update_mode = SubViewport.UPDATE_ONCE
	_live.render_target_update_mode = SubViewport.UPDATE_ONCE


## La máscara de una forma terminada: solo su trozo, y para siempre.
func _make_mask(shape: LandShape) -> void:
	forget(shape)
	var area := shape.area()
	var detail := GRASS_DETAIL if shape.tool == LandShape.Tool.GRASS else MASK_DETAIL
	var stage := SubViewport.new()
	_prepare(stage, false)
	stage.size = (area.size * detail * _detail).ceil()
	var node := Node2D.new()
	node.scale = Vector2(stage.size) / area.size
	node.position = -area.position * node.scale
	node.draw.connect(func() -> void: shape.draw_mask(node, _soft))
	stage.add_child(node)
	add_child(stage)
	stage.render_target_update_mode = SubViewport.UPDATE_ONCE
	_masks[shape] = stage


func _rebuild(slot: int) -> void:
	var stage := _stages[slot]
	while stage.get_child_count() > shapes.size():
		var spare := stage.get_child(-1)
		stage.remove_child(spare)
		spare.queue_free()
	while stage.get_child_count() < shapes.size():
		var view := ColorRect.new()
		view.material = _new_material()
		stage.add_child(view)
	for i in shapes.size():
		_dress_view(stage.get_child(i), shapes[i], _papers[slot], _masks[shapes[i]].get_texture(), shapes[i].area())
	stage.render_target_update_mode = SubViewport.UPDATE_ONCE


func _dress_view(view: ColorRect, shape: LandShape, paper_id: int, mask: Texture2D, box: Rect2) -> void:
	var paper := Papers.at(paper_id)
	var area := shape.area()
	view.position = area.position
	view.size = area.size
	var paint: ShaderMaterial = view.material
	paint.set_shader_parameter("mask", mask)
	paint.set_shader_parameter("box", Vector4(box.position.x, box.position.y, box.size.x, box.size.y))
	paint.set_shader_parameter("area", Vector4(area.position.x, area.position.y, area.size.x, area.size.y))
	paint.set_shader_parameter("kind", shape.tool)
	paint.set_shader_parameter("pigment", Papers.raw(paper.land[shape.color]))
	paint.set_shader_parameter("seed", shape.seed_value)
	paint.set_shader_parameter("mirror", shape.mirror())
	paint.set_shader_parameter("night", 1.0 if paper.night else 0.0)


static func _new_material() -> ShaderMaterial:
	var paint := ShaderMaterial.new()
	paint.shader = preload("res://shaders/landscape.gdshader")
	Papers.dress_noise(paint)
	return paint


static func _prepare(stage: SubViewport, transparent: bool) -> void:
	stage.disable_3d = true
	stage.use_hdr_2d = false
	stage.transparent_bg = transparent
	stage.gui_disable_input = true
	stage.msaa_2d = Viewport.MSAA_DISABLED if transparent else Viewport.MSAA_4X
	stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
