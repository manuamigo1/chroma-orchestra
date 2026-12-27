extends SceneTree
## Pinta «La gran ola» (great_wave.gd) y la guarda como una obra más, con su música y su vídeo. En dos pasadas:
##   godot --headless --path godot --script res://tests/great_wave_make.gd -- --out=<carpeta>      la obra y el .wav
##   godot --path godot --script res://tests/great_wave_make.gd -- --out=<carpeta>                 la miniatura y el .mp4
## La segunda necesita ventana y la obra de la primera. Con --look no guarda nada: solo deja capturas en la carpeta.
## Con --install, la segunda deja además la obra, ya con su miniatura, en la última hoja del cuaderno (Notebook.CLASSICS).
## Siempre en silencio y sin tocar las obras del usuario.

const Quiet := preload("res://tests/quiet.gd")
const GreatWave := preload("res://scripts/great_wave.gd")
const ScorePainter := preload("res://scripts/score_painter.gd")
const Painting := preload("res://scripts/painting.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const Replay := preload("res://scripts/replay.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const Tape := preload("res://scripts/tape.gd")
const Work := preload("res://scripts/work.gd")
const WorkFile := preload("res://scripts/work_file.gd")
const Notebook := preload("res://ui/notebook.gd")
const WorkCover := preload("res://scripts/work_cover.gd")

const STEP := 1.0 / 60.0 # s: el paso de la mano
const REPLAY_STEP := 1.0 / 30.0 # El de replay.gd: así la partitura es la misma que la del vídeo
const VARIATION := 1831 # La semilla con la que improvisan el arpa y la celesta

var _failures := 0
var _out := ""
var _look := false
var _install := false


func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--out="):
			_out = argument.trim_prefix("--out=").path_join("gran_ola")
		_look = _look or argument == "--look"
		_install = _install or argument == "--install"
	if _out.is_empty():
		push_error("Hace falta --out=<carpeta>")
		quit(1)
		return
	root.size = GreatWave.CANVAS
	if DisplayServer.get_name() == "headless":
		await _paint()
	else:
		await _show()
	print("TODO CORRECTO" if _failures == 0 else "HAY FALLOS")
	quit(0 if _failures == 0 else 1)


## La obra, a ciegas y más deprisa que la música.
func _paint() -> void:
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	audio.set_variation_seed(VARIATION)
	var piece: Dictionary = audio.load_scene(FileAccess.get_file_as_string(GreatWave.PIECE))
	var biome := SceneLibrary.wearing(GreatWave.BIOME, [])
	var score: Node = audio.new_score()
	root.add_child(score)
	var painting := await _blank(score, biome)
	var tape := Tape.new()
	tape.seed_value = VARIATION
	GreatWave.prepare(painting, tape, piece)
	var painter := GreatWave.painter(audio.get_scene_notes(piece.id))
	while not painter.paint_to(painting, score.get_clock_beat()) and score.get_clock_beat() < piece.beats:
		painting.advance(STEP)
		score.advance(STEP)
	print("Pintada: %d trazos, %d formas, %d capas; el ultimo gesto acaba en el beat %.2f" % [painting.strokes.size(),
			painting.landscape.shapes.size(), painting.pool.layers.size(), tape.takes[-1].end])
	_check(painting.strokes.size() + painting.landscape.shapes.size() == painter.gestures.size(), "Cada gesto deja su trazo o su forma")
	_check(tape.takes[-1].end <= GreatWave.LAST_BEAT, "Todo esta pintado a tiempo")

	var levels := painting.levels
	var file := Work.capture(painting, tape, audio, {piece.id: biome}, piece.id, levels)
	file.head.born = file.head.saved
	file.head.title = "La gran ola de Kanagawa"
	file.head.author = "Hokusai, con música de Chopin"
	_check(_write(file), "Obra guardada")
	await _record(audio, piece, biome, painting)


## La música sale de la cinta guardada, igual que «Volver a ver».
func _record(audio: Node, piece: Dictionary, biome: SceneLibrary.Biome, made: Painting) -> void:
	var file: WorkFile = WorkFile.read(_out + ".chroma-obra")
	var tape := Tape.new()
	tape.takes = Work.takes_of(file, PackedInt32Array([piece.id]), {piece.id: biome})
	var reel := tape.reel({piece.id: piece.beats}, {piece.id: piece})
	_check(reel.beats == piece.beats, "La repeticion dura una vuelta de la pieza (%.0f beats)" % reel.beats)
	var score: Node = audio.new_score()
	root.add_child(score)
	var painting := await _blank(score, biome)
	reel.open(painting)
	while score.get_clock_beat() < reel.beats:
		reel.play_to(painting, score.get_clock_beat())
		painting.advance(REPLAY_STEP)
		score.advance(REPLAY_STEP)
	score.finish(reel.beats)
	_check(painting.outline() == made.outline(), "Repetida, es la misma obra")
	_check(audio.start_score_export(score, _out + ".wav"), "La musica se empieza a guardar (%.1f s)" % score.get_duration())
	while audio.get_export_state() == 1:
		await process_frame
	_check(audio.get_export_state() == 2, "  y se guarda")


func _blank(score: Node, biome: SceneLibrary.Biome) -> Painting:
	var painting := Replay.new_painting(score, MusicalStroke.Pace.BLIND, biome, GreatWave.CANVAS, GreatWave.CANVAS)
	root.add_child(painting.get_parent())
	await process_frame # Recién arrancada, la app aún no ha montado nada
	return painting


func _write(file: WorkFile) -> bool:
	return ClassDB.class_call_static("SafeFile", "write", _out + "." + WorkFile.EXTENSION, file.to_bytes())


## La app de verdad la abre, le hace la miniatura y la guarda en vídeo.
func _show() -> void:
	var canvas := Quiet.canvas()
	canvas.scenes_folder = ""
	canvas.memory_path = OS.get_user_data_dir().path_join("gran_ola_%d.cfg" % OS.get_process_id())
	canvas.works_folder = "" # Nunca la del usuario
	canvas.show_welcome = false
	root.add_child(canvas)
	await _frames(3)
	var path := _out + "." + WorkFile.EXTENSION
	_check(canvas.open_work(path), "La obra se abre")
	await _seconds(1.5)
	if _look:
		await _shots(canvas)
		return
	var file: WorkFile = WorkFile.read(path)
	var pixels := [PackedByteArray()]
	canvas._keeper.take_cover.call(func(bytes: PackedByteArray) -> void: pixels[0] = bytes)
	await _wait(func() -> bool: return not pixels[0].is_empty(), 5.0)
	file.view = WorkCover.compress(pixels[0], Vector2(GreatWave.CANVAS))
	_check(not file.view.is_empty() and _write(file), "Miniatura guardada (%d kB)" % (file.view.size() / 1024))
	if _install:
		DirAccess.make_dir_absolute(Notebook.CLASSICS)
		_check(DirAccess.copy_absolute(path, Notebook.CLASSICS.path_join("gran_ola." + WorkFile.EXTENSION)) == OK, "  y puesta en el cuaderno")

	var replay := await _replay(canvas)
	_check(replay.is_ready and not replay.has_diverged, "La repeticion da la misma obra")
	replay.toggle_playing()
	var began := Time.get_ticks_msec()
	canvas.choose_file = func(_suggested: String, done: Callable) -> void: done.call(_out + ".mp4")
	canvas.get_node("%TimelineStrip").get_node("%FilmButton").pressed.emit()
	_check(replay.film.is_running, "El video se empieza a guardar (%.1f s)" % replay.duration)
	while replay.film.is_running:
		await _frames(1)
	_check(canvas.get_node("AudioBridge").get_video_state() == replay.film.State.DONE and FileAccess.file_exists(_out + ".mp4"),
			"  y se guarda (%d fotogramas en %.0f s)" % [replay.film.frames, (Time.get_ticks_msec() - began) / 1000.0])


func _replay(canvas: Node2D) -> Replay:
	var replay: Replay = canvas.get_node("Replay")
	canvas.get_node("%Toolbar").get_node("%ReplayButton").pressed.emit()
	await _wait(func() -> bool: return replay.is_ready, 60.0)
	return replay


## Cómo va quedando.
func _shots(canvas: Node2D) -> void:
	canvas.get_node("%Toolbar").visible = false
	await _shot("final")
	var replay := await _replay(canvas)
	canvas.get_node("%TimelineStrip").visible = false
	replay.begin_drag(0.0)
	for beat: float in [12.0, 24.0, 40.0, 52.0, 66.0, 76.0]:
		replay.drag_to((beat - 3.0) * 1.25)
		await _seconds(0.7)
		await _shot("beat_%02d" % beat)
	replay.end_drag()


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if root.use_hdr_2d:
		image.convert(Image.FORMAT_RGBAH)
		image.linear_to_srgb()
	image.convert(Image.FORMAT_RGBA8)
	image.save_png("%s_%s.png" % [_out, label])


func _frames(count: int) -> void:
	for i in count:
		await process_frame


func _seconds(duration: float) -> void:
	await create_timer(duration).timeout


func _wait(ready_now: Callable, limit: float) -> void:
	var began := Time.get_ticks_msec()
	while not ready_now.call() and Time.get_ticks_msec() - began < 1000.0 * limit:
		await process_frame


func _check(ok: bool, label: String) -> void:
	print("[%s] %s" % [" OK " if ok else "FALLO", label])
	if not ok:
		_failures += 1
