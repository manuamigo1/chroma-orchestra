extends SceneTree
## La app de verdad, con su puente, su ventana y la gráfica: pinta una pieza corta, la vuelve a ver, la recorre y la guarda
## en vídeo. En silencio: el altavoz está apagado, y el vídeo tiene que llevar su música igual.
## godot --path godot --script res://tests/video_check.gd -- --out=<vídeo.mp4> [--shots=<carpeta>]
## Deja al lado un .txt con lo que se dibujó, para `video_writer_test ver <vídeo> <texto>`.

const Quiet := preload("res://tests/quiet.gd")
const Replay := preload("res://scripts/replay.gd")
const Papers := preload("res://scripts/papers.gd")
const Film := preload("res://scripts/film.gd")
const Bow := preload("res://scripts/bow.gd")
const Brushes := preload("res://scripts/brushes.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")

const SIZE := Vector2i(1152, 648)
const GRID := Vector2i(16, 9)
# Inventada: una A en La menor y una B en Fa mayor. Corta, para que lo que se pinta en la primera A vuelva en el vídeo.
const SCENE := """chroma-scene 1
name Folk - Minor Prog 1
mode AMinor
bpm 116
form A B
section A
chord 4 9 9 0 4 9
chord 4 5 5 5 9 0
section B
chord 4 5 5 5 9 0
chord 4 7 7 7 11 2
"""

var _failures := 0
var _canvas: Node2D
var _audio: Node
var _out := ""
var _shots := ""
var _last := PackedByteArray() # El último fotograma que dio la gráfica


func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--out="):
			_out = argument.trim_prefix("--out=")
		elif argument.begins_with("--shots="):
			_shots = argument.trim_prefix("--shots=")
	if _out.is_empty() or DisplayServer.get_name() == "headless":
		push_error("Hace falta una ventana y --out=<vídeo.mp4>")
		quit(1)
		return
	root.size = SIZE
	await _open_app()
	await _paint()
	await _watch()
	await _film()
	await _close_while_filming()
	print("TODO CORRECTO" if _failures == 0 else "HAY FALLOS")
	quit(0 if _failures == 0 else 1)


func _open_app() -> void:
	var folder := OS.get_user_data_dir().path_join("escenas_de_video_%d" % OS.get_process_id())
	var memory := folder + ".cfg"
	DirAccess.make_dir_absolute(folder)
	FileAccess.open(folder.path_join("una.chroma-scene"), FileAccess.WRITE).store_string(SCENE)
	_canvas = Quiet.canvas()
	_canvas.scenes_folder = folder
	_canvas.memory_path = memory
	_canvas.works_folder = "" # Nunca la del usuario
	_canvas.show_welcome = false
	root.add_child(_canvas)
	await _frames(3)
	DirAccess.remove_absolute(folder.path_join("una.chroma-scene"))
	DirAccess.remove_absolute(folder)
	_audio = _canvas.get_node("AudioBridge")
	_check(_canvas._biomes.size() == 6 and _canvas._biomes[5].title == "Folk", "La escena de la prueba se carga")
	_canvas._on_biome_chosen(_canvas._biomes[5]) # Con el lienzo vacío entra sin sonar
	await _seconds(0.6)
	if FileAccess.file_exists(memory):
		DirAccess.remove_absolute(memory)
	_check(_audio.get_active_scene() == 5, "  y entra")


func _paint() -> void:
	_pick(0, 0)
	_canvas._touches[0] = Brushes.Touch.BOW
	await _draw(func(t: float) -> Vector2: return Vector2(90 + 960 * t, 540 + 34 * sin(TAU * t)), 0.75, 1.5)
	_canvas._touches[0] = Brushes.Touch.LOOP
	_pick(1, 6)
	_canvas._touches[Brushes.WATERCOLOR] = Brushes.Touch.BOW
	await _draw(func(t: float) -> Vector2: return Vector2(180 + 420 * t, 330 - 70 * sin(PI * t)), 0.8, 1.1)
	_canvas._touches[Brushes.WATERCOLOR] = Brushes.Touch.LOOP
	_canvas._set_land(true)
	await _draw(func(t: float) -> Vector2: return Vector2(60 + 1030 * t, 470 - 50 * sin(1.4 * PI * t)), 0.7, 0.7)
	_canvas._set_land(false)
	_canvas._fold = 4
	_pick(3, 7)
	await _draw(func(t: float) -> Vector2: return Vector2(640 + 210 * t, 250 - 130 * t + 34 * sin(9 * t)), 0.6, 0.8)
	_canvas._fold = 1
	_pick(2, 8)
	_canvas._touches[Brushes.PENCIL] = Brushes.Touch.BOW
	await _draw(func(t: float) -> Vector2: return Vector2(700 + 330 * t, 150 + 38 * sin(12 * t)), 0.65, 1.1)
	_canvas._touches[Brushes.PENCIL] = Brushes.Touch.LOOP
	_canvas._set_shades(true)
	await _draw(func(t: float) -> Vector2: return Vector2(200 + 380 * t, 330 - 70 * sin(PI * t)), 0.85, 0.7)
	_canvas._set_shades(false)
	_pick(3, 14)
	await _draw(func(t: float) -> Vector2: return Vector2(330 + 300 * t, 120 + 46 * cos(7 * t)), 0.6, 0.8)
	_canvas._touches[Brushes.DROPS] = Brushes.Touch.PLUCK
	_pick(Brushes.DROPS, 8)
	await _draw(func(t: float) -> Vector2: return Vector2(760 + 300 * t, 560 - 200 * t), 0.75, 0.5)
	_canvas._touches[Brushes.DROPS] = Brushes.Touch.LOOP
	_canvas._change_paper(Papers.NIGHT, 0, Vector2(860, 200))
	await _seconds(0.5)
	_check(_canvas._painting.strokes.size() == 6 and _canvas.tape.takes.size() >= 8, "La pieza esta pintada")


func _watch() -> void:
	var replay: Replay = _canvas.get_node("Replay")
	var beat: float = _audio.get_clock_beat()
	_press(_canvas.get_node("%Toolbar").get_node("%ReplayButton"))
	await _wait(func() -> bool: return replay.is_ready, 10.0)
	_check(replay.is_ready and replay.duration > 15.0 and _canvas._painting.background.asleep == false, "La repeticion se escribe (%.1f s)" % replay.duration)
	var began := Time.get_ticks_usec()
	var from := replay.time
	await _seconds(2.5)
	var ran := replay.time - from
	var lasted := (Time.get_ticks_usec() - began) * 1.0e-6
	_check(replay.playing and absf(ran - lasted) < 0.12, "  y va a su paso, con la tarjeta de sonido (%.2f s en %.2f)" % [ran, lasted])
	await _shot("tira_dia")

	# De una punta a otra con el lápiz, y vuelta.
	var strip: Control = _canvas.get_node("%TimelineStrip")
	var slowest := 0.0
	var arrived := 0
	replay.begin_drag(0.0)
	for i in 120:
		replay.drag_to(replay.duration * (0.5 - 0.5 * cos(TAU * i / 119.0)))
		var before := Time.get_ticks_usec()
		await _frames(1)
		slowest = maxf(slowest, (Time.get_ticks_usec() - before) * 0.001)
		arrived += int(replay.has_arrived)
	_check(arrived > 80 and slowest < 120.0, "Recorrerla no se atasca (%d de 120 al momento; el peor fotograma, %.0f ms)" % [arrived, slowest])
	for part: Array in [[0.3, "tira_b"], [0.45, "tira_arco"], [1.0, "tira_noche"]]:
		replay.drag_to(replay.duration * part[0])
		await _seconds(0.3)
		await _shot(part[1])
	replay.end_drag()
	_check(strip.visible and _audio.get_clock_beat() - beat < 0.05, "El motor en vivo no se ha movido (%.3f beats)" % (_audio.get_clock_beat() - beat))


func _film() -> void:
	var replay: Replay = _canvas.get_node("Replay")
	var film := replay.film
	film.read_frame = func(texture: ViewportTexture, done: Callable) -> void:
			film._read_from_gpu(texture, func(bytes: PackedByteArray) -> void:
					_last = bytes
					done.call(bytes))
	_canvas.choose_file = func(_suggested: String, done: Callable) -> void: done.call(_out)
	var vsync := DisplayServer.window_get_vsync_mode()
	var began := Time.get_ticks_usec()
	_press(_canvas.get_node("%TimelineStrip").get_node("%FilmButton"))
	_check(film.is_running and film.size == Vector2i(1920, 1080), "Guardar video empieza")
	var worst := 0.0
	var shots := _shots
	var while_minimized := 0.0
	var walked := Vector2(INF, -INF) # El recorrido del arco, en px de la pincelada, y cuántos beats se ha visto
	var seen_at := Vector2(INF, -INF) # beats de la pieza; y el último, contado desde que le tocó
	var latest := 0.0
	var bow := {}
	var pictured := false
	var bristled := {} # Los beats en los que el barrido de arpa se ve erizado; y si ya hay un fotograma de él
	var bristling := false
	while film.is_running:
		var before := Time.get_ticks_usec()
		await _frames(1)
		worst = maxf(worst, (Time.get_ticks_usec() - before) * 0.001)
		if film.is_running and not film._painting.strokes.is_empty():
			var light: Node2D = film._painting.strokes[0]._light
			var passing: Variant = light.get_instance_shader_parameter(&"passing")
			if passing != null and passing.z > 0.5 and passing.x > 0.3:
				var head: float = light.get_instance_shader_parameter(&"trail").x
				walked = Vector2(minf(walked.x, head), maxf(walked.y, head))
				seen_at = Vector2(minf(seen_at.x, film._deaf.beat), maxf(seen_at.y, film._deaf.beat))
				bow = film._painting.strokes[0].bow
				latest = maxf(latest, fposmod(film._deaf.beat - bow.beat + 0.1, 4.0) - 0.1)
				if head > 500.0 and not pictured and not shots.is_empty():
					pictured = true
					Image.create_from_data(film.size.x, film.size.y, false, Image.FORMAT_RGBA8, _last).save_png(shots.path_join("fotograma_arco.png"))
			var loose: MusicalStroke = film._painting.strokes[-1]
			var chime: Variant = loose._light.get_instance_shader_parameter(&"chime") if loose.is_plucked else null
			if chime != null and chime.y > 0.5:
				bristled[int(film._deaf.beat)] = true
				if chime.x > 0.3 and film._deaf.beat - loose.bow_down > 12.0 and not bristling and not shots.is_empty():
					bristling = true
					Image.create_from_data(film.size.x, film.size.y, false, Image.FORMAT_RGBA8, _last).save_png(shots.path_join("fotograma_puas.png"))
		if film.progress() > 0.5 and not _shots.is_empty():
			await _shot("tira_guardando")
			_shots = ""
		# Minimizada un rato, Godot deja de dibujar por su cuenta; el vídeo no puede notarlo.
		var minimized := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MINIMIZED
		if film.progress() > 0.6 and film.progress() < 0.8 and not minimized:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MINIMIZED)
		elif film.progress() >= 0.8 and minimized:
			while_minimized = film.progress()
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		if Time.get_ticks_usec() - began > 90.0e6:
			film.cancel()
	_check(_audio.get_video_state() == Film.State.DONE, "  y acaba: %d fotogramas en %.1f s; la app no se para mas de %.0f ms" % [film.frames, (Time.get_ticks_usec() - began) * 1.0e-6, worst])
	_check(walked.x < 250.0 and walked.y > 800.0 and seen_at.x > bow.beat + 3.9 and seen_at.y > 40.0 and latest < Bow.length(bow) + 0.5, "  con el arco recorrido entero en cada compas (de %.0f a %.0f px; beats %.1f a %.1f, y nunca pasados %.1f de los %.1f que dura)" % [walked.x, walked.y, seen_at.x, seen_at.y, latest, Bow.length(bow)])
	_check(bristled.size() >= 4 and bristled.keys().max() - bristled.keys().min() >= 15, "  y las gotas sueltas, erizadas al pintarlas y al volver (beats %s)" % [bristled.keys()])
	_check(while_minimized >= 0.8, "  tambien con la ventana minimizada")
	_check(FileAccess.file_exists(_out) and not FileAccess.file_exists(_out + ".parte") and DisplayServer.window_get_vsync_mode() == vsync, "  con su archivo, sin restos y con la pantalla como estaba")
	_write_grid(film.size, film.frames / 30.0)

	# Otro, dejado a medias al volver al lienzo.
	var other := _out.get_basename() + "_a_medias.mp4"
	_canvas.choose_file = func(_suggested: String, done: Callable) -> void: done.call(other)
	_press(_canvas.get_node("%TimelineStrip").get_node("%FilmButton"))
	await _wait(func() -> bool: return film.progress() > 0.03, 20.0)
	var partial := FileAccess.file_exists(other + ".parte")
	var takes: int = _canvas.tape.takes.size()
	_press(_canvas.get_node("%TimelineStrip").get_node("%BackButton"))
	await _wait(func() -> bool: return not FileAccess.file_exists(other + ".parte"), 5.0)
	_check(partial and not FileAccess.file_exists(other) and not FileAccess.file_exists(other + ".parte"), "Volver al lienzo a medias no deja nada")
	var beat: float = _audio.get_clock_beat()
	await _seconds(0.5)
	_shots = shots
	await _shot("vivo_noche")
	_check(_canvas._painting.visible and _audio.get_clock_beat() > beat and _canvas.tape.takes.size() == takes, "  y el lienzo vivo sigue donde estaba")


## Salir de la app a medias. Lo que quede en el disco lo mira quien lanza la prueba: no tiene que haber ningún .parte.
func _close_while_filming() -> void:
	var replay: Replay = _canvas.get_node("Replay")
	_press(_canvas.get_node("%Toolbar").get_node("%ReplayButton"))
	await _wait(func() -> bool: return replay.is_ready, 10.0)
	_press(_canvas.get_node("%TimelineStrip").get_node("%FilmButton"))
	await _wait(func() -> bool: return replay.film.progress() > 0.03, 20.0)
	_check(replay.film.is_running, "La app se cierra guardando otro")


func _write_grid(size: Vector2i, seconds: float) -> void:
	var file := FileAccess.open(_out.get_basename() + ".txt", FileAccess.WRITE)
	file.store_line("%f %d %d" % [seconds, size.x, size.y])
	for row in GRID.y:
		for column in GRID.x:
			var sum := 0.0
			var count := 0
			for y in range(row * size.y / GRID.y, (row + 1) * size.y / GRID.y, 4):
				for x in range(column * size.x / GRID.x, (column + 1) * size.x / GRID.x, 4):
					var at := 4 * (y * size.x + x)
					sum += 0.2126 * _last[at] + 0.7152 * _last[at + 1] + 0.0722 * _last[at + 2]
					count += 1
			file.store_line("%f" % (16.0 + 219.0 / 255.0 * sum / count))


# --- El lápiz -----------------------------------------------------------------------------


func _pick(brush: int, pigment: int) -> void:
	_canvas._on_brush_selected(brush)
	_canvas._pigments[brush] = pigment


## Un trazo a la velocidad de una mano, con la presión de un trazo de verdad.
func _draw(path: Callable, pressure: float, seconds: float) -> void:
	_button(path.call(0.0), true)
	var began := Time.get_ticks_usec()
	var t := 0.0
	while t < 1.0:
		await _frames(1)
		t = minf((Time.get_ticks_usec() - began) * 1.0e-6 / seconds, 1.0)
		_motion(path.call(t), pressure * (0.35 + 0.65 * sin(PI * clampf(t, 0.05, 0.95))))
	_button(path.call(1.0), false)
	await _seconds(0.35)


func _button(pos: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = pos
	event.global_position = pos
	root.push_input(event, true)


func _motion(pos: Vector2, pressure: float) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.global_position = pos
	event.pressure = pressure
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event, true)


func _press(button: Button) -> void:
	if button.disabled:
		_check(false, "El boton %s esta encendido" % button.name)
	button.pressed.emit()


func _frames(count: int) -> void:
	for i in count:
		await process_frame


func _seconds(duration: float) -> void:
	await create_timer(duration).timeout


func _wait(ready_now: Callable, limit: float) -> void:
	var began := Time.get_ticks_usec()
	while not ready_now.call() and Time.get_ticks_usec() - began < 1.0e6 * limit:
		await process_frame


func _shot(label: String) -> void:
	if _shots.is_empty():
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if root.use_hdr_2d:
		image.convert(Image.FORMAT_RGBAH)
		image.linear_to_srgb()
	image.convert(Image.FORMAT_RGBA8)
	image.save_png(_shots.path_join(label + ".png"))


func _check(ok: bool, label: String) -> void:
	print("[%s] %s" % [" OK " if ok else "FALLO", label])
	if not ok:
		_failures += 1
