extends Node
## La miniatura de la obra: los mismos trazos del lienzo vistos desde otra ventana, más pequeña y sin barra ni cursor. Solo
## se dibuja cuando se pide, un fotograma, y se lee de la gráfica sin que nadie espere.
##
## Tiene siempre la forma de la obra, mida lo que mida la ventana. Si hay algo pintado en los márgenes, entra también, y todo se ve
## un poco más pequeño.

const Painting := preload("res://scripts/painting.gd")
const Papers := preload("res://scripts/papers.gd")
const CanvasBackground := preload("res://scripts/canvas_background.gd")

const LONG_SIDE := 640 # px
const DETAIL := 2 # Se dibuja más grande y se reduce: los hilos no se rompen
const QUALITY := 0.82
const WARM_UP := 5 # Fotogramas que tarda en estar listo un fondo propio: máscaras, paisaje y noche

var _print := SubViewport.new() # En 8 bits, que es la que se lee
var _stage := SubViewport.new()
var _behind := CanvasLayer.new()
var _front := CanvasLayer.new() # Para la hoja de noche de un fondo propio, que tapa la del lienzo
var _own: CanvasBackground
var _run := 0
var _sheet := ColorRect.new()


func _ready() -> void:
	for stage: SubViewport in [_print, _stage]:
		stage.disable_3d = true
		stage.gui_disable_input = true
		stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_stage.use_hdr_2d = true
	_stage.size_2d_override_stretch = true
	_stage.canvas_cull_mask = CanvasBackground.INK_LAYER # La luz ya viene en la hoja de noche
	_behind.layer = -1
	_stage.add_child(_behind)
	_stage.add_child(_front)
	_print.add_child(_stage) # Dentro: así se pinta siempre antes
	_sheet.material = ShaderMaterial.new()
	_sheet.material.shader = preload("res://shaders/film.gdshader")
	Papers.dress_noise(_sheet.material)
	_print.add_child(_sheet)
	add_child(_print)


## `done` recibe los píxeles, para compress(); vacíos si la gráfica no los da.
func ask(painting: Painting, done: Callable) -> void:
	var canvas := painting.canvas
	var size := size_of(canvas) * DETAIL
	_stage.world_2d = painting.get_viewport().find_world_2d()
	_stage.size = size
	_stage.size_2d_override = Vector2i(canvas)
	_print.size = size
	_sheet.size = size
	_sheet.material.set_shader_parameter("stage", _stage.get_texture())
	for old in _behind.get_children():
		old.free()
	var shown := Rect2(0.5 * (canvas - framed(canvas, painting.room)), framed(canvas, painting.room))
	var shrink := canvas.x / shown.size.x
	_stage.canvas_transform = Transform2D(0.0, Vector2.ONE * shrink, 0.0, -shown.position * shrink) # Después de darle el mundo: es de ese lienzo
	_behind.transform = _stage.canvas_transform
	_front.transform = _stage.canvas_transform
	_run += 1
	_drop_own()
	if painting.view.grow(0.5).encloses(shown):
		_behind.add_child(painting.background.copy_day_sheet())
		_draw(size, done)
		return
	# Con los márgenes, en una ventana de otra forma, el fondo del lienzo no llega a todo lo que se ve aquí: hace falta uno propio.
	var run := _run
	_own = CanvasBackground.new()
	_own.layer = -1
	_own.environment = painting.background.environment
	_stage.add_child(_own)
	_front.add_child(_own.night_sheet)
	_own.fit(canvas, shown, _stage.canvas_transform)
	_own.be_like(painting.background)
	for i in WARM_UP:
		_own.update(CanvasBackground.STEP, 0.0)
		await get_tree().process_frame
		if run != _run or not is_inside_tree(): # Se ha pedido otra
			return
	_draw(size, func(pixels: PackedByteArray) -> void: done.call(pixels))
	await get_tree().process_frame
	await get_tree().process_frame
	if run == _run:
		_drop_own()


func _draw(size: Vector2i, done: Callable) -> void:
	_stage.render_target_update_mode = SubViewport.UPDATE_ONCE
	_print.render_target_update_mode = SubViewport.UPDATE_ONCE
	RenderingServer.frame_post_draw.connect(_read.bind(size, done), CONNECT_ONE_SHOT)


func _drop_own() -> void:
	if _own != null:
		_own.night_sheet.queue_free()
		_own.queue_free()
		_own = null


## Lo que se ve en la miniatura, en unidades de la obra: su misma forma, con sitio para los márgenes.
static func framed(canvas: Vector2, room: Vector2) -> Vector2:
	var whole := (canvas + 2.0 * room) / canvas
	return canvas * maxf(whole.x, whole.y)


static func size_of(canvas: Vector2) -> Vector2i:
	return Vector2i((canvas * LONG_SIDE / maxf(canvas.x, canvas.y)).round())


## Desde cualquier hilo.
static func compress(pixels: PackedByteArray, canvas: Vector2) -> PackedByteArray:
	var size := size_of(canvas) * DETAIL
	if pixels.size() != 4 * size.x * size.y:
		return []
	var image := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, pixels)
	image.convert(Image.FORMAT_RGB8)
	image.resize(image.get_width() / DETAIL, image.get_height() / DETAIL, Image.INTERPOLATE_BILINEAR) # Justo la mitad: la media de cada cuatro
	return image.save_webp_to_buffer(true, QUALITY)


func _read(_size: Vector2i, done: Callable) -> void:
	var device := RenderingServer.get_rendering_device()
	if device == null: # Sin ventana
		done.call(PackedByteArray())
		return
	var texture := RenderingServer.texture_get_rd_texture(_print.get_texture().get_rid())
	if device.texture_get_data_async(texture, 0, done) != OK:
		done.call(PackedByteArray())
