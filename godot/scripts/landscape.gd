extends Node
## El paisaje mudo, por debajo de la música: las formas de land_shape.gd, las líneas de graphite_line.gd y sus dos versiones pintadas, la del
## fondo actual y la del que se va. Nunca habla con el puente de audio. Solo se vuelve a pintar cuando algo
## cambia; el resto del tiempo es una imagen quieta que lee el fondo.

const LandShape := preload("res://scripts/land_shape.gd")
const GraphiteLine := preload("res://scripts/graphite_line.gd")
const Brushes := preload("res://scripts/brushes.gd")
const Papers := preload("res://scripts/papers.gd")

const MAX_SHAPES := 64
const MAX_LINES := 256 # De Grafito, aparte: no gastan una textura cada una
const MASK_DETAIL := 0.5 # Resolución de las máscaras respecto a la pantalla
const GRASS_DETAIL := 1.0 # Las briznas son finas

var shapes: Array[LandShape] = [] ## De la que está más al fondo a la de delante
var sketch: LandShape ## La que se está dibujando

var _canvas := Vector2.ONE # El tamaño de la obra: de él depende la geometría
var _view := Rect2(Vector2.ZERO, Vector2.ONE) # Lo que se ve de ella, con los márgenes: es lo que se pinta
var _detail := 1.0 # Píxeles por cada unidad de la obra
var _papers: Array[int] = [0, 0]
var _front := 0
var _stages: Array[SubViewport] = [] # El paisaje pintado, con cada fondo
var _masks := {} # LandShape -> SubViewport
var _place := 0 # El sitio de la que se está dibujando
var _live := SubViewport.new() # La forma en curso, sola: si va delante de todas. Si no, se pinta entre las demás (_is_among)
var _live_mask := SubViewport.new()
var _live_view := ColorRect.new()
var _live_node := Node2D.new()
var _live_line := Node2D.new() # Si es de Grafito, directamente
var _views: Array[Dictionary] = [{}, {}] # Por fondo: LandShape -> lo que la pinta
var _soft := GradientTexture2D.new()
var _repaint_in := -1 # Fotogramas hasta repintar: una máscara nueva tarda uno en estar lista
var _due: Array[bool] = [false, false] # Por fondo: se pinta en el fotograma siguiente
var _live_shown := false
var _painted: Array[bool] = [false, false] # Por fondo: si en lo pintado hay algo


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
	_live_line.material = _new_material(true)
	_live_line.draw.connect(func() -> void: _draw_line(_live_line, sketch))
	_live.add_child(_live_line)


## Una forma sin nada pintado todavía. `nib`, su punta: solo la tiene el Grafito.
static func new_shape(tool: LandShape.Tool, color: int, nib: Brushes.Nib, canvas: Vector2, copies: Array[Transform2D]) -> LandShape:
	if tool != LandShape.Tool.GRAPHITE:
		return LandShape.new(tool, color, canvas, copies)
	var line := GraphiteLine.new(tool, color, canvas, copies)
	line.nib = nib
	return line


## Cuántas hay de Grafito o, si no, de las demás.
func count(lines: bool) -> int:
	return shapes.filter(func(shape: LandShape) -> bool: return (shape is GraphiteLine) == lines).size()


func texture(front: bool) -> ViewportTexture:
	return _stages[_front if front else 1 - _front].get_texture()


func live_texture() -> ViewportTexture:
	return _live.get_texture()


## Hay algo pintado con el fondo que se ve.
func has_painted() -> bool:
	return _painted[_front]


## Hay algo en la capa de la forma en curso.
func is_live() -> bool:
	return _live_shown


## `canvas`, el tamaño de la obra; `view`, lo que se ve de ella, en `pixels`.
func fit(canvas: Vector2, view: Rect2, pixels: Vector2i) -> void:
	_canvas = canvas
	_view = view
	var detail := Vector2(pixels) / view.size
	_detail = detail.x
	for stage: SubViewport in _stages + [_live]:
		stage.size = pixels
		stage.canvas_transform = Transform2D(0.0, detail, 0.0, -view.position * detail)
	_live_mask.size = (Vector2(pixels) * MASK_DETAIL).ceil()
	_live_node.scale = Vector2(_live_mask.size) / view.size
	_live_node.position = -view.position * _live_node.scale
	for shape: LandShape in _masks.keys(): # También las borradas, que pueden volver
		_make_mask(shape)
	for slot in 2:
		_undress(slot)
	if sketch != null:
		_show_sketch()
	_repaint_in = 2


## Entra otro fondo: los pigmentos del paisaje cambian con él.
func dress(paper: int) -> void:
	_front = 1 - _front
	_papers[_front] = paper
	_undress(_front)
	_rebuild(_front)


## `both`: se ven a la vez el fondo que entra y el que se va. Si no, el otro no hace falta pintarlo: dress() lo hará.
func update(both: bool) -> void:
	for slot in 2:
		if _due[slot]:
			_due[slot] = false
			_stages[slot].render_target_update_mode = SubViewport.UPDATE_ONCE
			_painted[slot] = not _views[slot].is_empty()
			if slot == _front and (sketch == null or _is_among()) and _repaint_in < 0:
				_live_shown = false # La forma terminada ya está en su sitio
	if _repaint_in >= 0:
		_repaint_in -= 1
		if _repaint_in < 0:
			_rebuild(_front)
			_rebuild(1 - _front, both)


# --- Dibujar -------------------------------------------------------------------------


## False si no caben más. `copies`, dónde se repite (mirror.gd); `grain`, el azar de su aguada. `sorted`: el cielo y las colinas
## van detrás de lo demás (LandShape.DEPTHS); si no, encima de todo, como en las obras de antes.
func begin(tool: LandShape.Tool, color: int, nib: Brushes.Nib, pos: Vector2, pressure: float, copies: Array[Transform2D], grain := randf(),
		sorted := false) -> bool:
	var line := tool == LandShape.Tool.GRAPHITE
	if count(line) >= (MAX_LINES if line else MAX_SHAPES):
		return false
	sketch = new_shape(tool, color, nib, _canvas, copies)
	sketch.seed_value = 50.0 * grain
	_place = _place_for(tool) if sorted else shapes.size()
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
		_drop_sketch()
		return null
	if shape is GraphiteLine:
		shape.close()
	insert(shape, _place)
	return shape


func cancel() -> void:
	if sketch != null:
		_drop_sketch()


func _drop_sketch() -> void:
	sketch = null
	_live_shown = false
	_repaint_in = maxi(_repaint_in, 0) # Si estaba entre las demás, hay que quitarla de ahí


## Detrás de la primera que tenga que quedar delante. En una obra de antes, las suyas no se mueven.
func _place_for(tool: LandShape.Tool) -> int:
	for i in shapes.size():
		if LandShape.DEPTHS[shapes[i].tool] > LandShape.DEPTHS[tool]:
			return i
	return shapes.size()


## La que se está dibujando tiene otras delante: hay que pintarlas todas cada vez que crece.
func _is_among() -> bool:
	return sketch != null and _place < shapes.size()


# --- Quitar y devolver -----------------------------------------------------------------


func insert(shape: LandShape, place: int) -> void:
	shapes.insert(mini(place, shapes.size()), shape)
	if not _masks.has(shape) and shape is not GraphiteLine:
		_make_mask(shape)
		_repaint_in = maxi(_repaint_in, 1)
	else:
		_repaint_in = maxi(_repaint_in, 0)


## Las mismas formas que otro paisaje, para pintarlas en otra ventana: aquí nadie las cambia.
func share(other: Array[LandShape]) -> void:
	for shape in other:
		insert(shape, shapes.size())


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


## La de más arriba que haya ahí, o null. El Grafito no cuenta.
func shape_at(pos: Vector2, radius: float) -> LandShape:
	for i in range(shapes.size() - 1, -1, -1):
		if shapes[i] is not GraphiteLine and shapes[i].touches(pos, radius):
			return shapes[i]
	return null


## Lo que hay de Grafito a la vista en ese círculo: línea -> sus puntos. Lo que tapa una colina o una silueta, no.
func lines_at(pos: Vector2, radius: float) -> Dictionary:
	var found := {}
	var above: Array[LandShape] = []
	var is_covered := func(at: Vector2) -> bool:
			return above.any(func(shape: LandShape) -> bool: return shape.touches(at, 0.0))
	for i in range(shapes.size() - 1, -1, -1):
		var shape := shapes[i]
		if shape is GraphiteLine:
			var some: PackedInt32Array = shape.points_in(pos, radius, is_covered)
			if not some.is_empty():
				found[shape] = some
		elif shape.hides():
			above.append(shape)
	return found


## Deja de una línea solo lo que no esté marcado.
func show_only(line: GraphiteLine, left: PackedByteArray) -> void:
	line.show_only(left)
	_repaint_in = maxi(_repaint_in, 0)


# --- Pintar ------------------------------------------------------------------------------


func _show_sketch() -> void:
	if _is_among():
		_live_node.queue_redraw()
		_live_mask.render_target_update_mode = SubViewport.UPDATE_ONCE # Va dentro de `_live`: se pinta antes que los dos paisajes
		if not _views[_front].has(sketch):
			_repaint_in = maxi(_repaint_in, 0)
			return
		_dress_view(_views[_front][sketch], sketch, _papers[_front], _live_mask.get_texture(), _view)
		if not _due[_front]: # Recién puesta en su sitio, espera un fotograma (_rebuild)
			_stages[_front].render_target_update_mode = SubViewport.UPDATE_ONCE
		return
	_live_shown = true
	_live_line.visible = sketch is GraphiteLine
	_live_view.visible = not _live_line.visible
	if _live_line.visible:
		_live_line.queue_redraw()
		_dress_line(_live_line, sketch, _papers[_front])
	else:
		_live_node.queue_redraw()
		_dress_view(_live_view, sketch, _papers[_front], _live_mask.get_texture(), _view)
		_live_mask.render_target_update_mode = SubViewport.UPDATE_ONCE
	_live.render_target_update_mode = SubViewport.UPDATE_ONCE


## La máscara de una forma terminada: solo su trozo, y para siempre.
func _make_mask(shape: LandShape) -> void:
	forget(shape)
	var area := shape.area(_view)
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


## Pone lo que hay en su orden. Se pinta un fotograma después: en este, lo recién añadido saldría por debajo de lo demás.
func _rebuild(slot: int, seen := true) -> void:
	var stage := _stages[slot]
	var views := _views[slot]
	var stack: Array[LandShape] = shapes.duplicate()
	if slot == _front and _is_among():
		stack.insert(_place, sketch)
	var here := {}
	for shape in stack:
		here[shape] = true
	for shape: LandShape in views.keys():
		if not here.has(shape):
			_drop_view(slot, shape)
	for i in stack.size():
		var shape := stack[i]
		if views.has(shape) and shape != sketch and views[shape].material.get_shader_parameter("mask") == _live_mask.get_texture():
			_drop_view(slot, shape) # Se acaba de terminar: ya tiene su propia máscara
		if not views.has(shape): # Una vez vestida, ya no cambia: solo su malla o su sitio
			var view: CanvasItem = Node2D.new() if shape is GraphiteLine else ColorRect.new()
			view.material = _new_material(shape is GraphiteLine)
			views[shape] = view
			stage.add_child(view)
			if shape is GraphiteLine:
				_dress_line(view, shape, _papers[slot])
				view.draw.connect(_draw_line.bind(view, shape))
			else:
				var is_sketch: bool = shape == sketch
				_dress_view(view, shape, _papers[slot], (_live_mask if is_sketch else _masks[shape]).get_texture(), _view if is_sketch else shape.area(_view))
		if views[shape].get_index() != i:
			stage.move_child(views[shape], i)
	_due[slot] = _due[slot] or seen


func _undress(slot: int) -> void:
	for shape: LandShape in _views[slot].keys():
		_drop_view(slot, shape)


func _drop_view(slot: int, shape: LandShape) -> void:
	var view: CanvasItem = _views[slot][shape]
	_views[slot].erase(shape)
	_stages[slot].remove_child(view)
	view.queue_free()


func _draw_line(canvas: Node2D, line: LandShape) -> void:
	if line is GraphiteLine and line.mesh.get_surface_count() > 0:
		for copy in line.copies:
			canvas.draw_mesh(line.mesh, null, copy)


func _dress_line(view: Node2D, line: GraphiteLine, paper_id: int) -> void:
	var paper := Papers.at(paper_id)
	var paint: ShaderMaterial = view.material
	paint.set_shader_parameter("pigment", Papers.raw(paper.land[line.color]))
	paint.set_shader_parameter("night", 1.0 if paper.night else 0.0)
	paint.set_shader_parameter("reach", GraphiteLine.HALF_WIDTHS[line.nib])


func _dress_view(view: ColorRect, shape: LandShape, paper_id: int, mask: Texture2D, box: Rect2) -> void:
	var paper := Papers.at(paper_id)
	var area := shape.area(_view)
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


static func _new_material(line := false) -> ShaderMaterial:
	var paint := ShaderMaterial.new()
	paint.shader = preload("res://shaders/graphite.gdshader") if line else preload("res://shaders/landscape.gdshader")
	Papers.dress_noise(paint)
	return paint


static func _prepare(stage: SubViewport, transparent: bool) -> void:
	stage.disable_3d = true
	stage.use_hdr_2d = false
	stage.transparent_bg = transparent
	stage.gui_disable_input = true
	stage.msaa_2d = Viewport.MSAA_DISABLED if transparent else Viewport.MSAA_4X
	stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
