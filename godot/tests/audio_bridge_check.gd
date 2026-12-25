extends SceneTree
## Comprobación automática y silenciosa del puente contra el dispositivo real.
## godot --headless --path godot --script res://tests/audio_bridge_check.gd

var _failures := 0


func _initialize() -> void:
	_check(ProjectSettings.get_setting("audio/driver/driver") == "Dummy", "Driver de Godot: Dummy")
	_check(ClassDB.class_exists("AudioBridge"), "AudioBridge registrada")
	if _failures == 0:
		await _check_bridge()
	print("TODO CORRECTO" if _failures == 0 else "HAY FALLOS")
	quit(0 if _failures == 0 else 1)


func _check_bridge() -> void:
	# Sin tipo estático: así el script compila aunque falte la extensión.
	var audio: Node = ClassDB.instantiate("AudioBridge")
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
	audio.update_layer_modulation(1, 0.5, 0.0, 0.02, 0.0, 0.0) # Salvo la viola, casi inaudible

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
	await _check_export()


## La papelera y Deshacer en el mismo instante: doce bajas, doce altas y sus formas. Nada se pierde en la cola.
func _check_all_back(audio: Node) -> void:
	audio.set_muted(true) # Los niveles se miden igual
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
	audio.set_muted(false)


func _check_scenes(audio: Node) -> void:
	var names: Array = audio.get_scenes().map(func(s: Dictionary) -> String: return s.name)
	_check(names == ["Brasas", "Alba", "Bruma", "Marea", "Constelación"], "Las cinco escenas propias")
	_check(audio.get_active_scene() == 0 and audio.get_pending_scene() == -1, "Arranca en Brasas, sin nada en cola")
	_check(audio.load_scene("esto no es una escena").is_empty() and audio.get_scenes().size() == 5,
			"Un archivo que no es una escena se descarta")
	var text := "chroma-scene 1\nname Inventada\nmode CMajor\nbpm 90\nchord 4 0 0 0 4 7\nchord 4 5 5 5 9 0"
	var info: Dictionary = audio.load_scene(text)
	_check(info == {"id": 5, "name": "Inventada", "minor": false, "chords": 2, "form": PackedInt32Array([0])}, "load_scene añade una escena")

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
	audio.set_muted(true) # Existe y no para nada
	audio.set_muted(false)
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
	var audio: Node = ClassDB.instantiate("AudioBridge")
	root.add_child(audio)
	audio.start_audio()
	var folder := OS.get_temp_dir().path_join("chroma_puente_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("canción.wav")
	_check(not audio.start_export(path), "Sin trazos no hay nada que exportar")
	audio.set_scene(1)
	audio.set_muted(true)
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


func _check(ok: bool, label: String) -> void:
	print("[%s] %s" % [" OK " if ok else "FALLO", label])
	if not ok:
		_failures += 1
