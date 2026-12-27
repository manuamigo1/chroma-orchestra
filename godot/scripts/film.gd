extends Node
## Guarda la repetición en un .mp4: otra obra, sin barra ni cursor, que avanza justo un fotograma cada vez. La tarjeta
## gráfica la dibuja y la devuelve cuando puede, sin que nadie espere; de codificarla y de ponerle el sonido se ocupa el
## hilo de VideoExport.

const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const Painting := preload("res://scripts/painting.gd")
const Reel := preload("res://scripts/reel.gd")
const ReplayAudio := preload("res://scripts/replay_audio.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const Papers := preload("res://scripts/papers.gd")

const LONG_SIDE := 1920 # px
const FPS := 30
const STEP := 1.0 / FPS
const WARM_UP := 3 # Fotogramas que no se guardan: los fondos y los shaders tienen que estar listos
const IN_FLIGHT := 4 # Pedidos a la gráfica o esperando sitio en la cola
const FASTEST := 120 # Fotogramas por segundo de la app mientras guarda, sin esperar a la pantalla

enum State { IDLE, RUNNING, DONE, FAILED } ## Como AudioBridge.get_video_state()

signal ended(ok: bool) ## No, si se ha cancelado

var is_running := false
var frames := 0 ## Los que tendrá
var size := Vector2i.ZERO
## Pide el fotograma recién dibujado: (textura, a quién darle los bytes). Los tests sin ventana la sustituyen.
var read_frame: Callable = _read_from_gpu

var _audio: Node
var _score: Node
var _reel: Reel
var _deaf: ReplayAudio
var _painting: Painting
var _stage: SubViewport
var _print: SubViewport # La copia en 8 bits, que es la que se lee
var _warm := 0
var _drawn := 0
var _pushed := 0
var _waiting: Array[PackedByteArray] = []
var _run := 0 # Para no hacer caso de lo que llegue de una guardada anterior
var _vsync := DisplayServer.VSYNC_ENABLED
var _max_fps := 0


## Las medidas de un vídeo de este lienzo: su misma proporción, y pares.
static func size_of(canvas: Vector2i) -> Vector2i:
	var scale := float(LONG_SIDE) / maxi(canvas.x, canvas.y)
	return Vector2i((Vector2(canvas) * scale * 0.5).round()) * 2


## `score` tiene que durar lo que dure la película. `room`, lo pintado en los márgenes (Painting.room): entra también, sin cambiar
## las medidas del vídeo.
func start(path: String, reel: Reel, score: Node, audio: Node, home: SceneLibrary.Biome, canvas: Vector2i, room := Vector2.ZERO) -> bool:
	size = size_of(canvas)
	if is_running or not audio.start_video(score, path, size.x, size.y):
		return false
	is_running = true
	_run += 1
	_audio = audio
	_score = score
	_reel = reel
	frames = ceili(score.get_duration() * FPS - 1.0e-6)
	_warm = WARM_UP
	_drawn = 0
	_pushed = 0
	_waiting.clear()

	_deaf = ReplayAudio.new()
	add_child(_deaf)
	_painting = preload("res://scripts/replay.gd").new_painting(_deaf, MusicalStroke.Pace.STEPS, home, size, canvas)
	_stage = _painting.get_parent()
	_print = SubViewport.new()
	_print.disable_3d = true
	_print.gui_disable_input = true
	_print.size = size
	_print.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_print)
	_print.add_child(_stage) # Dentro: así se pinta siempre antes
	var sheet := ColorRect.new()
	sheet.size = size
	sheet.material = ShaderMaterial.new()
	sheet.material.shader = preload("res://shaders/film.gdshader")
	Papers.dress_noise(sheet.material)
	sheet.material.set_shader_parameter("stage", _stage.get_texture())
	_print.add_child(sheet)
	_painting.frame(canvas, room)
	reel.open(_painting)

	_vsync = DisplayServer.window_get_vsync_mode()
	_max_fps = Engine.max_fps
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = FASTEST
	return true


## Lo que lleva hecho, en [0, 1].
func progress() -> float:
	return float(_pushed) / maxi(frames, 1)


func cancel() -> void:
	if is_running:
		_audio.cancel_video()
		_stop()


## Una vez por fotograma de la app: entrega los que hayan llegado y dibuja el siguiente.
func update() -> void:
	if not is_running:
		return
	var state: int = _audio.get_video_state()
	if state != State.RUNNING:
		_stop()
		ended.emit(state == State.DONE)
		return
	while not _waiting.is_empty() and _audio.has_video_room():
		if not _audio.push_video_frame(_waiting[0]):
			break
		_waiting.pop_front()
		_pushed += 1
		if _pushed == frames:
			_audio.finish_video()
	if _drawn < frames and _drawn - _pushed < IN_FLIGHT and _audio.get_replay_ready() >= minf(_drawn * STEP + STEP, _score.get_duration() - STEP):
		_draw_next()


func _draw_next() -> void:
	_deaf.move_to(_drawn * STEP, _score, _audio)
	if _warm == WARM_UP or _warm == 0:
		_reel.play_to(_painting, _deaf.beat)
		_painting.advance(STEP)
		_painting.show_sound(STEP)
	_stage.render_target_update_mode = SubViewport.UPDATE_ONCE
	_print.render_target_update_mode = SubViewport.UPDATE_ONCE
	_warm = maxi(_warm - 1, 0)
	if _warm == 0:
		_drawn += 1
		RenderingServer.frame_post_draw.connect(_ask.bind(_run), CONNECT_ONE_SHOT)
	if not DisplayServer.window_can_draw(): # Minimizada, Godot no dibuja nada
		RenderingServer.force_draw(false)


func _ask(run: int) -> void:
	if run == _run and is_running:
		read_frame.call(_print.get_texture(), _keep.bind(run))


func _keep(rgba: PackedByteArray, run: int) -> void:
	if run != _run or not is_running:
		return
	if rgba.size() != 4 * size.x * size.y: # La gráfica no la ha dado, o en otro formato: mejor ninguno que uno roto
		cancel()
		ended.emit(false)
		return
	_waiting.append(rgba)


func _read_from_gpu(texture: ViewportTexture, done: Callable) -> void:
	var asked := RenderingServer.get_rendering_device().texture_get_data_async(RenderingServer.texture_get_rd_texture(texture.get_rid()), 0, done)
	if asked != OK: # Esperando a la gráfica también sale
		done.call(texture.get_image().get_data())


func _stop() -> void:
	is_running = false
	_run += 1
	_waiting.clear()
	_print.queue_free()
	_deaf.queue_free()
	DisplayServer.window_set_vsync_mode(_vsync)
	Engine.max_fps = _max_fps
