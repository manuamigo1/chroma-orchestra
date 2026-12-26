extends Node
## La miniatura de la obra: los mismos trazos del lienzo vistos desde otra ventana, más pequeña y sin barra ni cursor. Solo
## se dibuja cuando se pide, un fotograma, y se lee de la gráfica sin que nadie espere.

const Painting := preload("res://scripts/painting.gd")
const Papers := preload("res://scripts/papers.gd")
const CanvasBackground := preload("res://scripts/canvas_background.gd")

const LONG_SIDE := 640 # px
const DETAIL := 2 # Se dibuja más grande y se reduce: los hilos no se rompen
const QUALITY := 0.82

var _print := SubViewport.new() # En 8 bits, que es la que se lee
var _stage := SubViewport.new()
var _behind := CanvasLayer.new()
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
	_print.add_child(_stage) # Dentro: así se pinta siempre antes
	_sheet.material = ShaderMaterial.new()
	_sheet.material.shader = preload("res://shaders/film.gdshader")
	Papers.dress_noise(_sheet.material)
	_print.add_child(_sheet)
	add_child(_print)


## `done` recibe los píxeles, para compress(); vacíos si la gráfica no los da.
func ask(painting: Painting, done: Callable) -> void:
	var canvas := painting.get_viewport_rect().size
	var size := size_of(canvas) * DETAIL
	_stage.world_2d = painting.get_viewport().find_world_2d()
	_stage.size = size
	_stage.size_2d_override = Vector2i(canvas)
	_print.size = size
	_sheet.size = size
	_sheet.material.set_shader_parameter("stage", _stage.get_texture())
	for old in _behind.get_children():
		old.free()
	_behind.add_child(painting.background.copy_day_sheet())
	_stage.render_target_update_mode = SubViewport.UPDATE_ONCE
	_print.render_target_update_mode = SubViewport.UPDATE_ONCE
	RenderingServer.frame_post_draw.connect(_read.bind(size, done), CONNECT_ONE_SHOT)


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
