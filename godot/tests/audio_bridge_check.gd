extends SceneTree
## Comprobación automática del puente contra el dispositivo real, siempre en silencio (quiet.gd).
## godot --headless --path godot --script res://tests/audio_bridge_check.gd

const Quiet := preload("res://tests/quiet.gd")

var _failures := 0


func _initialize() -> void:
	_check(ProjectSettings.get_setting("audio/driver/driver") == "Dummy", "Driver de Godot: Dummy")
	_check(ClassDB.class_exists("AudioBridge"), "AudioBridge registrada")
	_check(Quiet.loud_tests().is_empty(), "Ningun test puede sonar por los altavoces %s" % [Quiet.loud_tests()])
	if _failures == 0:
		await _check_bridge()
	print("TODO CORRECTO" if _failures == 0 else "HAY FALLOS")
	quit(0 if _failures == 0 else 1)


func _check_bridge() -> void:
	# Sin tipo estático: así el script compila aunque falte la extensión.
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	_check(audio.start_audio(), "start_audio")
	var layer: int = audio.add_demo_stroke()
	_check(layer == 0, "add_demo_stroke")
	audio.remove_stroke(layer)
	layer = audio.add_demo_stroke()
	_check(layer == 0, "remove_stroke libera la capa")
	audio.clear_strokes()
	for id in 12: # Todas las capas, con los cinco patrones
		_check(audio.add_stroke(id, id % 5, id / 5.5 - 1.0), "add_stroke %d" % id)
		audio.touch_layer(id)
		audio.set_layer_gesture(id, id - 5, id / 11.0, id % 4 == 0, [0.0, 1.0, 2.0, 4.0, 8.0][id % 5], id % 4, id % 3, id % 2 == 0)
		audio.set_layer_mask(id, 0xFFFF0000 if id != 1 else 0xFFFFFFFF)
		audio.set_layer_pan(id, 0.0, id / 11.0)
		audio.update_layer_modulation(id, 0.5, 0.5, 0.0, 0.5, 0.5) # Expresión 0: no suena
	audio.set_layer_sends(0, 1.0, 0.5, 0.2) # Sobre una capa callada
	audio.update_layer_modulation(1, 0.5, 0.0, 0.02, 0.0, 0.0) # Salvo la viola, muy floja

	await create_timer(0.2).timeout
	_check(audio.get_clock_beat() == 0.0, "En Stop el reloj no avanza")
	var silent: PackedFloat32Array = audio.get_layer_levels()
	silent.sort()
	_check(silent.size() == 12 and silent[-1] == 0.0, "  y ninguna capa da señal")

	audio.set_playing(true)
	await create_timer(0.3).timeout
	var from: float = audio.get_clock_beat()
	var begin := Time.get_ticks_usec()
	var peaks := PackedFloat32Array()
	peaks.resize(12)
	while Time.get_ticks_usec() - begin < 2000000:
		await process_frame
		var levels: PackedFloat32Array = audio.get_layer_levels()
		for id in 12:
			peaks[id] = maxf(peaks[id], levels[id])
	var rate: float = (audio.get_clock_beat() - from) / ((Time.get_ticks_usec() - begin) / 1e6)
	var viola := peaks[1]
	peaks[1] = 0.0
	peaks.sort()
	_check(viola > 0.0001 and viola < 0.05 and peaks[-1] < 0.1 * viola,
			"Cada capa cuenta lo que suena ella (%.5f; las calladas, %.5f)" % [viola, peaks[-1]])
	_check(absf(rate - 2.0) < 0.1, "Reloj de audio a 120 BPM (medido: %.1f)" % (rate * 60.0))

	await _check_all_back(audio)
	await _check_scenes(audio)

	audio.stop_audio()
	var stopped: float = audio.get_clock_beat()
	await create_timer(0.1).timeout
	_check(audio.get_clock_beat() == stopped, "stop_audio detiene el reloj")
	audio.free()
	_check_safe_file()
	await _check_export()
	await _check_piece()
	await _check_replay()
	await _check_bows()
	await _check_blown()
	await _check_painted_bow(0, 0)
	await _check_painted_bow(1, 6)
	await _check_painted_bow(2, 8)
	await _check_painted_plucks()
	await _check_plucks()
	await _check_muting()
	await _check_painted_muting()


## La papelera y Deshacer en el mismo instante: doce bajas, doce altas y sus formas. Nada se pierde en la cola.
func _check_all_back(audio: Node) -> void:
	for id in 12:
		audio.remove_stroke(id)
	var back := true
	for id in 12:
		back = audio.add_stroke(id, id % 5, 0.0) and back
	for id in 12:
		audio.set_layer_gesture(id, 0, 0.5)
		audio.set_layer_mask(id, 0xFFFFFFFF)
		audio.update_layer_modulation(id, 0.5, 0.0, 0.5, 0.0, 0.0)
	_check(back, "Doce capas se van y vuelven en el mismo instante")
	var peaks := PackedFloat32Array()
	peaks.resize(12)
	var begin := Time.get_ticks_msec()
	while Time.get_ticks_msec() - begin < 5000:
		await process_frame
		var levels: PackedFloat32Array = audio.get_layer_levels()
		for id in 12:
			peaks[id] = maxf(peaks[id], levels[id])
	var faint := Array(peaks).min() as float
	_check(faint > 0.001, "  y las doce vuelven a sonar (la mas floja, %.4f)" % faint)
	for id in 12:
		audio.update_layer_modulation(id, 0.5, 0.0, 0.0, 0.0, 0.0)


func _check_scenes(audio: Node) -> void:
	var names: Array = audio.get_scenes().map(func(s: Dictionary) -> String: return s.name)
	_check(names == ["Brasas", "Alba", "Bruma", "Marea", "Constelación"], "Las cinco escenas propias")
	_check(audio.get_active_scene() == 0 and audio.get_pending_scene() == -1, "Arranca en Brasas, sin nada en cola")
	_check(audio.load_scene("esto no es una escena").is_empty() and audio.get_scenes().size() == 5,
			"Un archivo que no es una escena se descarta")
	var text := "chroma-scene 1\nname Inventada\nmode CMajor\nbpm 90\nchord 4 0 0 0 4 7\nchord 4 5 5 5 9 0"
	var info: Dictionary = audio.load_scene(text)
	_check(info == {"id": 5, "name": "Inventada", "minor": false, "chords": 2, "form": PackedInt32Array([0]), "bpm": 90.0, "beats": 64.0},
			"load_scene añade una escena, con su tempo y lo que dura la pieza")
	var written: String = audio.get_scene_text(5)
	_check(audio.get_scene_text(0).is_empty() and "Inventada" not in written, "Una escena da su texto, sin el nombre; las propias, no")
	var again: Dictionary = audio.load_scene(written)
	_check(again.get("id") == 6 and again.beats == info.beats and audio.get_scene_text(6) == written, "  y leido otra vez es la misma")
	_check(audio.get_sound_version() >= 1, "El motor dice su version")
	var drawn: int = audio.get_variation_seed()
	audio.set_variation_seed(1234)
	_check(audio.get_variation_seed() == 1234, "Se puede volver a la semilla de una obra")
	audio.set_variation_seed(drawn)
	_check(audio.get_variation_seed() > 0 and audio.get_variation_seed() == audio.get_variation_seed(), "La semilla de la respiracion se puede guardar")

	# Lejos de la frontera, para ver la cola.
	while absf(fposmod(audio.get_clock_beat(), 4.0) - 1.0) > 0.5:
		await process_frame
	audio.set_scene(2)
	audio.set_scene(5)
	await create_timer(0.1).timeout
	_check(audio.get_active_scene() == 0 and audio.get_pending_scene() == 5, "Dos toques: la última espera, la activa sigue")
	var bar := 4.0 * floorf(audio.get_clock_beat() / 4.0) + 4.0
	var deadline := Time.get_ticks_msec() + 5000
	while audio.get_pending_scene() >= 0 and Time.get_ticks_msec() < deadline:
		await process_frame
	var late: float = audio.get_clock_beat() - bar
	_check(audio.get_active_scene() == 5 and late >= 0.0 and late < 0.25, "Entra en la frontera de compás (+%.2f beats)" % late)
	audio.set_playing(false)
	audio.set_scene(2)
	await create_timer(0.1).timeout
	_check(audio.get_active_scene() == 2 and audio.get_pending_scene() == -1, "En pausa entra en el acto")
	await _check_sections(audio)


## Una pieza corta, A A B B de un compás cada una: la sección que da el puente es la que toca por su beat.
func _check_sections(audio: Node) -> void:
	var text := "chroma-scene 1\nname Suite\nmode CMajor\nbpm 180\nsection A\nchord 4 0 0 0 4 7\nsection B\nchord 4 5 5 5 9 0"
	var suite: Dictionary = audio.load_scene(text)
	_check(suite.form == PackedInt32Array([0, 0, 1, 1]) and suite.chords == 1, "Con B y sin orden escrito, A A B B")
	var short: Dictionary = audio.load_scene(text + "\nform A B")
	_check(short.form == PackedInt32Array([0, 1]), "  y si no, el orden escrito")
	_check(audio.get_scenes()[0].form == PackedInt32Array([0]) and audio.get_section() == 0, "Un bucle es siempre A")
	audio.set_scene(suite.id)
	var from := 4.0 * floorf(audio.get_clock_beat() / 4.0) # En pausa entra desde el principio del compás
	audio.set_playing(true)
	var seen := [0, 0]
	var wrong := 0
	var deadline := Time.get_ticks_msec() + 9000
	while audio.get_clock_beat() - from < 18.0 and Time.get_ticks_msec() < deadline:
		await process_frame
		var place := fposmod(audio.get_clock_beat() - from, 16.0)
		var section: int = audio.get_section()
		seen[section] += 1
		if absf(place - 8.0) > 0.2 and place > 0.2 and place < 15.8: # Entre dos lecturas puede pasar un bloque
			wrong += int(section != int(place > 8.0))
	_check(wrong == 0 and mini(seen[0], seen[1]) > 10, "get_section sigue a la pieza (%d y %d lecturas, %d mal)" % [seen[0], seen[1], wrong])
	audio.set_playing(false)


## Un .wav de verdad, con la música en marcha y el altavoz en silencio.
func _check_export() -> void:
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	audio.start_audio()
	var folder := OS.get_temp_dir().path_join("chroma_puente_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("canción.wav")
	_check(not audio.start_export(path), "Sin trazos no hay nada que exportar")
	audio.set_scene(1)
	for role in 5:
		audio.add_stroke(role, role, 0.4 * role - 0.8)
		audio.update_layer_modulation(role, 0.6, 0.35, 0.55, 0.0, 0.0)
		audio.set_instrument_level(role, 1.35 if role == 2 else 1.0)
	audio.set_instrument_level(1, 0.0)
	audio.set_playing(true)
	await create_timer(0.3).timeout
	var from: float = audio.get_clock_beat()
	var begin := Time.get_ticks_usec()
	_check(audio.start_export(path) and not audio.start_export(path), "start_export, de una en una")
	var call := Time.get_ticks_usec() - begin
	var slowest := 0
	var last := Time.get_ticks_usec()
	while audio.get_export_state() == 1 and last - begin < 60000000:
		await process_frame
		slowest = maxi(slowest, Time.get_ticks_usec() - last)
		last = Time.get_ticks_usec()
	var took := (last - begin) / 1e6
	var rate: float = (audio.get_clock_beat() - from) / took
	_check(audio.get_export_state() == 2 and audio.get_export_progress() > 0.99 and call < 30000,
			"  termina en %.1f s; la llamada, %.1f ms; el fotograma mas largo, %.0f ms" % [took, call / 1e3, slowest / 1e3])
	_check(absf(rate - 1.6) < 0.1, "  y el reloj en vivo sigue a su paso (%.2f beats/s)" % rate)
	var bytes := FileAccess.get_file_as_bytes(path)
	_check(bytes.size() == 44 + 6 * 44 * 48000 and bytes.slice(0, 4).get_string_from_ascii() == "RIFF" and bytes.decode_u16(34) == 24,
			"  44 s, estereo, 24 bits")
	var loudest := 0
	for i in range(44, bytes.size() - 6, 6 * 97):
		loudest = maxi(loudest, absi(bytes.decode_s16(i + 1)))
	_check(loudest > 3000 and loudest < 32000, "  con sonido, aunque el altavoz este en silencio (pico %.2f)" % (loudest / 32768.0))

	# Cerrar la app a medias.
	audio.start_export(folder.path_join("2.wav"))
	await create_timer(0.15).timeout
	begin = Time.get_ticks_usec()
	audio.free()
	_check(Time.get_ticks_usec() - begin < 500000 and DirAccess.get_files_at(folder) == PackedStringArray(["canción.wav"]),
			"Cerrar a medias no espera ni deja basura (%.0f ms)" % ((Time.get_ticks_usec() - begin) / 1e3))
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)


## Una pieza escrita paso a paso, como hace la repetición: se oye en lugar del motor, se recorre y se guarda en vídeo.
func _check_replay() -> void:
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	audio.start_audio()
	audio.add_stroke(0, 1, 0.0)
	audio.set_playing(true)
	var short: Dictionary = audio.load_scene("chroma-scene 1\nname Corta\nmode CMajor\nbpm 120\nsection A\nchord 4 0 0 0 4 7\nsection B\nchord 4 5 5 5 9 0\nform A B")
	var score: Node = audio.new_score()
	score.set_scene(short.id)
	var asks := 0
	while score.get_clock_beat() < 15.99:
		if asks == 0 or asks == 60:
			score.add_stroke(asks / 60, asks / 60, 0.0)
		for id in asks / 60 + 1 if asks < 120 else 0:
			score.update_layer_modulation(id, 0.6, 0.2, 0.7, 0.0, 0.0)
		score.advance(1.0 / 30.0)
		asks += 1
	score.finish(16.0)
	_check(asks == 240 and absf(score.get_duration() - 12.0) < 1e-6 and absf(score.beat_at(2.0) - 4.0) < 1e-6 and absf(score.time_at(4.0) - 2.0) < 1e-6,
			"Una partitura a paso fijo: 16 beats y 4 s de cola")
	_check(score.section_at(1.0) == 0 and score.section_at(3.0) == 1 and score.section_at(5.0) == 0 and score.section_at(11.0) == 1, "  sabe en que seccion esta, tambien en la cola")

	await create_timer(0.3).timeout
	_check(audio.open_replay(score), "open_replay")
	await create_timer(0.1).timeout
	var frozen: float = audio.get_clock_beat()
	audio.play_replay(true)
	var begin := Time.get_ticks_usec()
	while audio.get_replay_time() < 1.0 and Time.get_ticks_usec() - begin < 5000000:
		await process_frame
	var took := (Time.get_ticks_usec() - begin) / 1e6
	_check(absf(took - 1.0) < 0.2, "La repeticion lleva el reloj (1 s en %.2f s)" % took)
	_check(audio.get_clock_beat() == frozen, "  con el motor en vivo congelado")
	while audio.get_replay_ready() < 11.99 and Time.get_ticks_usec() - begin < 30000000:
		await process_frame
	var early: PackedFloat32Array = audio.get_replay_levels(1.0)
	var late: PackedFloat32Array = audio.get_replay_levels(4.0)
	_check(audio.get_replay_ready() > 11.99 and early[0] > 0.0 and early[1] == 0.0 and late[1] > 0.0, "  y los niveles de cada momento (%.3f, %.3f)" % [early[0], late[1]])
	audio.play_replay(false)
	audio.seek_replay(7.5)
	await create_timer(0.15).timeout
	_check(absf(audio.get_replay_time() - 7.5) < 0.05, "seek_replay salta a donde se le pide (%.2f)" % audio.get_replay_time())
	audio.close_replay()
	await create_timer(0.3).timeout
	_check(audio.get_clock_beat() > frozen, "close_replay devuelve el motor en marcha")

	if audio.can_write_video():
		await _check_video(audio, score)
	else:
		print("[INFO] Este Windows no trae Media Foundation: sin video")
	score.free()
	audio.free()


func _check_video(audio: Node, score: Node) -> void:
	var folder := OS.get_temp_dir().path_join("chroma_video_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("canción.mp4")
	var image := Image.create_empty(320, 180, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.8, 0.4, 0.2))
	var frame := image.get_data()
	_check(not audio.start_video(score, path, 321, 180), "Un video de medida impar no se admite")
	_check(audio.start_video(score, path, 320, 180) and not audio.start_video(score, path, 320, 180), "start_video, de uno en uno")
	var sent := 0
	while sent < 360 and audio.get_video_state() == 1:
		if not audio.push_video_frame(frame):
			await process_frame
		else:
			sent += 1
	audio.finish_video()
	var begin := Time.get_ticks_msec()
	while audio.get_video_state() == 1 and Time.get_ticks_msec() - begin < 30000:
		await process_frame
	var size := FileAccess.get_file_as_bytes(path).size()
	_check(audio.get_video_state() == 2 and size > 20000 and DirAccess.get_files_at(folder) == PackedStringArray(["canción.mp4"]), "  se guarda entero (%d kB)" % (size / 1000))
	audio.start_video(score, folder.path_join("2.mp4"), 320, 180)
	audio.push_video_frame(frame)
	audio.cancel_video()
	_check(audio.get_video_state() == 0 and DirAccess.get_files_at(folder) == PackedStringArray(["canción.mp4"]), "cancel_video no deja nada")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)


func _check(ok: bool, label: String) -> void:
	print("[%s] %s" % [" OK " if ok else "FALLO", label])
	if not ok:
		_failures += 1


func _check_safe_file() -> void:
	var folder := OS.get_user_data_dir().path_join("archivo_de_prueba_%d ñ" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("obra.chroma-obra")
	_check(SafeFile.write(path, PackedByteArray([1, 2, 3])) and SafeFile.write(path, PackedByteArray([4, 5])) and FileAccess.get_file_as_bytes(path) == PackedByteArray([4, 5]),
			"Un archivo se sustituye entero")
	var held := FileAccess.open(path, FileAccess.READ)
	var could: bool = SafeFile.write(path, PackedByteArray([6]))
	held = null
	_check(FileAccess.get_file_as_bytes(path) == (PackedByteArray([6]) if could else PackedByteArray([4, 5])) and DirAccess.get_files_at(folder).size() == 1,
			"  y si otro lo tiene abierto, queda el nuevo o el anterior, nunca medio")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)


## Una pieza escrita: sus notas, tal como están en el archivo; dónde empieza, y guardarla en .wav desde una repetición.
func _check_piece() -> void:
	const PARTS: Array[String] = ["cello", "viola", "harp", "clarinet", "celesta"]
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	audio.start_audio()
	var text := FileAccess.get_file_as_string("res://pieces/chopin_op28_4.chroma-piece")
	var info: Dictionary = audio.load_scene(text)
	_check(info.beats == 104.0 and Array(info.get("written", [])) == [0, 1, 3] and info.get("opening", 0.0) == 3.0,
			"La pieza dice que papeles estan escritos y donde empieza %s" % [info])
	_check(Array(info.get("cued", [])) == [2, 4], "  y que papeles tienen tramos")
	_check(audio.get_scenes().slice(0, 5).all(func(scene: Dictionary) -> bool: return not scene.has("written") and not scene.has("cued")), "  y las demas escenas, que no lo son")

	var expected := []
	var plays := 0
	var section := 0.0
	var length := 0.0
	for line in text.split("\n"):
		var words := line.strip_edges().split(" ")
		if words[0] == "section" and words[1] == "B":
			section = length
		elif words[0] == "chord":
			length += words[1].to_float()
		elif words[0] == "play":
			plays += 1
		elif words[0] == "note":
			expected.append([PARTS.find(words[1]), section + words[2].to_float(), words[3].to_float(), words[4].to_int()])
	var notes: Array = audio.get_scene_notes(info.id)
	var given := notes.map(func(note: Dictionary) -> Array: return [note.role, note.beat, note.beats, note.midi])
	var in_order := range(1, notes.size()).all(func(i: int) -> bool: return notes[i].beat >= notes[i - 1].beat)
	expected.sort()
	given.sort()
	var exact := given.size() == expected.size()
	for i in given.size() if exact else 0:
		exact = exact and range(4).all(func(part: int) -> bool: return absf(given[i][part] - expected[i][part]) < 1.0e-4)
	_check(notes.size() == 213 and exact and in_order, "Sus %d notas, en su beat, con su altura y en orden" % notes.size())
	var belonging := notes.filter(func(note: Dictionary) -> bool: return note.in_chord).size()
	_check(belonging > 150 and belonging < 213 and notes.all(func(note: Dictionary) -> bool: return note.velocity >= 1 and note.velocity <= 127),
			"  y se sabe cuales son del acorde (%d)" % belonging)

	var kept: String = audio.get_scene_text(info.id)
	_check(kept.count("\nnote ") == 213 and kept.count("\nplay ") == plays and plays == 4 and "name" not in kept, "Escrita en una obra conserva notas y tramos")
	var copy: Dictionary = audio.load_scene(kept)
	_check(copy.id != info.id and audio.get_scene_notes(copy.id) == notes and audio.get_scene_text(copy.id) == kept, "  y releida es la misma")

	audio.set_scene(info.id)
	await create_timer(0.2).timeout
	_check(audio.get_active_scene() == info.id and is_equal_approx(audio.get_clock_beat(), 3.0), "Parado, el reloj espera en la primera nota (%.3f)" % audio.get_clock_beat())

	var score: Node = audio.new_score()
	score.set_scene(info.id)
	_check(is_equal_approx(score.get_clock_beat(), 3.0) and is_equal_approx(score.beat_at(0.0), 3.0), "  y la partitura empieza ahi")
	var folder := OS.get_temp_dir().path_join("chroma_pieza_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("pieza.wav")
	_check(not audio.start_score_export(score, path), "Sin capas no hay nada que exportar")
	for id in 3:
		score.add_stroke(id, [0, 1, 3][id], 0.0)
	while score.get_clock_beat() < 20.0 - 1.0e-6:
		for id in 3:
			score.update_layer_modulation(id, 0.6, 0.3, 0.6, 0.0, 0.0)
		score.advance(1.0 / 30.0)
	score.finish(20.0)
	var lasts: float = score.get_duration()
	_check(absf(lasts - (17.0 * 1.25 + 4.0)) < 0.05, "  dura lo que suena, sin el silencio de antes (%.2f s)" % lasts)
	_check(audio.start_score_export(score, path), "start_score_export")
	var begin := Time.get_ticks_msec()
	while audio.get_export_state() == 1 and Time.get_ticks_msec() - begin < 60000:
		await process_frame
	var bytes := FileAccess.get_file_as_bytes(path)
	_check(audio.get_export_state() == 2 and absf((bytes.size() - 44) / 6.0 / 48000.0 - lasts) < 0.01, "  escribe el .wav entero")
	var loudest := 0
	for i in range(44, 44 + 6 * 12000, 6):
		loudest = maxi(loudest, absi(bytes.decode_s16(i + 1)))
	_check(loudest > 300, "  que suena desde el primer cuarto de segundo (pico %.3f)" % (loudest / 32768.0))
	_check(audio.get_active_scene() == info.id and is_equal_approx(audio.get_clock_beat(), 3.0), "  y el motor en vivo no se entera")
	score.free()

	# Fuera de sus tramos el arpa calla, en la partitura y en el motor, hasta que se la suelta.
	var harp := func(free: bool) -> int:
			var alone: Node = audio.new_score()
			alone.set_scene(info.id)
			if free:
				alone.set_role_cues(2, false)
			alone.add_stroke(0, 2, 0.0)
			while alone.get_clock_beat() < 8.0:
				alone.advance(1.0 / 30.0)
			alone.finish(8.0)
			audio.start_score_export(alone, path)
			while audio.get_export_state() == 1:
				await process_frame
			alone.free()
			return _loudest_in(FileAccess.get_file_as_bytes(path))
	var tied: int = await harp.call(false)
	var loose: int = await harp.call(true)
	_check(tied == 0 and loose > 300, "En una partitura, set_role_cues suelta al arpa (picos %d y %d)" % [tied, loose])
	audio.add_stroke(0, 2, 0.0)
	audio.set_playing(true)
	await create_timer(0.8).timeout
	var before: float = audio.get_layer_levels()[0]
	audio.set_role_cues(2, false)
	audio.touch_layer(0)
	await create_timer(0.3).timeout
	var after: float = audio.get_layer_levels()[0]
	_check(before == 0.0 and after > 0.01, "  y en vivo, al momento (%.3f y %.3f)" % [before, after])
	audio.set_playing(false)
	_check(audio.start_export(path), "  tambien al guardar la foto del lienzo")
	while audio.get_export_state() == 1:
		await process_frame
	var photo := FileAccess.get_file_as_bytes(path)
	_check(_loudest_in(photo.slice(0, 44 + 6 * 48000 * 4)) > 300, "  que suena desde el principio")
	audio.free()
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)


## Trazos de arco: medirlos, frotarlos en vivo y en pausa, la goma, la foto y la partitura. Con el altavoz en silencio.
func _check_bows() -> void:
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	audio.start_audio()
	var suite: Dictionary = audio.load_scene("chroma-scene 1\nname Dos\nmode AMinor\nbpm 120\nsection A\nchord 4 9 9 9 0 4\nsection B\nchord 4 5 5 5 9 0\nform A B")
	audio.set_scene(suite.id)
	await create_timer(0.1).timeout

	var take: RefCounted = ClassDB.instantiate("BowTake")
	take.begin(120.0, 50.0, 0.4, 0.0, 0.0, 0.0)
	for i in range(1, 61):
		take.add(50.0 + i / 60.0, 0.4, minf(i / 6.0, 0.8), 0.0, 3.0 * i)
	var points: PackedFloat32Array = take.finish()
	_check(points.size() == 5 * 31 and is_equal_approx(points[5], 1.0 / 15.0) and is_equal_approx(points[-5], 2.0) and is_equal_approx(points[-1], 180.0),
			"BowTake: 30 puntos por segundo, en beats y con su sitio (%d)" % (points.size() / 5))

	_check(audio.add_bow_layer(0, 0), "add_bow_layer")
	var peak := func(seconds: float) -> float:
			var most := 0.0
			var until := Time.get_ticks_usec() + int(1e6 * seconds)
			while Time.get_ticks_usec() < until:
				await process_frame
				most = maxf(most, audio.get_layer_levels()[0])
			return most
	audio.lower_bow(3, 0, 0, 0.4, 0.7, 0.0)
	var live: float = await peak.call(0.3)
	audio.lift_bow()
	await create_timer(1.5).timeout
	var place: Dictionary = audio.get_section_place()
	var set_it: bool = audio.set_bow(3, 0, place.section, place.beat, 0, points)
	var waiting: float = await peak.call(0.2)
	_check(live > 0.01 and set_it and place.section == 0 and place.beat == 0.0 and waiting < 0.1 * live, "En pausa, el arco suena bajo el lapiz y luego espera (%.3f y %.4f)" % [live, waiting])

	# Cada sección dura 2 s y el arco, 1: suena al principio de las dos.
	audio.set_playing(true)
	var heard := [0.0, 0.0]
	var wrong := 0
	var silent := 0.0
	var last := 0.0
	var end := Time.get_ticks_usec() + 5500000
	while Time.get_ticks_usec() < end:
		await process_frame
		place = audio.get_section_place()
		var piece: PackedFloat64Array = place.piece
		wrong += int(piece[0] < last or piece.slice(1) != PackedFloat64Array([8.0, 0.0, 4.0]))
		wrong += int(place.section != int(fposmod(piece[0], 8.0) >= 4.0) or not is_equal_approx(place.beat, piece[0] - 4.0 * place.section))
		last = piece[0]
		var into := fposmod(last, 4.0)
		if into > 0.3 and into < 1.8:
			heard[place.section] = maxf(heard[place.section], audio.get_layer_levels()[0])
		elif into > 3.2:
			silent = maxf(silent, audio.get_layer_levels()[0])
	_check(minf(heard[0], heard[1]) > 0.01 and silent < 0.2 * minf(heard[0], heard[1]) and wrong == 0, "Al dar a Play suena en su beat de cada compas, en la A y en la B (%.3f y %.3f; entre medias, %.4f)" % [heard[0], heard[1], silent])
	audio.set_bow_mask(3, 0x0000FFFF)
	audio.set_playing(false)

	var folder := OS.get_temp_dir().path_join("chroma_arcos_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("arcos.wav")
	var save := func(start: Callable) -> PackedByteArray:
			if not start.call():
				return PackedByteArray()
			while audio.get_export_state() == 1:
				await process_frame
			return FileAccess.get_file_as_bytes(path)
	var second := func(bytes: PackedByteArray, from: float, to: float) -> int:
			return _loudest_in(bytes.slice(0, 44 + 6 * int(48000 * to)).slice(44 + 6 * int(48000 * from) - 44))
	var photo: PackedByteArray = await save.call(func() -> bool: return audio.start_export(path))
	_check(second.call(photo, 0.1, 0.5) > 300 and second.call(photo, 2.1, 2.5) > 300 and second.call(photo, 0.1, 0.5) > 4 * second.call(photo, 1.2, 1.9), "Al exportar, el arco esta en cada compas y sin lo borrado")

	# En la partitura, a mano en el beat 5 y después en el suyo, el 0 de la A.
	var score: Node = audio.new_score()
	score.set_scene(suite.id)
	score.add_bow_layer(0, 0)
	while score.get_clock_beat() < 5.0:
		score.advance(1.0 / 30.0)
	_check(score.get_section_place().section == 1 and is_equal_approx(score.get_section_place().beat, score.get_clock_beat() - 4.0), "La partitura da tambien la seccion y lo que lleva")
	score.lower_bow(7, 0, 0, 0.4, 0.0, 0.0)
	while score.get_clock_beat() < 7.0:
		score.move_bow(0.4, 0.8, 0.0)
		score.advance(1.0 / 30.0)
	score.lift_bow()
	_check(score.set_bow(7, 0, 0, 0.0, 0, points), "  y escribe el arco con su gesto")
	var piece: PackedFloat64Array = score.get_section_place().piece
	_check(absf(piece[0] - score.get_clock_beat()) < 1e-6 and piece.slice(1) == PackedFloat64Array([8.0, 0.0, 4.0]), "  y sabe su sitio en la pieza %s" % [piece])
	while score.get_clock_beat() < 15.99:
		score.advance(1.0 / 30.0)
	score.finish(16.0)
	var tape: PackedByteArray = await save.call(func() -> bool: return audio.start_score_export(score, path))
	var spots := [second.call(tape, 0.0, 2.4), second.call(tape, 2.6, 3.4), second.call(tape, 4.1, 4.9), second.call(tape, 5.5, 5.9), second.call(tape, 6.1, 6.9)]
	_check(spots[0] == 0 and spots[1] > 300 and spots[2] > 300 and spots[3] < spots[2] / 4 and spots[4] > 300, "  que suena al pintarse y vuelve en su sitio %s" % [spots])
	score.free()

	audio.clear_bow(3)
	audio.set_playing(true)
	_check(await peak.call(2.2) < 0.001, "clear_bow lo quita")
	for i in 64: # Abrir una obra llena, en un solo fotograma
		set_it = set_it and audio.set_bow(i, 0, i % 2, 0.05 * i, i % 4, points)
	_check(set_it and await peak.call(0.5) > 0.01, "64 arcos de golpe")
	audio.free()
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)


## El clarinete soplado: con las órdenes de los arcos, a mano, en su beat, en la foto y en la partitura. En el lienzo aún no está.
func _check_blown() -> void:
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	audio.start_audio()
	var home: Dictionary = audio.load_scene("chroma-scene 1\nname Una\nmode AMinor\nbpm 120\nchord 4 9 9 9 0 4")
	audio.set_scene(home.id)
	await create_timer(0.1).timeout
	_check(audio.add_bow_layer(5, 3), "add_bow_layer: el clarinete")
	var peak := func(seconds: float) -> float:
			var most := 0.0
			var until := Time.get_ticks_usec() + int(1e6 * seconds)
			while Time.get_ticks_usec() < until:
				await process_frame
				most = maxf(most, audio.get_layer_levels()[5])
			return most
	audio.lower_bow(9, 5, 0, 0.4, 0.15, 0.0)
	var thread: float = await peak.call(0.5)
	audio.move_bow(0.4, 0.9, 0.0)
	var full: float = await peak.call(0.4)
	audio.lift_bow()
	await create_timer(1.2).timeout
	var after: float = await peak.call(0.1)
	_check(thread > 0.0005 and full > 4.0 * thread and after < 0.05 * full, "Soplado bajo el lapiz: del hilo al fuerte, y al levantarlo calla (%.4f, %.3f y %.5f)" % [thread, full, after])

	# Un segundo de nota en cada compás, que dura dos.
	var points := PackedFloat32Array([0.0, 0.4, 0.0, 0.0, 0.0, 0.1, 0.4, 0.7, 0.0, 10.0, 2.0, 0.4, 0.7, 0.0, 200.0])
	_check(audio.set_bow(9, 5, 0, 0.0, 0, points), "  su gesto, con set_bow()")
	audio.set_playing(true)
	var looped: float = await peak.call(2.2)
	audio.set_bow_muted(9, true)
	await create_timer(1.0).timeout
	var muted: float = await peak.call(2.1)
	audio.set_bow_muted(9, false)
	audio.set_playing(false)
	_check(looped > 0.01 and muted < 0.02 * looped, "  vuelve en su beat, y apagado calla (%.3f y %.5f)" % [looped, muted])

	var folder := OS.get_temp_dir().path_join("chroma_soplo_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("soplo.wav")
	var loudness := func(started: bool) -> Array[int]: # En la nota y en el hueco del primer compás
			while audio.get_export_state() == 1:
				await process_frame
			var bytes := FileAccess.get_file_as_bytes(path) if started else PackedByteArray()
			var part := func(from: float, to: float) -> int:
					return _loudest_in(bytes.slice(0, 44 + 6 * int(48000 * to)).slice(44 + 6 * int(48000 * from) - 44))
			return [part.call(0.2, 0.8), part.call(1.5, 1.95)]
	var photo: Array[int] = await loudness.call(audio.start_export(path))
	var score: Node = audio.new_score()
	score.set_scene(home.id)
	var written: bool = score.add_bow_layer(5, 3) and score.set_bow(9, 5, 0, 0.0, 0, points)
	while score.get_clock_beat() < 7.99:
		score.advance(1.0 / 30.0)
	score.finish(8.0)
	var tape: Array[int] = await loudness.call(audio.start_score_export(score, path))
	_check(written and photo[0] > 300 and photo[1] < photo[0] / 4 and tape[0] > 300 and tape[1] < tape[0] / 4, "  y sale en la foto y en la partitura %s %s" % [photo, tape])
	score.free()
	audio.free()
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)


## Gotas sueltas: un toque y un barrido, a mano y en su beat; lo que se dibuja de cada uno, la foto y la partitura.
func _check_plucks() -> void:
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	audio.start_audio()
	var suite: Dictionary = audio.load_scene("chroma-scene 1\nname Dos\nmode AMinor\nbpm 120\nsection A\nchord 4 9 9 9 0 4\nsection B\nchord 4 5 5 5 9 0\nform A B")
	audio.set_scene(suite.id)
	await create_timer(0.1).timeout
	_check(audio.add_pluck_layer(0, 2) and audio.add_pluck_layer(1, 4), "add_pluck_layer: arpa y celesta")
	var peak := func(layer: int, seconds: float) -> float:
			var most := 0.0
			var until := Time.get_ticks_usec() + int(1e6 * seconds)
			while Time.get_ticks_usec() < until:
				await process_frame
				most = maxf(most, audio.get_layer_levels()[layer])
			return most

	# Un barrido de medio segundo hacia arriba, apretando más al apoyar que después.
	var feel: Dictionary = audio.get_pluck_feel()
	var take: RefCounted = ClassDB.instantiate("BowTake")
	take.begin(120.0, 0.0, 0.2, 0.1, 0.0, 0.0, feel.wait)
	for i in range(1, 61):
		take.add(i / 120.0, 0.2 + 0.6 * i / 60.0, 0.9 if i == 2 else 0.4, 0.0, 5.0 * i)
	var sweep: PackedFloat32Array = take.finish()
	_check(is_equal_approx(feel.wait, 0.02) and is_equal_approx(sweep[2], 0.9), "BowTake: el primer punto guarda la fuerza del toque (%.2f)" % sweep[2])
	var notes: PackedFloat32Array = audio.list_plucks(suite.id, 2, 0, 0.0, 0, sweep)
	var fine := notes.size() >= 4 * 6 and notes[0] == 0.0 and notes[1] == 0.0
	for i in range(4, notes.size(), 4): # En orden, cada vez más aguda y en su sitio: 300 puntos en un beat
		fine = fine and notes[i] > notes[i - 4] and notes[i + 1] > notes[i - 3] and notes[i + 3] > notes[i - 1]
		fine = fine and absf(notes[i + 1] - 300.0 * notes[i]) < 25.0 and notes[i + 2] < notes[2]
	_check(fine, "list_plucks: cada cuerda del barrido, con su beat, su sitio y su fuerza (%d)" % (notes.size() / 4))
	var in_a := {}
	for i in range(3, notes.size(), 4):
		in_a[int(notes[i]) % 12] = true
	var in_b := {}
	var notes_b: PackedFloat32Array = audio.list_plucks(suite.id, 2, 1, 0.0, 0, sweep)
	for i in range(3, notes_b.size(), 4):
		in_b[int(notes_b[i]) % 12] = true
	_check(in_a.has(4) and not in_a.has(5) and in_b.has(5) and not in_b.has(4), "  con el acorde de su seccion")
	var entering := Time.get_ticks_msec() + 2000
	while audio.get_section_place().scene != suite.id and Time.get_ticks_msec() < entering: # El dispositivo puede tardar en arrancar
		await process_frame
	var here: Dictionary = audio.get_section_place()
	_check(here.scene == suite.id and is_equal_approx(here.bpm, 120.0) and here.piece[3] == 4.0, "get_section_place da tambien la escena y su tempo (%s)" % here)
	_check(audio.list_plucks(suite.id, 2, 0, 0.0, 0, sweep, 0xFFFFFFFF, here.piece[3]) == notes_b and audio.list_plucks(suite.id, 2, 0, 0.0, 0, sweep, 0xFFFFFFFF, 0.0) == notes, "  y una vuelta que cae en la B toca las suyas")
	var MusicalStroke: GDScript = load("res://scripts/musical_stroke.gd")
	var outside := 0
	var spikes := {2: {}, 4: {}}
	for role: int in [2, 4]:
		for tone in 4:
			for k in 21:
				var tap := PackedFloat32Array([0.0, 0.05 * k, 0.6, 0.0, 0.0, 0.1, 0.05 * k, 0.6, 0.0, 1.0])
				var midi: float = audio.list_plucks(suite.id, role, 0, 0.0, tone, tap)[3]
				outside += int(midi < MusicalStroke.SPIKES[role][2] or midi > MusicalStroke.SPIKES[role][3])
				spikes[role][MusicalStroke.spikes_of(role, midi)] = true
	_check(outside == 0 and spikes[2].size() == 3 and spikes[4].size() == 4, "  y sus notas caen donde se reparten las puas (%d fuera; %s y %s)" % [outside, spikes[2].keys(), spikes[4].keys()])
	var erased: PackedFloat32Array = audio.list_plucks(suite.id, 2, 0, 0.0, 0, sweep, 0x0000FFFF)
	_check(erased.size() > 0 and erased == notes.slice(0, erased.size()) and erased.size() < notes.size(), "  y sin las borradas; las demas no se mueven")
	_check(is_equal_approx(audio.settle_pluck(1.1), 1.025) and audio.settle_pluck(2.25) == 2.25, "settle_pluck: tres cuartos hacia su semicorchea")

	# A mano y en pausa: suena, y el gesto espera a Play.
	audio.lower_bow(100, 0, 0, 0.5, 0.7, 0.0)
	audio.lift_bow()
	var live: float = await peak.call(0, 0.3)
	await create_timer(3.0).timeout
	var tap := PackedFloat32Array([0.0, 0.5, 0.7, 0.0, 0.0])
	var set_it: bool = audio.set_bow(100, 0, 0, 0.0, 0, tap) and audio.set_bow(101, 1, 0, 1.0, 3, sweep)
	var waiting: float = await peak.call(0, 0.2)
	_check(live > 0.005 and set_it and waiting < 0.1 * live, "En pausa, el toque suena y su gesto espera (%.3f y %.4f)" % [live, waiting])
	audio.set_playing(true)
	var harp: float = await peak.call(0, 0.4)
	var celesta: float = await peak.call(1, 0.6)
	_check(harp > 0.005 and celesta > 0.003, "Al dar a Play, cada uno en su beat (%.3f y %.3f)" % [harp, celesta])
	audio.set_playing(false)

	audio.set_pluck_feel({"wait": 0.05, "pulse": 0.0})
	_check(is_equal_approx(audio.get_pluck_feel().wait, 0.05) and audio.get_pluck_feel().gap == feel.gap and audio.settle_pluck(1.1) == 1.1, "set_pluck_feel cambia solo lo que se le da")
	audio.set_pluck_feel(feel)

	var folder := OS.get_temp_dir().path_join("chroma_gotas_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("gotas.wav")
	var save := func(start: Callable) -> PackedByteArray:
			if not start.call():
				return PackedByteArray()
			while audio.get_export_state() == 1:
				await process_frame
			return FileAccess.get_file_as_bytes(path)
	var second := func(bytes: PackedByteArray, from: float, to: float) -> int:
			return _loudest_in(bytes.slice(0, 44 + 6 * int(48000 * to)).slice(44 + 6 * int(48000 * from) - 44))
	var photo: PackedByteArray = await save.call(func() -> bool: return audio.start_export(path))
	_check(second.call(photo, 0.0, 0.4) > 300 and second.call(photo, 0.5, 1.0) > 300, "Al exportar, las gotas estan en su beat")

	# En la partitura, a mano en el beat 5 y después en el suyo, cuatro compases más tarde.
	var score: Node = audio.new_score()
	score.set_scene(suite.id)
	_check(score.add_pluck_layer(0, 2), "La partitura tambien las admite")
	while score.get_clock_beat() < 5.0:
		score.advance(1.0 / 30.0)
	score.lower_bow(7, 0, 0, 0.5, 0.0, 0.0)
	score.advance(1.0 / 30.0)
	score.lift_bow()
	score.set_bow(7, 0, 1, 1.0, 0, tap)
	while score.get_clock_beat() < 23.99:
		score.advance(1.0 / 30.0)
	score.finish(24.0)
	var tape: PackedByteArray = await save.call(func() -> bool: return audio.start_score_export(score, path))
	var spots := [second.call(tape, 0.0, 2.45), second.call(tape, 2.5, 2.9), second.call(tape, 6.0, 10.45), second.call(tape, 10.5, 10.9)]
	_check(spots[0] == 0 and spots[1] > 300 and spots[2] < spots[1] / 4 and spots[3] > 300, "  suenan al pintarse y vuelven a los cuatro compases %s" % [spots])
	score.free()
	audio.free()
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)


## Un arco pintado en una obra con el puente de verdad, y su cinta repetida sobre una partitura de verdad. Con el carbón, el cello; con
## la acuarela, la viola; y con el lápiz, el clarinete, cuyo vaho se ve ya al pintarlo.
func _check_painted_bow(brush: int, pigment: int) -> void:
	var Brushes: GDScript = load("res://scripts/brushes.gd")
	var MusicalStroke: GDScript = load("res://scripts/musical_stroke.gd")
	var Tape: GDScript = load("res://scripts/tape.gd")
	var SceneLibrary: GDScript = load("res://scripts/scene_library.gd")
	var Replay: GDScript = load("res://scripts/replay.gd")
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	audio.start_audio()
	var home: RefCounted = SceneLibrary.load_all(audio, "user://no-existe")[0]
	var suite: Dictionary = audio.load_scene("chroma-scene 1\nname Folk - Dos\nmode AMinor\nbpm 120\nsection A\nchord 4 9 9 9 0 4\nsection B\nchord 4 5 5 5 9 0\nform A B")
	audio.set_scene(suite.id)
	await create_timer(0.1).timeout
	var stand := func(bridge: Node, pace: int) -> Node:
			var made: Node = Replay.new_painting(bridge, pace, home, Vector2i(1152, 648), Vector2i(1152, 648))
			root.add_child(made.get_parent())
			return made
	var live: Node = stand.call(audio, MusicalStroke.Pace.LIVE)
	live.tape = Tape.new()
	live.tape.enter_scene(suite.id, 120.0)
	live.playing = true
	audio.set_playing(true)
	while audio.get_section_place().beat < 1.0:
		await process_frame
	live.advance(1.0 / 60.0) # La cinta ve el reloj en cada paso
	live.begin_stroke(brush, pigment, Brushes.Nib.NORMAL, 1, Vector2(300, 300), 0.1, 0.5, Vector2(576, 324), false, Brushes.Touch.BOW)
	live.sound_drawing()
	var most := 0.0
	var began := Time.get_ticks_usec()
	var last := began
	while Time.get_ticks_usec() - began < 800000:
		await process_frame
		var now := Time.get_ticks_usec()
		var t := (now - began) * 1.0e-6
		live.advance((now - last) * 1.0e-6)
		last = now
		live.extend_to(Vector2(300 + 300 * t, 300), 0.8)
		live.show_sound(1.0 / 60.0)
		most = maxf(most, audio.get_layer_levels()[0])
	live.finish_drawing()
	var bow: Dictionary = live.strokes[0].bow
	_check(most > 0.01 and bow.section == 0 and bow.beat >= 1.0 and absf(bow.points[-5] - 1.6) < 0.15,
			"%s: pintado en el lienzo, frota de verdad y queda en su beat (%.3f; %.2f + %.2f)" % [["Cello", "Viola", "Clarinete"][brush], most, bow.beat, bow.points[-5]])
	audio.set_playing(false)

	var score: Node = audio.new_score()
	root.add_child(score)
	var writer: Node = stand.call(score, MusicalStroke.Pace.BLIND)
	var reel: RefCounted = live.tape.reel({suite.id: 8.0})
	reel.open(writer)
	writer.playing = true
	while score.get_clock_beat() < reel.beats:
		reel.play_to(writer, score.get_clock_beat())
		writer.advance(1.0 / 30.0)
		score.advance(1.0 / 30.0)
	score.finish(reel.beats)
	_check(writer.strokes.size() == 1 and writer.strokes[0].bow == bow and writer.outline() == live.outline(), "Repetida a ciegas, es el mismo arco")
	var folder := OS.get_temp_dir().path_join("chroma_pintado_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("arco.wav")
	var began_writing: bool = audio.start_score_export(score, path)
	while audio.get_export_state() == 1:
		await process_frame
	var bytes := FileAccess.get_file_as_bytes(path)
	var second := func(from: float, to: float) -> int:
			return _loudest_in(bytes.slice(0, 44 + 6 * int(48000 * to)).slice(44 + 6 * int(48000 * from) - 44))
	var start: float = 0.5 * bow.beat
	var parts := [second.call(0.0, start - 0.05), second.call(start + 0.2, start + 0.7), second.call(start + 1.3, start + 1.9), second.call(start + 2.2, start + 2.7), second.call(start + 4.2, start + 4.7)]
	_check(began_writing and parts[0] < 30 and parts[1] > 300 and parts[2] < parts[1] / 4 and parts[3] > 300 and parts[4] > 300, "  y en la partitura suena al pintarse y vuelve en cada compas %s" % [parts])

	# La que se ve, que es también la del vídeo: el arco se recorre en la vuelta en la que suena, y solo ahí.
	var deaf: Node = load("res://scripts/replay_audio.gd").new()
	root.add_child(deaf)
	audio.open_replay(score)
	var shown: Node = stand.call(deaf, MusicalStroke.Pace.STEPS)
	shown.playing = true
	var seen_reel: RefCounted = live.tape.reel({suite.id: 8.0})
	seen_reel.open(shown)
	var lit := [0, 0, 0] # Fotogramas en los que toca y se ve, en los que toca y no, y en los que se ve y no toca
	for i in int(score.get_duration() * 30.0):
		deaf.move_to(i / 30.0, score, audio)
		seen_reel.play_to(shown, deaf.beat)
		shown.advance(1.0 / 30.0)
		var stroke: Node = shown.drawing if shown.strokes.is_empty() else shown.strokes[0]
		var passing: Variant = stroke._light.get_instance_shader_parameter(&"passing") if stroke != null else null
		var on: bool = passing != null and passing.x > 0.1
		var into := fposmod(deaf.beat - bow.beat, 4.0)
		var due: bool = deaf.beat > bow.beat + (0.0 if brush == Brushes.PENCIL else 3.9) and deaf.beat < reel.beats
		lit[0] += int(on and due and into < bow.points[-5])
		lit[1] += int(not on and due and into > 0.35 and into < bow.points[-5])
		lit[2] += int(on and (not due or into > bow.points[-5] + 0.5))
	_check(lit[0] > 15 and lit[1] == 0 and lit[2] == 0, "  y se recorre justo entonces, en cada compas%s %s" % ["" if brush == Brushes.PENCIL else " menos en el que se pinto", lit])
	audio.close_replay()
	shown.get_parent().free()
	deaf.free()
	writer.get_parent().free()
	live.get_parent().free()
	score.free()
	audio.free()
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)


## Un barrido y un toque de arpa pintados en una obra con el puente de verdad: lo que se ve es lo que suena, y su cinta los repite.
func _check_painted_plucks() -> void:
	var Brushes: GDScript = load("res://scripts/brushes.gd")
	var Bow: GDScript = load("res://scripts/bow.gd")
	var MusicalStroke: GDScript = load("res://scripts/musical_stroke.gd")
	var Tape: GDScript = load("res://scripts/tape.gd")
	var SceneLibrary: GDScript = load("res://scripts/scene_library.gd")
	var Replay: GDScript = load("res://scripts/replay.gd")
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	audio.start_audio()
	var home: RefCounted = SceneLibrary.load_all(audio, "user://no-existe")[0]
	var suite: Dictionary = audio.load_scene("chroma-scene 1\nname Folk - Dos\nmode AMinor\nbpm 120\nsection A\nchord 4 9 9 9 0 4\nsection B\nchord 4 5 5 5 9 0\nform A B")
	audio.set_scene(suite.id)
	await create_timer(0.1).timeout
	var stand := func(bridge: Node, pace: int) -> Node:
			var made: Node = Replay.new_painting(bridge, pace, home, Vector2i(1152, 648), Vector2i(1152, 648))
			root.add_child(made.get_parent())
			return made
	var live: Node = stand.call(audio, MusicalStroke.Pace.LIVE)
	live.tape = Tape.new()
	live.tape.enter_scene(suite.id, 120.0)
	live.playing = true
	audio.set_playing(true)
	while audio.get_section_place().beat < 1.1:
		await process_frame
	live.advance(1.0 / 60.0)
	var raw: float = audio.get_section_place().beat
	var harp: int = Brushes.HOME_PIGMENT[Brushes.DROPS]
	live.begin_stroke(Brushes.DROPS, harp, Brushes.Nib.NORMAL, 1, Vector2(300, 560), 0.1, 0.5, Vector2(576, 324), false, Brushes.Touch.PLUCK)
	live.sound_drawing()
	var most := 0.0
	var grown := [0]
	var began := Time.get_ticks_usec()
	var last := began
	while Time.get_ticks_usec() - began < 600000:
		await process_frame
		var now := Time.get_ticks_usec()
		var t := (now - began) * 1.0e-6 / 0.6
		live.advance((now - last) * 1.0e-6)
		last = now
		live.extend_to(Vector2(300 + 500 * t, 560 - 480 * t), 0.6)
		live.show_sound(1.0 / 60.0)
		grown.append(live.drawing.drops.size() / Bow.DROP)
		most = maxf(most, audio.get_layer_levels()[0])
	var bristling: Vector2 = live.drawing._ink.get_instance_shader_parameter(&"chime")
	live.finish_drawing()
	var bow: Dictionary = live.strokes[0].bow
	_check(absf(bristling.x - 0.6) < 0.05 and bristling.y == 1.0 and live.strokes[0]._rung_arrays[Mesh.ARRAY_VERTEX].size() >= 4 * 5, "Bajo el lapiz se erizan segun suenan (%s)" % bristling)
	var count: int = bow.drops.size() / Bow.DROP
	_check(live.strokes[0].role == 2 and most > 0.005 and count >= 6 and grown[-1] in [count - 1, count] and grown.has(3), "Pintado en el lienzo, un barrido suena de verdad y sus gotas salen segun suenan (%.3f; %d)" % [most, count])
	_check(absf(bow.beat - audio.settle_pluck(raw)) < 0.05, "  y queda en su beat, cerca del pulso (%.3f de %.3f)" % [bow.beat, raw])
	var back: PackedFloat32Array = audio.list_plucks(suite.id, 2, bow.section, bow.beat, live.strokes[0].tone(), bow.points)
	_check(back.size() / 4 == count, "  donde vuelven a sonar las mismas (%d)" % (back.size() / 4))
	# La goma, punto a punto: el motor calla justo lo que ya no se ve.
	var last_point: int = live.strokes[0].points.size() - 1
	var wrong := 0
	var heard := func(gone: PackedByteArray) -> Array:
			var left: PackedFloat32Array = audio.list_plucks(suite.id, 2, bow.section, bow.beat, live.strokes[0].tone(), bow.points, Bow.mask(bow, gone))
			return range(0, left.size(), 4).map(func(i: int) -> float: return left[i + 1])
	var all_there: Array = heard.call(live.strokes[0].gone)
	for k in range(last_point + 1):
		var gone: PackedByteArray = live.strokes[0].gone.duplicate()
		gone[k] = 1
		var bits: int = Bow.mask(bow, gone)
		var due := range(count).filter(func(i: int) -> bool: return Bow.is_open(bow, bits, bow.drops[Bow.DROP * i])).map(func(i: int) -> float: return bow.drops[Bow.DROP * i + 1])
		var seen: Array = range(count).filter(func(i: int) -> bool: return Bow.drop_point(bow.drops[Bow.DROP * i + 1], last_point + 1) != k)
		wrong += int(heard.call(gone) != due or due.size() < seen.size())
	_check(all_there.size() == count and wrong == 0, "  y borrar un punto cualquiera solo calla la gota que lleve (%d de %d mal)" % [wrong, last_point + 1])
	# Un toque tan breve que el reloj no se ha movido.
	live.advance(1.0 / 60.0)
	live.begin_stroke(Brushes.DROPS, harp, Brushes.Nib.NORMAL, 1, Vector2(900, 200), 0.7, 0.5, Vector2(576, 324), false, Brushes.Touch.PLUCK)
	live.sound_drawing()
	live.finish_drawing()
	var tap: float = live.tape.beat
	_check(live.strokes.size() == 2 and live.strokes[1].bow.drops.size() == Bow.DROP and live.tape.takes[-1].settings.has("struck"), "Un toque de un solo fotograma es una gota")
	audio.set_playing(false)

	var score: Node = audio.new_score()
	root.add_child(score)
	var writer: Node = stand.call(score, MusicalStroke.Pace.BLIND)
	var reel: RefCounted = live.tape.reel({suite.id: 24.0})
	reel.open(writer)
	writer.playing = true
	while score.get_clock_beat() < reel.beats:
		reel.play_to(writer, score.get_clock_beat())
		writer.advance(1.0 / 30.0)
		score.advance(1.0 / 30.0)
	score.finish(reel.beats)
	_check(writer.strokes.size() == 2 and range(2).all(func(i: int) -> bool: return writer.strokes[i].bow == live.strokes[i].bow) and writer.outline() == live.outline(), "Repetidos a ciegas, son los mismos")
	var folder := OS.get_temp_dir().path_join("chroma_pintado_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("gotas.wav")
	var began_writing: bool = audio.start_score_export(score, path)
	while audio.get_export_state() == 1:
		await process_frame
	var bytes := FileAccess.get_file_as_bytes(path)
	var second := func(from: float, to: float) -> int:
			return _loudest_in(bytes.slice(0, 44 + 6 * int(48000 * to)).slice(44 + 6 * int(48000 * from) - 44))
	var start: float = 0.5 * live.tape.takes.filter(func(take: RefCounted) -> bool: return take.kind == Tape.Kind.STROKE)[0].start
	var again: float = 0.5 * (bow.beat + 16.0)
	var parts := [second.call(0.0, start - 0.05), second.call(start, start + 0.6), second.call(0.5 * tap, 0.5 * tap + 0.3), second.call(again - 1.5, again - 0.05), second.call(again, again + 0.6)]
	_check(began_writing and parts[0] < 30 and parts[1] > 300 and parts[2] > 300 and parts[3] < parts[1] / 4 and parts[4] > 300, "  y en la partitura suenan al pintarse y vuelven a los cuatro compases %s" % [parts])

	# La que se ve, que es también la del vídeo: se erizan al pintarlas y al volver, en la escena y en el instante de la partitura.
	var deaf: Node = load("res://scripts/replay_audio.gd").new()
	root.add_child(deaf)
	audio.open_replay(score)
	var shown: Node = stand.call(deaf, MusicalStroke.Pace.STEPS)
	shown.playing = true
	var seen_reel: RefCounted = live.tape.reel({suite.id: 24.0})
	seen_reel.open(shown)
	var lit := [0, 0, 0] # Fotogramas erizadas al pintarse, al volver, y cuando no toca
	var off := 0.0 # Lo que se aparta del sonido, en segundos
	var places := {}
	for i in int(score.get_duration() * 30.0):
		deaf.move_to(i / 30.0, score, audio)
		seen_reel.play_to(shown, deaf.beat)
		shown.advance(1.0 / 30.0)
		var chime: Variant = shown.strokes[0]._ink.get_instance_shader_parameter(&"chime") if not shown.strokes.is_empty() else null
		if chime == null or chime.y < 0.5:
			continue
		var since: float = i / 30.0 - again
		if since >= -0.01 and since < 3.0:
			lit[1] += 1
			off = maxf(off, absf(chime.x - since))
			places[shown.strokes[0]._rung_arrays[Mesh.ARRAY_VERTEX].size() / 4] = true
		else:
			lit[0 if i / 30.0 < start + 3.5 else 2] += 1
	_check(lit[0] > 15 and lit[1] > 30 and lit[2] == 0 and off < 0.02 and places.keys() == [count], "  y se ven justo entonces, a menos de %.3f s del sonido %s" % [off, lit])
	audio.close_replay()
	shown.get_parent().free()
	deaf.free()

	# Lo que cuesta saber las gotas en cada fotograma, con el lápiz apoyado medio minuto.
	var take: RefCounted = ClassDB.instantiate("BowTake")
	take.begin(120.0, 0.0, 0.5, 0.5, 0.0, 0.0, 0.02)
	for i in range(1, 1801):
		take.add(i / 60.0, 0.5 + 0.4 * sin(i * 0.05), 0.5, 0.0, 2.0 * i)
	began = Time.get_ticks_usec()
	for i in 20:
		var so_far := {section = 0, beat = 0.0, points = take.peek()}
		Bow.drops_of(so_far, audio.list_plucks(suite.id, 2, 0, 0.0, 2, so_far.points))
	var cost := (Time.get_ticks_usec() - began) / 20000.0
	_check(cost < 4.0, "Un gesto de medio minuto se recuenta en %.2f ms" % cost)

	writer.get_parent().free()
	live.get_parent().free()
	score.free()
	audio.free()
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)


## El pico de un .wav de los que escribe el motor, en 16 bits.
func _loudest_in(bytes: PackedByteArray) -> int:
	var loudest := 0
	for i in range(44, bytes.size() - 5, 6):
		loudest = maxi(loudest, absi(bytes.decode_s16(i + 1)))
	return loudest


## Apagar y encender (Slice 19d): en el motor, en la partitura y en el .wav, sin soltar nada.
func _check_muting() -> void:
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	_check(audio.start_audio(), "start_audio")
	var line := PackedFloat32Array([0.0, 0.5, 0.6, 0.0, 0.0, 3.5, 0.5, 0.6, 0.0, 1.0])
	# Viola encendida, viola que nace apagada y un arco que nace apagado.
	audio.add_stroke(0, 1, 0.0)
	audio.add_stroke(1, 1, 0.0, true)
	audio.add_bow_layer(2, 0)
	audio.set_bow(0, 2, 0, 0.0, 0, line, 0xFFFFFFFF, true)
	for id in 3:
		audio.update_layer_modulation(id, 0.6, 0.0, 0.3, 0.0, 0.0)
	audio.set_playing(true)
	var born: PackedFloat32Array = await _peaks(audio, 1.0)
	_check(born[0] > 0.0001 and born[1] == 0.0 and born[2] == 0.0, "Lo que nace apagado calla (%.4f, %.4f y %.4f)" % [born[0], born[1], born[2]])
	audio.set_layer_muted(0, true)
	audio.set_layer_muted(1, false)
	audio.set_bow_muted(0, false)
	await create_timer(1.5).timeout
	var turned: PackedFloat32Array = await _peaks(audio, 2.0)
	_check(turned[0] < 0.01 * born[0] and turned[1] > 0.0001 and turned[2] > 0.0001, "  y se cambian en marcha (%.5f, %.4f y %.4f)" % [turned[0], turned[1], turned[2]])
	audio.set_layer_mask(0, 0)
	_check(audio.add_stroke(0, 3, 0.0), "  la capa apagada se libera como cualquiera")
	audio.set_playing(false)

	# La partitura, con las mismas órdenes: apagada desde el principio, desde la mitad o nunca.
	var folder := OS.get_temp_dir().path_join("chroma_apagar_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("apagar.wav")
	var loud := func(born_muted: bool, wakes: bool) -> int:
			var score: Node = audio.new_score()
			score.set_scene(0)
			score.add_stroke(0, 1, 0.0, born_muted)
			score.add_bow_layer(1, 0)
			score.set_bow(5, 1, 0, 0.0, 0, line, 0xFFFFFFFF, born_muted)
			while score.get_clock_beat() < 8.0:
				if wakes and is_equal_approx(score.get_clock_beat(), 4.0):
					score.set_layer_muted(0, false)
					score.set_bow_muted(5, false)
				score.advance(1.0 / 30.0)
			score.finish(8.0)
			audio.start_score_export(score, path)
			while audio.get_export_state() == 1:
				await process_frame
			score.free()
			return _loudest_in(FileAccess.get_file_as_bytes(path))
	var on: int = await loud.call(false, false)
	var off: int = await loud.call(true, false)
	var woken: int = await loud.call(true, true)
	_check(on > 300 and off == 0 and woken > 300, "Partitura y .wav: apagado no suena, y encendido si (picos %d, %d y %d)" % [on, off, woken])
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)
	audio.stop_audio()
	audio.free()


## Un trazo pintado, apagado de un toque y con otro encima, en una obra con el puente de verdad; y su cinta, en una partitura.
func _check_painted_muting() -> void:
	var Brushes: GDScript = load("res://scripts/brushes.gd")
	var MusicalStroke: GDScript = load("res://scripts/musical_stroke.gd")
	var Tape: GDScript = load("res://scripts/tape.gd")
	var SceneLibrary: GDScript = load("res://scripts/scene_library.gd")
	var Replay: GDScript = load("res://scripts/replay.gd")
	var audio: Node = Quiet.bridge()
	root.add_child(audio)
	audio.start_audio()
	var home: RefCounted = SceneLibrary.load_all(audio, "user://no-existe")[0]
	var stand := func(bridge: Node, pace: int) -> Node:
			var made: Node = Replay.new_painting(bridge, pace, home, Vector2i(1152, 648), Vector2i(1152, 648))
			root.add_child(made.get_parent())
			return made
	var live: Node = stand.call(audio, MusicalStroke.Pace.LIVE)
	live.tape = Tape.new()
	live.tape.seed_value = audio.get_variation_seed()
	live.tape.enter_scene(0, 120.0)
	live.playing = true
	audio.set_playing(true)
	# Avanza la obra esos segundos y devuelve lo más que ha sonado su capa en la segunda mitad.
	var go := func(seconds: float) -> float:
			var most := 0.0
			var began := Time.get_ticks_usec()
			var last := began
			while last - began < 1.0e6 * seconds:
				await process_frame
				var now := Time.get_ticks_usec()
				live.advance((now - last) * 1.0e-6)
				last = now
				if now - began > 0.5e6 * seconds:
					most = maxf(most, audio.get_layer_levels()[0])
			return most
	var draw := func(y: float) -> void:
			live.begin_stroke(1, 6, Brushes.Nib.NORMAL, 1, Vector2(300, y), 0.5, 0.5, Vector2(576, 324))
			live.sound_drawing()
			for x in range(310, 700, 10):
				live.extend_to(Vector2(x, y), 0.6)
			live.finish_drawing()
	await go.call(0.3)
	draw.call(300.0)
	var levels := [await go.call(1.5)]
	_check(live.toggle(Vector2(500, 304)), "Un toque encuentra el trazo")
	levels.append(await go.call(1.9))
	draw.call(330.0)
	levels.append(await go.call(1.5))
	_check(levels[0] > 0.003 and levels[1] < 0.02 * levels[0] and levels[2] > 0.003, "  calla en el motor, y uno nuevo encima suena en su misma capa %s" % [levels])
	_check(live.pool.layers.size() == 1 and live.strokes[0].muted and not live.strokes[1].muted, "  sin despertar al primero")
	audio.set_playing(false)

	var score: Node = audio.new_score()
	root.add_child(score)
	var writer: Node = stand.call(score, MusicalStroke.Pace.BLIND)
	var reel: RefCounted = live.tape.reel({0: 16.0})
	reel.open(writer)
	writer.playing = true
	while score.get_clock_beat() < reel.beats:
		reel.play_to(writer, score.get_clock_beat())
		writer.advance(1.0 / 30.0)
		score.advance(1.0 / 30.0)
	score.finish(reel.beats)
	_check(writer.outline() == live.outline(), "Repetida a ciegas, los mismos apagados")
	var off: float = reel.takes[-2].start # Los de la repetición, que quita los ratos muertos
	var over: float = reel.takes[-1].start
	var path := OS.get_temp_dir().path_join("chroma_toque_%d.wav" % OS.get_process_id())
	var began_writing: bool = audio.start_score_export(score, path)
	while audio.get_export_state() == 1:
		await process_frame
	var bytes := FileAccess.get_file_as_bytes(path)
	var heard := func(from: float, to: float) -> int:
			return _loudest_in(bytes.slice(0, 44 + 6 * int(48000 * to)).slice(44 + 6 * int(48000 * from) - 44))
	var parts := [heard.call(0.5 * off - 0.6, 0.5 * off), heard.call(0.5 * over - 0.7, 0.5 * over - 0.1), heard.call(0.5 * over + 0.4, 0.5 * over + 1.2)]
	_check(began_writing and parts[0] > 300 and parts[1] < parts[0] / 10 and parts[2] > 300, "  y en su .wav calla y vuelve en su sitio %s" % [parts])
	writer.get_parent().free()
	live.get_parent().free()
	score.free()
	audio.free()
	DirAccess.remove_absolute(path)


## Lo más que da cada capa en esos segundos.
func _peaks(audio: Node, seconds: float) -> PackedFloat32Array:
	var peaks := PackedFloat32Array()
	peaks.resize(12)
	var begin := Time.get_ticks_msec()
	while Time.get_ticks_msec() - begin < seconds * 1000.0:
		await process_frame
		var levels: PackedFloat32Array = audio.get_layer_levels()
		for id in 12:
			peaks[id] = maxf(peaks[id], levels[id])
	return peaks
