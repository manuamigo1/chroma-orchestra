extends SceneTree
## Cuánto cuesta guardar y abrir una obra: es una medida, no una comprobación.
## godot --headless --path godot --script res://tests/opening_cost.gd -- --work=larga
## Con --replay mide además lo que se tardaría repitiendo la cinta: en la larga, medio minuto.

const Painting := preload("res://scripts/painting.gd")
const Tape := preload("res://scripts/tape.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const ReplayAudio := preload("res://scripts/replay_audio.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const Brushes := preload("res://scripts/brushes.gd")
const Work := preload("res://scripts/work.gd")
const WorkFile := preload("res://scripts/work_file.gd")
const Snapshot := preload("res://scripts/snapshot.gd")
const FakeAudioBridge := preload("res://tests/fake_audio_bridge.gd")

const SIZE := Vector2i(1152, 648)
const RATE := 200.0 # Muestras por segundo de la Wacom

var _random := RandomNumberGenerator.new()


func _initialize() -> void:
	root.size = SIZE
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_size = SIZE
	await process_frame
	#                     trazos, segundos, borrados y repintados, matices, formas, empujes
	for work: Array in [["normal", 25, 1.5, 5, 8, 6, 4], ["larga", 128, 2.0, 60, 60, 40, 30]]:
		if "--work=" + work[0] in OS.get_cmdline_user_args():
			await _measure(work)
	quit()


func _new_painting(audio: Node, pace: MusicalStroke.Pace) -> Painting:
	var painting: Painting = load("res://scenes/painting.tscn").instantiate()
	var bridge := FakeAudioBridge.new()
	root.add_child(bridge)
	painting.home = SceneLibrary.load_all(bridge, "")[0]
	bridge.queue_free()
	painting.pace = pace
	painting.audio = audio
	root.add_child(painting)
	return painting


func _measure(work: Array) -> void:
	_random.seed = 15
	var deaf := ReplayAudio.new()
	root.add_child(deaf)
	var made := _new_painting(deaf, MusicalStroke.Pace.BLIND)
	var tape := Tape.new()
	made.tape = tape
	made.show_biome(made.home, Vector2.ZERO, true)
	var stroke := func() -> void:
			made.begin_stroke(_random.randi_range(0, 3), _random.randi_range(0, 14), Brushes.Nib.NORMAL, 1, _at(0.0), 0.4)
			made.sound_drawing()
			_move(tape, work[2], func(pos: Vector2, p: float) -> void: made.extend_to(pos, p))
			made.finish_drawing()
	for i in int(work[3]): # Lo que se pinta y se borra también está en la cinta
		_start()
		stroke.call()
		_start()
		made.begin_erase(_at(0.0), 40.0, false)
		_move(tape, 0.8, func(pos: Vector2, _p: float) -> void: made.erase_to(pos, 40.0))
		made.end_erase()
		if made.strokes.size() > 100:
			for old in made.strokes.slice(0, 60):
				made.erase_stroke(old)
			made.erasure = null
	while made.strokes.size() < work[1]:
		_start()
		stroke.call()
	for i in int(work[4]):
		_start()
		made.begin_shade(i % 3, false, _at(0.0), 0.7, 30.0)
		_move(tape, 1.2, func(pos: Vector2, p: float) -> void: made.shade_to(pos, p, 30.0))
		made.end_shade()
	for i in int(work[5]):
		_start()
		made.begin_shape(i % 6, i % 15, Brushes.Nib.NORMAL, 1, _at(0.0), 0.5)
		_move(tape, 1.5, func(pos: Vector2, p: float) -> void: made.extend_to(pos, p))
		made.finish_drawing()
	for i in int(work[6]):
		_start()
		_move(tape, 3.0, func(pos: Vector2, p: float) -> void: tape.push(pos, p, 300.0))
		tape.end_push()
	var samples := 0
	for take in tape.takes:
		samples += take.times.size()
	print("%s: %d tomas, %d muestras, %d trazos vivos" % [work[0], tape.takes.size(), samples, made.strokes.size()])
	if "--replay" in OS.get_cmdline_user_args():
		_redo(tape, deaf)

	# Guardar: lo que nota el lápiz y lo que hace el otro hilo.
	var bridge := FakeAudioBridge.new()
	root.add_child(bridge)
	var biomes := {0: made.home}
	var levels := PackedFloat32Array([1.0, 1.0, 1.0, 1.0, 1.0])
	made.tidy()
	var capture := _timed(func() -> WorkFile: return Work.capture(made, tape, bridge, biomes, 0, levels))
	var pack := _timed(func() -> PackedByteArray: return capture[0].to_bytes())
	var path := OS.get_user_data_dir().path_join("medida_%d.chroma-obra" % OS.get_process_id())
	var write := _timed(func() -> bool: return SafeFile.write(path, pack[0]))
	print("   guardar: %.1f ms en el hilo principal; en el otro, %.0f de comprimir y %.0f de escribir; %.0f KB" % [
			capture[1], pack[1], write[1], pack[0].size() / 1024.0])

	# Abrir: hasta que se puede pintar, y hasta que se ve entera.
	var opened := _new_painting(bridge, MusicalStroke.Pace.LIVE)
	opened.show_biome(opened.home, Vector2.ZERO, true)
	var cover := _timed(func() -> WorkFile: return WorkFile.read(path, true))
	var read := _timed(func() -> WorkFile: return WorkFile.read(path))
	var takes := _timed(func() -> Array: return Work.takes_of(read[0], [0], biomes))
	var put := _timed(func() -> void: Snapshot.put(opened, read[0].state))
	var sound := _timed(func() -> void: opened.sound_all())
	var worst := 0.0
	var frames := 0
	var total := 0.0
	while opened.is_appearing():
		var step := _timed(func() -> void: opened.tidy())
		worst = maxf(worst, step[1])
		total += step[1]
		frames += 1
	print("   abrir: leer %.0f ms, cinta %.0f, trazos %.0f, capas %.1f = %.0f ms; dibujarla, %.0f ms en %d fotogramas (el peor, %.1f); solo la portada, %.2f" % [
			read[1], takes[1], put[1], sound[1], read[1] + takes[1] + put[1] + sound[1], total, frames, worst, cover[1]])
	assert(opened.strokes.size() == made.strokes.size() and opened.outline() == made.outline())
	DirAccess.remove_absolute(path)
	made.free()
	opened.free()
	bridge.free()
	deaf.free()
	await process_frame


func _timed(what: Callable) -> Array:
	var began := Time.get_ticks_usec()
	var result: Variant = what.call()
	return [result, (Time.get_ticks_usec() - began) * 0.001]


## Lo que tardaría si solo hubiera cinta.
func _redo(tape: Tape, deaf: Node) -> void:
	var began := Time.get_ticks_usec()
	var again := _new_painting(deaf, MusicalStroke.Pace.BLIND)
	var reel := tape.reel({})
	reel.open(again)
	for step: Array in reel._steps:
		reel.play_to(again, step[0])
	again.tidy()
	print("   repitiendo la cinta: %.0f ms" % ((Time.get_ticks_usec() - began) * 0.001))
	again.free()


var _from := Vector2.ZERO
var _way := 0.0
var _curl := 0.0


func _start() -> void:
	_from = Vector2(_random.randf_range(80, SIZE.x - 80), _random.randf_range(60, SIZE.y - 60))
	_way = _random.randf_range(0.0, TAU)
	_curl = _random.randf_range(-3.0, 3.0)


func _at(t: float) -> Vector2:
	return (_from + Vector2.from_angle(_way + _curl * t) * 420.0 * t).clamp(Vector2.ZERO, Vector2(SIZE))


func _move(tape: Tape, seconds: float, to: Callable) -> void:
	for i in range(1, int(seconds * RATE)):
		if i % 3 == 0: # Las muestras de un mismo fotograma comparten el instante
			tape.beat += 2.0 * 3.0 / RATE
		to.call(_at(i / RATE), 0.55 + 0.35 * sin(i * 0.05))
