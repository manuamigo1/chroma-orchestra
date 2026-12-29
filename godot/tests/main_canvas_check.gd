extends SceneTree
## Comprobación automática y silenciosa del lienzo: simula los gestos del usuario.
## godot --headless --path godot --script res://tests/main_canvas_check.gd
## Sin --headless compila además el shader y compara su deformación con la de la CPU.
## Con `-- --shots=<carpeta>` guarda capturas; con `-- --only=<grupo>[,<grupo>]` pasa solo esos de GROUPS, y se
## pueden lanzar a la vez.

const MainCanvas := preload("res://scripts/main_canvas.gd")
const FakeAudioBridge := preload("res://tests/fake_audio_bridge.gd")
const ForceField := preload("res://scripts/force_field.gd")
const AudioLayer := preload("res://scripts/audio_layer.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const RoleSound := preload("res://scripts/role_sound.gd")
const Palette := preload("res://scripts/stroke_palette.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const StrokeGesture := preload("res://scripts/stroke_gesture.gd")
const Papers := preload("res://scripts/papers.gd")
const GraphiteLine := preload("res://scripts/graphite_line.gd")
const LandShape := preload("res://scripts/land_shape.gd")
const Brushes := preload("res://scripts/brushes.gd")
const PaintBox := preload("res://ui/paint_box.gd")
const EraserCursor := preload("res://scripts/eraser_cursor.gd")
const Toolbar := preload("res://ui/toolbar.gd")
const Welcome := preload("res://ui/welcome.gd")
const SceneCard := preload("res://ui/scene_card.gd")
const IconButton := preload("res://ui/icon_button.gd")
const CanvasBackground := preload("res://scripts/canvas_background.gd")
const Tape := preload("res://scripts/tape.gd")
const Reel := preload("res://scripts/reel.gd")
const Painting := preload("res://scripts/painting.gd")
const Mirror := preload("res://scripts/mirror.gd")
const FieldGroup := preload("res://scripts/field_group.gd")
const Replay := preload("res://scripts/replay.gd")
const ReplayAudio := preload("res://scripts/replay_audio.gd")
const TimelineStrip := preload("res://ui/timeline_strip.gd")
const BalanceSheet := preload("res://ui/balance_sheet.gd")
const WorkFile := preload("res://scripts/work_file.gd")
const WorkKeeper := preload("res://scripts/work_keeper.gd")
const WorkCover := preload("res://scripts/work_cover.gd")
const Work := preload("res://scripts/work.gd")
const Notebook := preload("res://ui/notebook.gd")
const ScorePainter := preload("res://scripts/score_painter.gd")
const GreatWave := preload("res://scripts/great_wave.gd")
const Bow := preload("res://scripts/bow.gd")

const GROUPS: Array[String] = ["trazos", "grosor", "capas", "herramientas", "matices", "espejo", "escenas", "biomas", "portada", "gestos", "goma",
		"fondos", "papel", "paisaje", "grafito", "arranque", "equilibrio", "cinta", "repeticion", "obras", "rehacer", "cuaderno", "pieza", "ola", "ventana", "arco", "vuelta", "apagar", "gotas", "seda", "soplo", "coste"]
const SIZE := Vector2i(1152, 648)
## Herramienta y pigmento con los que se toca cada papel: cello, viola, arpa, clarinete y celesta.
const PICKS := [[0, 0], [1, 6], [3, 7], [2, 8], [3, 14]]

var _failures := 0
var _canvas: Node2D
var _audio: FakeAudioBridge
var _shots := ""
var _only := PackedStringArray()


func _runs(group: String) -> bool:
	return _only.is_empty() or group in _only


func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--shots="):
			_shots = argument.trim_prefix("--shots=")
		elif argument.begins_with("--only="):
			_only = argument.trim_prefix("--only=").split(",")
	if Array(_only).any(func(group: String) -> bool: return group not in GROUPS):
		push_error("Grupo desconocido: %s" % [_only])
		quit(1)
		return
	root.size = SIZE
	if DisplayServer.get_name() == "headless": # Su ventana es siempre de 64 x 64
		root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
		root.content_scale_size = SIZE

	await _open_app(_make_scenes_folder(), false)
	_remove_scenes_folder()

	_check_start()
	if _runs("trazos"):
		await _check_touch()
		await _check_finger()
		await _check_drawing()
		await _check_sound_on_release()
		await _check_twelve()
		await _check_deformation()
		await _check_temporary_deform()
		await _check_toolbar()
		await _check_instruments()
	if _runs("grosor"):
		await _check_nib_widths()
		_check_nib_sound()
		await _check_nib_eraser()
		await _check_eraser_pace()
		await _check_nib_buttons()
		await _check_nib_look()
	if _runs("capas"):
		await _check_shared_layers()
		await _check_group_sound()
		await _check_many_strokes()
	if _runs("herramientas"):
		await _check_brushes()
		await _check_brush_shapes()
		await _check_masks()
	if _runs("matices"):
		await _check_shades()
		await _check_shades_in_groups()
		await _check_shades_load()
		await _check_shades_look()
	if _runs("espejo"):
		await _check_mirror_sound()
		await _check_mirror_button()
		await _check_mirror_land()
		_check_mirror_push()
		await _check_mirror_touch()
		await _check_mirror()
	if "coste" in _only: # Solo si se pide: es una medida, no una comprobación
		if "fondos" in _only:
			await _measure_covered()
		elif "gotas" in _only:
			await _measure_loose()
		elif "seda" in _only:
			await _measure_rubbed(Brushes.WATERCOLOR)
		elif "soplo" in _only:
			await _measure_rubbed(Brushes.PENCIL)
		else:
			await _measure_land()
			await _measure_mirror()
	if _runs("escenas"):
		_check_library()
		await _check_scene_change()
		await _check_jump()
		await _check_scene_strip()
		await _check_sections()
	if _runs("biomas"):
		await _check_biomes()
		_check_shuffle()
	if _runs("portada"):
		_check_welcome_layout()
		await _check_welcome()
	if _runs("gestos"):
		_check_gesture_shapes()
		await _check_anchor()
		await _check_held_notes()
	if _runs("goma"):
		await _check_eraser()
		await _check_cutting()
		await _check_pen_eraser()
	if _runs("fondos") and "coste" not in _only:
		await _check_covered_paper()
		await _check_backgrounds()
		await _check_activity()
	if _runs("papel"):
		await _check_paper_choice()
		await _check_ink()
		await _check_tight_turns()
		await _check_calm_ink()
		await _check_light_turns()
	if _runs("paisaje"):
		await _check_land()
		await _check_land_eraser()
		await _check_clear()
		await _check_land_depths()
		await _check_old_land()
		if DisplayServer.get_name() != "headless":
			await _check_land_order()
			await _check_land_sketch()
	if _runs("grafito"):
		await _check_graphite()
		await _check_graphite_eraser()
		await _check_graphite_catch()
		await _check_graphite_limit()
		if DisplayServer.get_name() != "headless":
			await _check_graphite_look()
	if _runs("arranque"):
		await _check_silence()
		await _check_hints()
	if _runs("equilibrio"):
		await _check_balance()
		await _check_balance_look()
		await _check_export()
	if _runs("cinta"):
		_check_tape_pauses()
		_check_tape_start()
		_check_tape_scenes()
		await _check_tape_records()
		await _check_tape_replays()
	if _runs("repeticion"):
		await _check_replay()
		await _check_film()
	if _runs("obras"):
		await _start_blank()
		await _check_autosave()
		await _check_open_work()
		await _check_old_work()
		await _check_pages()
		if DisplayServer.get_name() != "headless":
			await _check_cover()
		_check_broken_works()
	if _runs("rehacer"):
		await _check_redo_steps()
		await _check_redo_sound()
		await _check_redo_forgets()
		await _check_redo_tape()
		await _check_redo_works()
		await _check_redo_buttons()
	if _runs("cuaderno"):
		_check_days()
		_check_throwing_away()
		await _check_notebook()
		await _check_classics()
	if _runs("pieza"):
		await _check_piece_layers()
		await _check_piece_work()
		_check_piece_tape()
		await _check_piece_cues()
	if _runs("ola"):
		_check_wave_gestures()
		await _check_wave_painted()
	if _runs("ventana"):
		await _check_window_fit()
		await _check_window_pen()
		await _check_window_margins()
		await _check_window_hills()
		await _check_window_works()
		await _check_window_replay()
		if DisplayServer.get_name() != "headless":
			await _check_window_look()
			await _check_window_cover()
	if _runs("arco"):
		await _check_bow_button()
		await _check_bow_live()
		await _check_bow_still()
		await _check_bow_layers()
		_check_bow_cadence()
		await _check_bow_eraser()
		await _check_bow_history()
		await _check_bow_tape()
		await _check_bow_work()
		if DisplayServer.get_name() != "headless":
			await _check_bow_look()
	if _runs("vuelta"):
		_check_bow_passes()
		await _check_bow_return()
		await _check_bow_return_replayed()
		if DisplayServer.get_name() != "headless":
			await _check_bow_return_look()
	if _runs("apagar"):
		await _check_mute_touch()
		await _check_mute_groups()
		await _check_mute_full()
		await _check_mute_history()
		await _check_mute_bows()
		await _check_mute_cues()
		await _check_mute_works()
		if DisplayServer.get_name() != "headless":
			await _check_mute_look()
	if _runs("gotas") and "coste" not in _only:
		await _check_loose_button()
		await _check_loose_live()
		await _check_loose_room()
		await _check_loose_eraser()
		await _check_loose_muting()
		await _check_loose_works()
		await _check_loose_ring()
		await _check_loose_ring_replayed()
		if DisplayServer.get_name() != "headless":
			await _check_loose_look()
			await _check_loose_ring_look()
	if _runs("seda") and "coste" not in _only:
		await _check_silk_button()
		await _check_silk_room()
		await _check_silk_works()
		if DisplayServer.get_name() != "headless":
			await _check_silk_look()
			await _check_silk_return_look()
	if _runs("soplo") and "coste" not in _only:
		await _check_blow_button()
		await _check_blow_shape()
		await _check_blow_room()
		await _check_blow_by_hand()
		await _check_blow_works()
		if DisplayServer.get_name() != "headless":
			await _check_blow_look()
			await _check_blow_return_look()
	_check(_audio.errors == 0, "Ninguna orden invalida al puente (%d)" % _audio.errors)
	if DisplayServer.get_name() != "headless" and "coste" not in _only:
		if _runs("espejo"):
			await _check_gpu_mirror()
		await _check_gpu_matches_cpu()
		await _check_gpu_paper()
	DirAccess.remove_absolute(_memory())
	print("TODO CORRECTO" if _failures == 0 else "HAY FALLOS")
	quit(0 if _failures == 0 else 1)


## Antes que nada: lo que solo es cierto recién abierta la app, se pase el grupo que se pase.
func _check_start() -> void:
	_check(_canvas._pigments == Brushes.HOME_PIGMENT, "Cada herramienta arranca con el pigmento que mejor le va")
	_check(_painting().background.biome == _brasas() and _painting().background.wave == 1.0, "El lienzo arranca con el fondo de su bioma")


func _check_touch() -> void:
	_check(_audio.playing, "El motor arranca ya en marcha")
	_button(Vector2(300, 300), true)
	_check(_audio.added == 1 and _audio.layers.has(0), "Suena nada mas apoyar, en el mismo evento")
	_check(absf(_audio.layers[0].pan - (600.0 / 1152 - 1.0)) < 0.01, "Paneo inicial segun la X")
	_motion(Vector2(312, 300), 0.5)
	_button(Vector2(312, 300), false)
	_check(_audio.layers.is_empty() and _audio.removed == 1 and _painting().strokes.is_empty(),
			"Un roce de 12 px se descarta y se calla")
	_line(Vector2(300, 300), Vector2(330, 300), 0.5, 6)
	_check(_painting().strokes.size() == 1, "Un trazo de 30 px si cuenta")
	_canvas.clear()


## La presión del dedo sale de su velocidad, y la del lápiz ni se entera. Apagado, vale la que mande la pantalla.
func _check_finger() -> void:
	await _start_blank()
	var stylus: Node = _canvas._stylus
	var used: Array[float] = []
	var listen := func(sample: Object) -> void:
			if sample.is_down:
				used.append(sample.pressure)
	stylus.sampled.connect(listen)
	var slide := func(step: float, tilt := Vector2.ZERO) -> float: # Devuelve la última presión
			used.clear()
			var at := Vector2(200, 300)
			_touch(at, true)
			var before := Time.get_ticks_usec()
			var began := before
			while before - began < 350000:
				await _frames(1)
				var now := Time.get_ticks_usec()
				at.x += step * (now - before) * 1e-6
				before = now
				var event := InputEventScreenDrag.new()
				event.position = at
				event.pressure = 0.4
				event.tilt = tilt
				root.push_input(event, true)
			_touch(at, false)
			_canvas.clear()
			return used[-1]
	var pen := func() -> Array:
			used.clear()
			_button(Vector2(200, 300), true)
			for i in range(1, 21):
				_motion(Vector2(200 + 12 * i, 300), 0.3 + 0.02 * i)
			_button(Vector2(440, 300), false)
			_canvas.clear()
			return used.duplicate()
	_check(stylus.finger_by_speed, "La presion del dedo sale de su velocidad de serie")
	stylus.finger_by_speed = false
	pen.call()
	var pen_before: Array = pen.call()
	_check(is_equal_approx(await slide.call(200.0), 0.4) and is_equal_approx(await slide.call(1800.0), 0.4), "  y sin eso, usa la que manda la pantalla")
	pen.call()
	stylus.finger_by_speed = true
	var slow: float = await slide.call(60.0)
	_check(absf(used[0] - 0.5) < 1e-6 and slow > 0.7, "Un dedo lento aprieta mas (%.2f)" % slow)
	var jump := 0.0
	var fast: float = await slide.call(1800.0)
	for i in range(1, used.size()):
		jump = maxf(jump, absf(used[i] - used[i - 1]))
	var usual: float = await slide.call(400.0) # A la velocidad a la que se dibuja
	_check(slow - usual > 0.2 and usual - fast > 0.2, "  y uno normal queda en medio (%.2f)" % usual)
	_check(fast < 0.2 and fast >= 0.11, "  y uno rapido, menos (%.2f), sin saltos (%.3f)" % [fast, jump])
	_check(is_equal_approx(await slide.call(1800.0, Vector2(0.3, 0.1)), 0.4), "  con inclinacion es un lapiz: manda su presion")
	_check(pen.call() == pen_before, "  y el de la Wacom da las mismas muestras, una a una")
	stylus.sampled.disconnect(listen)
	await _start_blank()


func _check_drawing() -> void:
	# Trazo con presión de lápiz: suave, fuerte y suave.
	var pressure := func(t: float) -> float: return 0.15 + 0.8 * sin(PI * t)
	_button(_wave(0.0), true)
	var expressions: Array[float] = []
	var pans: Array[float] = []
	for i in range(1, 91):
		_motion(_wave(i / 90.0), pressure.call(i / 90.0))
		if i % 2 == 0:
			await _seconds(0.015)
			expressions.append(_audio.layers[0].expression)
			pans.append(_audio.layers[0].pan)
	_check(expressions[3] < 0.55 and expressions.max() > 0.85 and expressions[-1] < 0.6,
			"Al dibujar, la presion mueve la expresion (%.2f - %.2f - %.2f)"
			% [expressions[3], expressions.max(), expressions[-1]])
	_check(pans[0] < -0.5 and pans[-1] > 0.4, "Al dibujar, el paneo sigue al lapiz (%.2f a %.2f)" % [pans[0], pans[-1]])
	_button(_wave(1.0), false)

	var stroke: MusicalStroke = _painting().strokes[0]
	var worst := 0.0
	var sharpest := 0.0
	var mean := 0.0
	for i in range(1, stroke.points.size()):
		var segment := stroke.points[i] - stroke.points[i - 1]
		worst = maxf(worst, absf(segment.length() - stroke.SPACING))
		mean += stroke.points[i].x / (stroke.points.size() - 1)
		if i > 1:
			sharpest = maxf(sharpest, absf((stroke.points[i - 1] - stroke.points[i - 2]).angle_to(segment)))
	_check(worst < 0.01 and sharpest < deg_to_rad(20), "Curva suave con puntos cada 8 px (%.3f, %.0f grados)" % [worst, rad_to_deg(sharpest)])
	var thickest: float = Array(stroke.pressures).max()
	_check(stroke.pressures[3] < 0.35 and thickest > 0.8, "La presion del lapiz llega al trazo")
	await _seconds(2.5)
	_check(absf(_audio.layers[0].pan - (2.0 * mean / SIZE.x - 1.0)) < 0.02, "Al soltar, paneo en la X media")
	_check(absf(_audio.layers[0].expression - MusicalStroke.REST_EXPRESSION) < 0.01, "Al soltar, expresion de reposo")
	_canvas.clear()


## El ancho de cada punta con el lápiz flojo, a medias y a fondo, de noche y en cada material.
func _check_nib_widths() -> void:
	await _start_blank()
	var widths := {} # punta -> [ancho de noche con cada presión]
	var loads := {}
	var wrong := 0
	for nib in 3:
		widths[nib] = []
		loads[nib] = []
		for pressure: float in [0.2, 0.5, 0.9]:
			var stroke := _stroke_with(nib, 0, func(_t: float) -> float: return pressure)
			var middle := stroke.points.size() / 2
			widths[nib].append(2.0 * stroke._light_widths[middle])
			loads[nib].append(stroke._loads.duplicate())
			for brush in 4:
				var other := _stroke_with(nib, brush, func(_t: float) -> float: return pressure)
				var ink: Vector2 = MusicalStroke.INK_HALF_WIDTH[other.medium]
				var part := inverse_lerp(ink.x, ink.y, other._ink_widths[middle])
				var span: Vector2 = Brushes.NIBS[nib]
				wrong += int(absf(part - lerpf(span.x, span.y, minf(pressure / 0.85, 1.0))) > 0.08) # El pulso de la mano mueve hasta un 7 %
			_canvas.clear()
	print("       anchos de noche: fina %s, normal %s, gruesa %s" % [widths[0], widths[1], widths[2]])
	var near := func(got: Array, asked: Array) -> bool:
			return range(3).all(func(i: int) -> bool: return absf(got[i] - asked[i]) < 0.08 * asked[i] + 0.5)
	_check(near.call(widths[0], [7.0, 13.0, 20.0]) and near.call(widths[1], [23.0, 53.0, 88.0]) and near.call(widths[2], [55.0, 70.0, 88.0]),
			"Cada punta va de su ancho minimo al maximo con la presion")
	_check(wrong == 0, "  tambien en los cuatro materiales de papel")
	_check(widths[2][2] == widths[1][2], "  y la gruesa, a fondo, no pasa de la normal")
	_check(loads[0] == loads[1] and loads[1] == loads[2], "La carga depende solo de la presion, no de la punta")

	# La normal, con la cuenta de antes de que hubiera puntas: ni un bit de diferencia.
	var stroke := _stroke_with(Brushes.Nib.NORMAL, 0, func(t: float) -> float: return 0.05 + 0.94 * absf(sin(7.0 * t)))
	var count := stroke.points.size()
	var expected := PackedFloat32Array()
	for i in count:
		var into := pow(minf((i + 0.3) / 5.0, 1.0), 0.6)
		var away := pow(minf((count - 1 - i) / 8.0, 1.0), 0.6)
		var hand := 1.0 + 0.04 * sin(i * 0.21 + stroke.grain * 9.0) + 0.03 * sin(i * 0.57 + stroke.grain * 31.0)
		var end := into * away * 1.0
		var width := minf(stroke.pressures[i] / 0.85, 1.0) * hand * end
		expected.append(maxf(MusicalStroke.LIGHT_HALF_WIDTH.x * (0.45 + 0.55 * end) + (MusicalStroke.LIGHT_HALF_WIDTH.y - MusicalStroke.LIGHT_HALF_WIDTH.x) * width, 0.5))
	_check(count > MusicalStroke.FULL_TIPS and stroke._light_widths == expected, "La punta normal mide lo mismo que antes, bit a bit (%d puntos)" % count)
	_canvas.clear()


## Un trazo largo, sin pasar por la barra ni por el lápiz. `pressure` va de 0 a 1 del recorrido.
func _stroke_with(nib: int, brush: int, pressure: Callable) -> MusicalStroke:
	_painting().begin_stroke(brush, Brushes.HOME_PIGMENT[brush], nib, 1, Vector2(150, 300), pressure.call(0.0), 0.37)
	for i in range(1, 61):
		_painting().extend_to(Vector2(150 + 14 * i, 300 + 60 * sin(i * 0.15)), pressure.call(i / 60.0))
	_painting().finish_drawing()
	return _painting().strokes[-1]


## Lo mismo pintado con las tres puntas, a paso fijo: el motor recibe las mismas órdenes en cada fotograma. Sin goma, que sí
## se lleva algo más de un trazo ancho: sigue lo que se ve.
func _check_nib_sound() -> void:
	var heard := []
	var widest := []
	for nib in 3:
		var stage := SubViewport.new()
		stage.size = SIZE
		stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var painting: Painting = load("res://scenes/painting.tscn").instantiate()
		var bridge := FakeAudioBridge.new()
		bridge.scenes = _audio.scenes
		bridge.playing = true
		stage.add_child(bridge)
		painting.audio = bridge
		root.add_child(stage)
		stage.add_child(painting)
		painting.home = _brasas()
		var log := []
		var step := func() -> void:
				bridge.beat += 1.0 / 15.0
				painting.advance(1.0 / 30.0)
				painting.show_sound(1.0 / 30.0)
				var now := [bridge.added, bridge.removed, bridge.touched, bridge.errors]
				for id: int in bridge.layers:
					var layer: FakeAudioBridge.Layer = bridge.layers[id]
					now.append([id])
					for property in layer.get_property_list():
						if property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
							now[-1].append(layer.get(property.name))
				log.append(now)
		for brush in 4:
			painting.begin_stroke(brush, Brushes.HOME_PIGMENT[brush], nib, 4 if brush == 1 else 1, Vector2(150, 120 + 130 * brush), 0.4, 0.37)
			painting.sound_drawing()
			for i in range(1, 41):
				painting.extend_to(Vector2(150 + 20 * i, 120 + 130 * brush + 30 * sin(0.3 * i)), 0.5 + 0.45 * sin(0.4 * i))
				if i % 2 == 0:
					step.call()
			painting.finish_drawing()
			step.call()
		for i in 60:
			step.call()
		heard.append(bytes_to_var(var_to_bytes(log)))
		widest.append(painting.strokes[0]._light_widths.duplicate())
		stage.free()
	_check(heard[0].size() == 144 and heard[0][-1].size() == 8 and heard[0][-1][3] == 0, "Cuatro capas durante %d fotogramas" % heard[0].size())
	_check(widest[0] != widest[1] and widest[1] != widest[2], "  con tres dibujos distintos")
	for i in heard[0].size():
		if heard[0][i] != heard[1][i] or heard[1][i] != heard[2][i]:
			print("       distinto en el fotograma %d: %s  /  %s  /  %s" % [i, heard[0][i], heard[1][i], heard[2][i]])
			break
	_check(heard[0] == heard[1] and heard[1] == heard[2], "Las tres puntas suenan igual: mismas ordenes al motor, fotograma a fotograma")


## La goma y los matices siguen el ancho que se ve.
func _check_nib_eraser() -> void:
	await _start_blank()
	var cut := []
	var shaded := []
	for nib in 3:
		var stroke := _stroke_with(nib, 0, func(_t: float) -> float: return 0.9)
		var at := stroke.points[60] + Vector2(0.0, 32.0)
		shaded.append(stroke.paint_shade(0, at, 12.0, 0.8, false))
		cut.append(stroke.cut(at, 12.0, false))
		_canvas.clear()
	_check(cut == [false, true, true] and shaded == [false, true, true], "A 32 px del eje, la goma y los matices tocan un trazo ancho y no uno fino %s %s" % [cut, shaded])


## Las mismas pasadas de goma, y un matiz después, con los fotogramas repartidos de otra manera: se llevan los mismos puntos.
func _check_eraser_pace() -> void:
	await _start_blank()
	const PASSES := 60
	var random := RandomNumberGenerator.new()
	for ink: bool in [false, true]:
		_painting().background.show_paper(Papers.SHEET if ink else Papers.STARS, 0, Vector2.ZERO, true)
		var different := PackedInt32Array([0, 0, 0])
		var cuts := 0
		for nib in 3:
			for i in PASSES:
				var left := []
				for pace: int in [1, 2, 5, 1000]: # Muestras del lápiz en cada fotograma
					random.seed = i
					var stroke := _stroke_with(nib, i % 4, func(t: float) -> float: return 0.3 + 0.6 * absf(sin(i + 5.0 * t)))
					for turn in 2: # La segunda pasa junto a los cortes de la primera
						var from := Vector2(random.randf_range(150, 990), random.randf_range(180, 260))
						var to := Vector2(from.x + random.randf_range(-160, 160), random.randf_range(340, 420))
						var radius := random.randf_range(9, 26)
						_painting().begin_erase(from, radius, false)
						for k in range(1, 25):
							_painting().erase_to(from.lerp(to, k / 24.0), radius)
							if k % pace == 0:
								_painting().tidy()
						_painting().end_erase()
						stroke.paint_shade(turn, from.lerp(to, 0.5) + Vector2(20, 0), 24.0, 0.8, ink)
					left.append([stroke.gone, stroke.shades])
					cuts += int(stroke.gone.has(1))
					_canvas.clear()
				different[nib] += int(left.any(func(other: Array) -> bool: return other != left[0]))
		_check(cuts > 6 * PASSES and different == PackedInt32Array([0, 0, 0]), "La goma borra lo mismo vayan como vayan los fotogramas, %s (distintas de %d: fina, normal y gruesa, %s)" % ["en papel" if ink else "de noche", PASSES, different])
	_painting().background.show_paper(_brasas().paper, 0, Vector2.ZERO, true)


func _check_nib_buttons() -> void:
	await _start_blank()
	var paints: PaintBox = _canvas.get_node("%PaintBox")
	var drop: IconButton = _ui("PigmentButton")
	await _pick(0)
	var usual := drop.icon_size
	await _click(drop)
	await _seconds(0.4)
	_check(paints.get_node("%Nibs").visible and paints._nib == Brushes.Nib.NORMAL, "La caja enseña las tres puntas, con la normal marcada")
	var screen := Rect2(Vector2.ZERO, SIZE)
	_check(range(3).all(func(i: int) -> bool: return screen.encloses(paints.nib_of(i).get_global_rect())) and screen.encloses(paints._panel.get_global_rect())
			and not paints._panel.get_global_rect().intersects(_ui("Sheet").get_global_rect()), "  dentro de la pantalla y sin tapar la barra")
	await _shot("90_caja_puntas")
	await _click(_ui("EraseButton")) # La caja sigue abierta
	await _click(paints.nib_of(Brushes.Nib.FINE))
	_check(paints._nib == Brushes.Nib.FINE and drop.icon_size < usual and _canvas._mode == Toolbar.Mode.PAINT, "Elegir la fina encoge la gota y vuelve a pintar")
	_line(Vector2(200, 200), Vector2(700, 220), 0.9)
	await _pick(1)
	_check(drop.icon_size == usual and paints._nib == Brushes.Nib.NORMAL, "Otra herramienta lleva la suya")
	if not paints.is_open:
		await _click(drop)
	await _click(paints.nib_of(Brushes.Nib.THICK))
	_check(drop.icon_size > usual, "  y la gruesa agranda la gota")
	_line(Vector2(200, 400), Vector2(700, 420), 0.9)
	await _pick(0)
	_check(paints._nib == Brushes.Nib.FINE and _canvas._nibs[1] == Brushes.Nib.THICK, "Cada herramienta recuerda su punta")
	_check(_painting().strokes.map(func(stroke: MusicalStroke) -> int: return stroke.nib) == [Brushes.Nib.FINE, Brushes.Nib.THICK], "  y cada trazo se queda con la suya")
	var takes: Array = _canvas.tape.takes.filter(func(take: Tape.Take) -> bool: return take.kind == Tape.Kind.STROKE)
	_check(takes.map(func(take: Tape.Take) -> int: return take.settings.nib) == [Brushes.Nib.FINE, Brushes.Nib.THICK], "  tambien en la cinta")
	await _click(_ui("LandButton"))
	_check(not paints.get_node("%Nibs").visible and drop.icon_size == usual, "Las formas del paisaje no tienen punta")
	await _click(_ui("LandButton"))
	_check(paints.get_node("%Nibs").visible and paints._nib == Brushes.Nib.FINE, "  y al volver a la musica, la de antes")
	_canvas._nibs = [Brushes.Nib.NORMAL, Brushes.Nib.NORMAL, Brushes.Nib.NORMAL, Brushes.Nib.NORMAL] as Array[Brushes.Nib]
	_canvas._show_brush()
	await _start_blank()


## Con --shots, para verlas: cada herramienta con sus tres puntas, del roce a fondo.
func _check_nib_look() -> void:
	if _shots.is_empty() or DisplayServer.get_name() == "headless":
		return
	for skin: Array in [[Papers.SHEET, "papel"], [Papers.STARS, "noche"]]:
		_painting().background.show_paper(skin[0], 0, Vector2.ZERO, true)
		for brush in 4:
			for nib in 3:
				var from := Vector2(60 + 360 * nib, 90 + 125 * brush)
				_painting().begin_stroke(brush, Brushes.HOME_PIGMENT[brush], nib, 1, from, 0.05)
				for i in range(1, 41):
					_painting().extend_to(from + Vector2(7.5 * i, 22 * sin(i * 0.16)), 0.05 + 0.9 * i / 40.0)
				_painting().finish_drawing()
		await _seconds(2.5)
		await _shot("92_puntas_" + skin[1])
		_painting().clear(false)
	await _start_blank()


func _check_sound_on_release() -> void:
	await _click(_ui("TouchButton"))
	var before := _audio.added
	_button(Vector2(200, 200), true)
	for x in range(200, 400, 10):
		_motion(Vector2(x, 200), 0.6)
	await _frames(2)
	_check(_audio.added == before, "Con 'Al tocar' desactivado, dibujar es silencioso")
	_button(Vector2(400, 200), false)
	_check(_audio.added == before + 1, "  y suena al soltar")
	_button(Vector2(500, 200), true)
	_button(Vector2(500, 200), false)
	_check(_audio.added == before + 1, "  un roce ni siquiera llega al motor")
	await _click(_ui("TouchButton"))
	_canvas.clear()


func _check_twelve() -> void:
	await _click(_ui("PlayButton"))
	_check(not _audio.playing, "Pausa detiene el motor")
	for i in 12:
		await _pick(i % 5)
		var x := 110.0 + 320.0 * (i % 3)
		_line(Vector2(x, 90 + 120 * (i / 3)), Vector2(x + 260, 130 + 120 * (i / 3)), 0.3 + 0.05 * i)
	var patterns := _audio.layers.values().map(func(l: FakeAudioBridge.Layer) -> int: return l.pattern)
	_check(_audio.layers.size() == 12 and patterns.slice(0, 6) == [0, 1, 2, 3, 4, 0],
			"En pausa se pintan 12 trazos separados, cada uno con su capa")
	_line(Vector2(800, 550), Vector2(1100, 550), 0.6)
	_check(_audio.layers.size() == 12 and _painting().strokes.size() == 13, "El trazo 13 se une a una capa")
	_check(_ui("CountLabel").text == "13 trazos" and "12 de 12" in _hint_text("CountLabel"),
			"Contador de trazos, con los grupos en su aviso")
	await _click(_ui("PlayButton"))
	_check(_audio.playing, "Reanudar")
	_audio.beat = 4.0
	await _shot("1_doce_trazos")

	_key(KEY_Z, true, true)
	_check(_audio.layers.size() == 12 and _painting().strokes.size() == 12, "Ctrl+Z quita el 13 sin tocar las capas")
	_key(KEY_Z, true, true)
	_check(_audio.layers.size() == 11 and not _audio.layers.has(11), "  y el 12 con la suya")
	_painting().discard(_painting().strokes.pop_at(4))
	_line(Vector2(800, 550), Vector2(1100, 550), 0.6)
	_check(_painting().strokes[-1].layer_id == 4, "Se reutiliza la primera capa libre")
	_canvas.clear()
	await _seconds(0.3)


func _check_deformation() -> void:
	# Un trazo arriba y otro abajo: solo debe responder el cercano.
	await _pick(3)
	_line(Vector2(200, 180), Vector2(950, 180), 0.6)
	await _pick(1)
	_line(Vector2(200, 480), Vector2(950, 480), 0.6)
	await _seconds(2.5)
	await _click(_ui("ModeButton"))
	var near: FakeAudioBridge.Layer = _audio.layers[0]
	var far: FakeAudioBridge.Layer = _audio.layers[1]

	# Empuje lento.
	_button(Vector2(560, 180), true)
	for i in 40:
		_motion(Vector2(560, 180 - 2 * i), 0.8)
		await _seconds(0.015)
	await _seconds(0.3)
	_check(_audio.layers.size() == 2, "En Deformar no se crean trazos")
	_check(_opening(near) > 0.75 and near.reverb > MusicalStroke.REST_REVERB + 0.2,
			"Empujar abre filtro (%.2f) y reverb (%.2f)" % [near.cutoff, near.reverb])
	_check(near.expression > MusicalStroke.REST_EXPRESSION + 0.3, "La presion sube la expresion (%.2f)" % near.expression)
	_check(near.tremolo < 0.05 and near.wobble < 0.05, "Empujar despacio no agita")
	_check(_opening(far) < 0.02 and far.tremolo == 0.0, "El trazo lejano no cambia")
	await _shot("2_empuje")

	# Presión: menos fuerza, menos deformación.
	var strong: float = _painting().field.strength
	_motion(Vector2(560, 101), 0.15)
	await _seconds(0.4)
	_check(_painting().field.strength < 0.6 * strong, "Aflojar el lapiz reduce la deformacion (%.2f a %.2f)"
			% [strong, _painting().field.strength])

	# Agitación.
	var tremolo := 0.0
	var wobble := 0.0
	for i in 50:
		_motion(Vector2(560 + 130 * sin(i * 0.5), 180), 0.8)
		await _seconds(0.015)
		tremolo = maxf(tremolo, near.tremolo)
		wobble = maxf(wobble, near.wobble)
	_check(tremolo > 0.35 and wobble > 0.4, "Agitar trae tremolo (%.2f) y wobble (%.2f)" % [tremolo, wobble])
	_check(far.tremolo == 0.0 and far.wobble == 0.0, "  y tampoco afecta al lejano")

	var before := _opening(near)
	_button(Vector2(560, 180), false)
	await _frames(2)
	_check(_opening(near) > 0.4 * before, "Al soltar no hay salto")
	await _seconds(3.0)
	_check(is_zero_approx(near.tremolo) and _opening(near) < 0.02, "Tras soltar vuelve a reposo")
	await _click(_ui("ModeButton"))
	_canvas.clear()


func _check_temporary_deform() -> void:
	_line(Vector2(200, 300), Vector2(700, 300), 0.6)
	_key(KEY_SPACE, true)
	_check(_canvas.is_deforming() and _mode() == "Deformar", "Mantener Espacio deforma")
	_line(Vector2(300, 300), Vector2(400, 300), 0.6)
	_key(KEY_SPACE, false)
	_check(not _canvas.is_deforming() and _painting().strokes.size() == 1, "  y al soltarlo vuelve a Pintar")

	# Cambio a mitad de trazo, sin levantar el lápiz.
	_button(Vector2(200, 400), true)
	for x in range(200, 400, 10):
		_motion(Vector2(x, 400), 0.6)
	_key(KEY_SPACE, true)
	_check(_painting().strokes.size() == 2, "Espacio a mitad de trazo lo termina")
	_motion(Vector2(405, 400), 0.6)
	await _seconds(0.5)
	_check(_painting().field.strength > 0.5, "  y el mismo contacto ya deforma")
	_key(KEY_SPACE, false)
	_motion(Vector2(500, 400), 0.6)
	_button(Vector2(500, 400), false)
	_check(_painting().strokes.size() == 2, "  sin dejar restos al volver")
	await _seconds(0.5)

	# Botón lateral del lápiz: con la punta como clic izquierdo o solo como derecho.
	_button(Vector2(300, 300), true, MOUSE_BUTTON_RIGHT)
	_check(_canvas.is_deforming(), "Boton derecho mantenido deforma")
	_motion(Vector2(301, 300), 0.0, MOUSE_BUTTON_MASK_RIGHT)
	_check(not _canvas._stylus.current.is_down, "  sin apoyar la punta no hace nada")
	_motion(Vector2(303, 300), 0.6, MOUSE_BUTTON_MASK_RIGHT)
	_motion(Vector2(305, 300), 0.6, MOUSE_BUTTON_MASK_RIGHT)
	await _seconds(0.3)
	_check(_canvas._stylus.current.is_down and _painting().field.strength > 0.5, "  la punta sola con ese boton tambien deforma")
	_button(Vector2(305, 300), false, MOUSE_BUTTON_RIGHT)
	_check(not _canvas.is_deforming() and not _canvas._stylus.current.is_down and _painting().strokes.size() == 2,
			"  y al soltarlo vuelve a Pintar")
	await _seconds(0.5)


## Los matices: se pintan encima de los trazos, mandan a su bus y se quitan sin tocar el trazo.
func _check_shades() -> void:
	_canvas.clear()
	await _pick(3)
	_line(Vector2(200, 180), Vector2(950, 180), 0.6)
	await _pick(1)
	_line(Vector2(200, 480), Vector2(950, 480), 0.6)
	await _seconds(0.5)
	var near: FakeAudioBridge.Layer = _audio.layers[0]
	var far: FakeAudioBridge.Layer = _audio.layers[1]
	var stroke: MusicalStroke = _painting().strokes[0]
	_check(near.sends == Vector3.ZERO and stroke.shades.is_empty(), "Un trazo nace sin matices")
	await _click(_ui("ShadesButton"))
	_check(_ui("Shades").visible and not _ui("Swatches").visible and not _ui("PigmentButton").visible and _ui("InstrumentLabel").text == "Agua",
			"Matices cambia las herramientas por Agua, Eco y Brisa")
	_hover_at(Vector2(400, 300))
	await _frames(20)
	_check(_cursor().visible and _cursor().wet, "  y el pincel enseña lo que abarca")

	# Un trozo, después todo.
	var history: int = _painting().history.size()
	_line(Vector2(200, 180), Vector2(420, 180), 0.6)
	await _frames(2)
	var some := near.sends.x
	_check(_painting().strokes.size() == 2 and _painting().history.size() == history + 1 and some > 0.1 and some < 0.6, "Pintar Agua en un trozo manda algo a su bus (%.2f)" % some)
	_check(near.sends.y == 0.0 and near.sends.z == 0.0 and far.sends == Vector3.ZERO, "  solo Agua y solo en su capa")
	_line(Vector2(200, 180), Vector2(420, 180), 0.6)
	await _frames(2)
	_check(is_equal_approx(near.sends.x, some) and _painting().history.size() == history + 1, "  repasar igual no lo suma ni ocupa un Deshacer")
	_line(Vector2(180, 180), Vector2(970, 180), 0.99)
	await _frames(2)
	_check(near.sends.x > 0.95 and near.sends.x <= 1.0, "Entero y apretando, llega al tope (%.2f)" % near.sends.x)
	_line(Vector2(180, 180), Vector2(970, 180), 0.2)
	await _frames(2)
	_check(near.sends.x > 0.95, "  y un roce encima no lo rebaja")
	await _click(_ui("Shades").get_child(1))
	_line(Vector2(180, 180), Vector2(970, 180), 0.6)
	await _click(_ui("Shades").get_child(2))
	_line(Vector2(180, 180), Vector2(970, 180), 0.6)
	await _frames(2)
	_check(_ui("InstrumentLabel").text == "Brisa" and near.sends.x > 0.95 and near.sends.y > 0.5 and near.sends.z > 0.5, "Los tres caben en el mismo trazo %s" % near.sends)
	var before := near.sends
	var painted := stroke.shades

	# La goma, con un matiz en la mano.
	await _click(_ui("EraseButton"))
	_check(_mode() == "Borrar" and "la brisa" in _hint_text("EraseButton"), "Con Matices, la goma avisa de lo que quita")
	_line(Vector2(180, 180), Vector2(970, 180), 0.99)
	await _frames(2)
	_check(near.sends.z == 0.0 and near.sends.x == before.x and near.sends.y == before.y and not stroke.gone.has(1), "La goma quita solo la Brisa: ni el trazo ni los otros dos")
	await _seconds(0.05)
	_check(stroke._halo._breeze == null or not stroke._halo._breeze.visible, "  y no queda su dibujo")
	_key(KEY_Z, true, true)
	await _frames(2)
	_check(stroke.shades == painted and near.sends == before, "  Deshacer la devuelve, punto a punto")

	# La goma de siempre se lleva el trozo con sus matices.
	await _click(_ui("ShadesButton"))
	await _click(_ui("EraseButton"))
	_line(Vector2(180, 180), Vector2(560, 180), 0.99)
	await _frames(3)
	_check(stroke.gone.has(1) and stroke.shades == painted and near.sends.x > 0.95, "La goma normal quita el trozo; lo que queda sigue mojado")
	var ghosts := 0
	for mesh: ArrayMesh in stroke._halo._meshes:
		if mesh.get_surface_count() > 0:
			var arrays := mesh.surface_get_arrays(0)
			for index: int in arrays[Mesh.ARRAY_INDEX]: # Solo lo que se dibuja
				ghosts += int(arrays[Mesh.ARRAY_VERTEX][index].x < 420.0)
	_check(ghosts == 0, "  y donde ya no hay trazo no queda matiz (%d vertices)" % ghosts)
	_line(Vector2(540, 180), Vector2(980, 180), 0.99)
	await _frames(2)
	_check(_painting().strokes.size() == 1 and _audio.layers.size() == 1, "  al irse entero, calla su capa")
	_key(KEY_Z, true, true)
	_key(KEY_Z, true, true)
	await _frames(3)
	_check(_painting().strokes[0] == stroke and stroke.shades == painted and not stroke.gone.has(1) and _audio.layers[0].sends.is_equal_approx(before), "  y vuelve con sus tres matices, en el dibujo y en el motor")

	# Deshacer, en orden, hasta un trazo limpio.
	while _painting().history[-1] is Painting.Shading:
		_key(KEY_Z, true, true)
	await _frames(3)
	_check(_audio.layers[0].sends == Vector3.ZERO and stroke.shades.is_empty() and not stroke._halo.get_children().any(func(n: Node2D) -> bool: return n.visible), "Deshacer uno a uno los quita todos, sin rastro")
	await _click(_ui("EraseButton"))
	_canvas.clear()
	await _seconds(0.3)

	# Una capa nueva en el mismo sitio empieza limpia.
	await _pick(3)
	_line(Vector2(200, 180), Vector2(950, 180), 0.6)
	await _click(_ui("ShadesButton"))
	_line(Vector2(180, 180), Vector2(970, 180), 0.99)
	_canvas.clear()
	_check(_painting().history.is_empty(), "Limpiar se lleva los trazos con sus matices")
	await _click(_ui("ShadesButton"))
	_line(Vector2(200, 180), Vector2(950, 180), 0.6)
	await _frames(2)
	_check(_audio.layers[0].sends == Vector3.ZERO, "  y la capa que nace después no hereda nada")


func _check_shades_in_groups() -> void:
	_canvas.clear()
	await _seconds(0.3)
	await _pick(1)
	_line(Vector2(300, 200), Vector2(700, 200), 0.5)
	_line(Vector2(300, 330), Vector2(700, 330), 0.5)
	_check(_audio.layers.size() == 1, "Dos trazos en una capa")
	await _click(_ui("ShadesButton"))
	await _click(_ui("Shades").get_child(0))
	_line(Vector2(280, 200), Vector2(720, 200), 0.99)
	await _frames(2)
	_check(_audio.layers[0].sends.x > 0.95 and _painting().strokes[1].sends == Vector3.ZERO, "  basta con mojar uno para que suene toda")
	await _shot("3_agua_en_uno")

	# Modos: el paisaje y los matices no se mezclan, y Espacio sigue empujando.
	_key(KEY_SPACE, true)
	_line(Vector2(300, 330), Vector2(340, 360), 0.6)
	_check(_painting().strokes[1].shades.is_empty() and _canvas.is_deforming(), "Espacio empuja, no pinta matices")
	_key(KEY_SPACE, false)
	await _click(_ui("LandButton"))
	_check(_ui("Tools").visible and not _ui("Shades").visible and not _ui("ShadesButton").button_pressed, "El paisaje guarda los matices")
	await _click(_ui("ShadesButton"))
	_check(_ui("Shades").visible and not _ui("Tools").visible and not _ui("LandButton").button_pressed, "  y al reves")

	# Fuera de los trazos no pasa nada, pero se dice.
	var history: int = _painting().history.size()
	var strokes: int = _painting().strokes.size()
	_line(Vector2(300, 520), Vector2(600, 520), 0.6)
	var bar: Toolbar = _canvas.get_node("%Toolbar")
	_check(_painting().history.size() == history and _painting().strokes.size() == strokes and bar.announcement[1] == "se pinta encima de un trazo", "En el vacio no pinta nada, y lo cuenta")

	# El lápiz, que se sabe del revés cuando ya ha tocado.
	_button(Vector2(320, 330), true)
	_motion(Vector2(325, 330), 0.6)
	_check(not _painting().strokes[1].shades.is_empty(), "Al apoyar, moja")
	for i in 6:
		_motion(Vector2(330 + 5 * i, 330), 0.6, MOUSE_BUTTON_MASK_LEFT, true)
	_button(Vector2(355, 330), false)
	_check(_painting().strokes[1].shades.is_empty() and _painting().history.size() == history and not _painting().strokes[1].gone.has(1), "  pero si era la goma, se retira y no borra el trazo")
	for i in 40:
		_motion(Vector2(280 + 11 * i, 200), 0.95, 0 if i == 0 else MOUSE_BUTTON_MASK_LEFT, true)
		if i == 0:
			_button(Vector2(280, 200), true)
	_button(Vector2(720, 200), false)
	await _frames(2)
	_check(_audio.layers[0].sends.x < 0.1 and _painting().strokes.size() == 2 and not _painting().strokes[0].gone.has(1), "Con el lapiz invertido se quita el agua, no el trazo (%.2f)" % _audio.layers[0].sends.x)
	_hover_at(Vector2(500, 420))
	await _frames(2)
	await _click(_ui("ShadesButton"))
	_canvas.clear()
	await _seconds(0.3)


## Muchos trazos, y bastantes con los tres matices.
func _check_shades_load() -> void:
	await _pick(1)
	for i in 128:
		if i % 32 == 0:
			await _pick([1, 0, 3, 2][i / 32])
		_line(Vector2(80 + 330 * (i % 3), 60 + 4 * i), Vector2(380 + 330 * (i % 3), 80 + 4 * i), 0.5, 10)
	await _frames(3)
	for i in range(0, 128, 4): # Uno de cada cuatro
		var stroke: MusicalStroke = _painting().strokes[i]
		for kind in 3:
			for x in range(0, 320, 16):
				stroke.paint_shade(kind, stroke.points[0] + Vector2(x, x / 16.0), 30.0, 0.7, true)
	await _seconds(0.5)
	_check(_painting().strokes.size() == 128 and _painting().strokes[4].sends.x > 0.7, "128 trazos, 32 de ellos con los tres matices")
	var start := Time.get_ticks_usec()
	for i in 20:
		_canvas._process(0.0)
	print("       128 trazos, 32 con matices: %.2f ms de CPU por fotograma" % ((Time.get_ticks_usec() - start) / 20000.0))
	var longest: MusicalStroke = _painting().strokes[0]
	start = Time.get_ticks_usec()
	for i in 20:
		longest._rebuild_shades()
	print("       rehacer los matices de un trazo de %d puntos: %.2f ms" % [longest.points.size(), (Time.get_ticks_usec() - start) / 20000.0])
	if DisplayServer.get_name() != "headless":
		await _measure("de noche")
		await _shot("5_lleno_noche")
		_painting().background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
		await _measure("en papel")
		await _shot("6_lleno_papel")
		_painting().background.show_biome(_brasas(), Vector2.ZERO, true)
	_key(KEY_SPACE, true)
	_button(Vector2(500, 300), true)
	start = Time.get_ticks_usec()
	for i in 20:
		_motion(Vector2(500 + 10 * i, 300), 0.9)
		_canvas._process(0.016)
	print("       lo mismo arrastrando el lapiz: %.2f ms" % ((Time.get_ticks_usec() - start) / 20000.0))
	_button(Vector2(690, 300), false)
	_key(KEY_SPACE, false)
	_canvas.clear()
	await _seconds(0.5)


## Lo que oye el motor de un trazo con copias: centrado y abierto; a 4x, su voz espejo; a 6x y 8x, algo de Eco.
func _check_mirror_sound() -> void:
	_canvas.clear()
	await _seconds(0.2)
	await _pick(1)
	var heard := {}
	for fold: int in Mirror.FOLDS:
		_canvas._fold = fold
		_line(Vector2(860, 200), Vector2(980, 260), 0.6)
		await _seconds(0.6)
		heard[fold] = _audio.layers[0]
		_canvas.clear()
		await _seconds(0.2)
	var plain: FakeAudioBridge.Layer = heard[1]
	_check(plain.pan > 0.5 and plain.spread == 0.0 and not plain.mirror_voice and plain.sends == Vector3.ZERO, "Sin copias suena como siempre: en su sitio (%.2f), cerrado y seco" % plain.pan)
	_check([2, 4, 6, 8].all(func(f: int) -> bool: return absf(heard[f].pan) < 0.01 and heard[f].spread >= Mirror.MIN_SPREAD and heard[f].spread <= 1.0),
			"Con copias, centrado y abierto (%s)" % ", ".join([2, 4, 6, 8].map(func(f: int) -> String: return "%dx %.2f" % [f, heard[f].spread])))
	_check(Mirror.FOLDS.all(func(f: int) -> bool: return heard[f].mirror_voice == (f == 4)), "  la voz espejo, solo a 4x")
	_check(Mirror.FOLDS.all(func(f: int) -> bool: return heard[f].sends.is_equal_approx(Vector3(0.0, Mirror.ECHO_SEND if f >= 6 else 0.0, 0.0))), "  y el Eco, solo a 6x y 8x")

	# Se abre lo que se separan las copias, ya desde el primer punto y también con la goma.
	_canvas._fold = 2
	_button(Vector2(600, 200), true)
	_motion(Vector2(602, 200), 0.6)
	_check(_audio.layers[0].pan == 0.0 and absf(_audio.layers[0].spread - Mirror.MIN_SPREAD) < 0.06, "Nace ya abierto lo suyo: poco junto al eje (%.2f)" % _audio.layers[0].spread)
	for i in 40:
		_motion(Vector2(602 + 12 * i, 200), 0.6)
	await _seconds(0.4)
	_check(_audio.layers[0].spread > 0.9, "  y mas segun se aleja el lapiz (%.2f)" % _audio.layers[0].spread)
	_button(Vector2(1070, 200), false)
	await _seconds(0.6)
	var stroke: MusicalStroke = _painting().strokes[0]
	var whole := stroke.spread
	_check(whole > 0.6 and whole < 0.8 and absf(_audio.layers[0].spread - whole) < 0.01, "  al soltar, la media del trazo (%.2f)" % whole)
	await _click(_ui("EraseButton"))
	_line(Vector2(590, 200), Vector2(800, 200), 0.6)
	await _click(_ui("EraseButton"))
	await _seconds(0.6)
	_check(stroke.gone.has(1) and stroke.spread > whole + 0.05 and stroke.pan == 0.0 and absf(_audio.layers[0].spread - stroke.spread) < 0.01, "  si la goma se lleva el centro, queda mas abierto (%.2f)" % stroke.spread)
	_canvas.undo()
	_check(is_equal_approx(stroke.spread, whole), "  y Deshacer lo deja como estaba")
	_canvas.clear()
	await _seconds(0.2)

	# En grupo: la apertura y el Eco, del trazo que más lleve; la voz espejo, del ancla.
	_canvas._fold = 1
	_line(Vector2(700, 300), Vector2(800, 330), 0.6)
	await _seconds(0.3)
	var layer: FakeAudioBridge.Layer = _audio.layers[0]
	_canvas._fold = 8
	_line(Vector2(720, 340), Vector2(820, 370), 0.6)
	await _seconds(1.5)
	var second: MusicalStroke = _painting().strokes[1]
	_check(_audio.layers.size() == 1 and absf(layer.spread - second.spread) < 0.02 and layer.sends.y == Mirror.ECHO_SEND, "Uno a 8x abre y da Eco a la capa en la que entra (%.2f)" % layer.spread)
	second.paint_shade(MusicalStroke.Shades.ECHO, second.points[4], 400.0, 1.0, false)
	await _frames(2)
	_check(layer.sends.y > 0.95, "  el Eco pintado manda sobre el minimo")
	_canvas.undo()
	await _seconds(2.0)
	_check(layer.spread == 0.0 and layer.sends.y == 0.0 and _painting().strokes.size() == 1, "  y al quitarlo se cierra del todo y se seca")
	_canvas._fold = 4
	_line(Vector2(720, 340), Vector2(820, 370), 0.6)
	await _frames(2)
	_check(_audio.layers.size() == 1 and not layer.mirror_voice and layer.sends.y == 0.0, "Uno a 4x que se une no trae la voz: decide el primero")
	_canvas.clear()
	await _seconds(0.2)
	_line(Vector2(700, 300), Vector2(800, 330), 0.6)
	_canvas._fold = 1
	_line(Vector2(720, 340), Vector2(820, 370), 0.6)
	await _frames(2)
	_check(_audio.layers.size() == 1 and _audio.layers[0].mirror_voice, "  y si el primero es a 4x, la capa la conserva")
	var first: MusicalStroke = _painting().strokes[0]
	_painting().erasure = null # Una pasada nueva
	_painting().open_erasure()
	for each: MusicalStroke in _painting().strokes.duplicate():
		_painting().erase_stroke(each)
	_painting().erasure = null
	_check(_audio.layers.is_empty(), "Al borrar los dos, la capa se apaga")
	_canvas.undo()
	await _seconds(1.5)
	_check(_audio.layers.size() == 1 and _audio.layers[0].mirror_voice and _audio.layers[0].spread > Mirror.MIN_SPREAD and first.copies.size() == 4, "  y Deshacer la devuelve abierta y con su voz")
	_canvas.clear()
	await _seconds(0.3)


## El botón de la barra, sus avisos y las guías.
func _check_mirror_button() -> void:
	_canvas.clear()
	await _seconds(0.3)
	var bar: Toolbar = _canvas.get_node("%Toolbar")
	var guides: Node2D = _canvas.get_node("MirrorGuides")
	var button: IconButton = _ui("MirrorButton")
	_canvas._fold = 1
	bar.show_mirror(1)
	await _seconds(0.9)
	_check(not guides.visible and not button.button_pressed and _hint_text("MirrorButton").begins_with("Simetría — repite en espejo"), "Sin simetria no hay guias")
	var seen := []
	var told := true
	for fold: int in [2, 4, 6, 8]:
		await _click(button)
		seen.append(_canvas._fold)
		told = told and bar.announcement[0] == "Simetría %dx" % fold and bar.announced_at == button and button.button_pressed and button.icon_kind == IconButton.Icon.MIRROR_1 + Mirror.FOLDS.find(fold)
	_check(seen == [2, 4, 6, 8] and told, "El boton pasa por 2x, 4x, 6x y 8x, y lo cuenta %s" % [seen])
	await _seconds(0.6)
	_check(guides.visible and guides._level > 0.9 and guides.fold == 8, "  con las guias a la vista")
	await _click(_ui("EraseButton"))
	await _seconds(0.9)
	_check(not guides.visible, "  que se quitan de en medio al borrar")
	await _click(_ui("EraseButton"))
	await _click(_ui("ShadesButton"))
	await _seconds(0.9)
	_check(not guides.visible, "  y con los matices")
	await _click(_ui("ShadesButton"))
	await _seconds(0.6)
	_check(guides.visible and _canvas._fold == 8, "  y vuelven al pintar, con la misma simetria")
	_line(Vector2(640, 250), Vector2(760, 200), 0.6)
	await _click(button)
	await _seconds(0.9)
	_check(_canvas._fold == 1 and not guides.visible and not button.button_pressed and bar.announcement[0] == "Sin simetría" and _painting().strokes[0].copies.size() == 8, "Otro toque la quita, y lo ya pintado no cambia")
	var widest := 0.0
	for row: String in ["LandButton", "LandButton", "ShadesButton", "ShadesButton"]:
		await _click(_ui(row))
		await _frames(2)
		widest = maxf(widest, bar.size.x)
	_check(widest < SIZE.x - 16.0, "La barra cabe en la ventana con el boton nuevo (%.0f px de %d)" % [widest, SIZE.x])
	_canvas.clear()
	await _seconds(0.3)


## Las formas mudas: una sola, con sus copias en el dibujo y para la goma. Y ni una palabra al motor.
func _check_mirror_land() -> void:
	_canvas.clear()
	_canvas.clear()
	await _seconds(0.3)
	var before := _calls()
	await _click(_ui("LandButton"))
	var land: CanvasBackground.Landscape = _painting().landscape
	var screen := Rect2(Vector2.ZERO, SIZE)
	var shown := DisplayServer.get_name() != "headless"
	var fails := []
	_painting().get_node("Background").show_paper(Papers.GARDEN, 0, Vector2.ZERO, true)
	for fold: int in [2, 4, 6, 8]:
		for tool in 5:
			_canvas.clear()
			await _click(_ui("Tools").get_child(tool))
			await _seconds(0.25)
			var empty := _screen() if shown else null
			_canvas._fold = fold
			var from := Vector2(660, 250)
			_line(from, from + (Vector2(90, 60) if tool == LandShape.Tool.FIGURE else Vector2(110, -14)), 0.35)
			if tool == LandShape.Tool.FIGURE: # Un triángulo
				fails.append_array([] if land.shapes.size() == 1 else ["silueta"])
				_canvas.undo()
				_button(from, true)
				for i in range(1, 31):
					_motion(from.lerp(from + Vector2(100, 10), i / 15.0) if i < 16 else (from + Vector2(100, 10)).lerp(from + Vector2(40, -80), (i - 15) / 15.0), 0.4)
				_button(from + Vector2(40, -80), false)
			_canvas._fold = 1
			if land.shapes.size() != 1 or land.shapes[0].copies.size() != fold:
				fails.append("%dx %s: %d formas" % [fold, LandShape.TITLES[tool], land.shapes.size()])
				continue
			var shape: LandShape = land.shapes[0]
			var inside: Vector2 = {LandShape.Tool.GRASS: from + Vector2(55, -20), LandShape.Tool.FIGURE: from + Vector2(50, -15), LandShape.Tool.HILL: from + Vector2(55, 40)}.get(tool, from + Vector2(55, -7))
			await _seconds(0.25)
			var painted := _screen() if shown else null
			for copy in shape.copies:
				var at := copy * inside
				if not screen.grow(-12.0).has_point(at):
					continue
				if land.shape_at(at, 6.0) != shape or not shape.area(_painting().view).has_point(at):
					fails.append("%dx %s: la goma no la encuentra en %s" % [fold, LandShape.TITLES[tool], at])
				if shown and not _soaked(empty, painted, at):
					fails.append("%dx %s: no se ve en %s" % [fold, LandShape.TITLES[tool], at])
			if tool == LandShape.Tool.SKY:
				await _shot("72_cielo_%dx" % fold)
	_check(fails.is_empty(), "Las cinco formas mudas se reflejan de 2x a 8x, y son una sola %s" % [fails])
	_check(land.shape_at(Vector2(30, 30), 4.0) == null or land.shapes[0].tool == LandShape.Tool.HILL, "  y donde no hay copia, no hay nada")
	if shown: # También la aguada, no solo el contorno
		_canvas.clear()
		_painting().get_node("Background").show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
		_canvas.get_node("UI").visible = false
		_canvas._guides.modulate.a = 0.0
		await _seconds(0.3)
		var empty := _screen()
		_canvas._fold = 2
		_canvas._tool = LandShape.Tool.SKY
		_line(Vector2(760, 200), Vector2(980, 260), 0.5)
		_canvas._fold = 1
		await _seconds(1.0)
		var painted := _screen()
		var here := 0.0
		var apart := 0.0
		for y in range(100, 360, 16):
			for x in range(700, 1040, 16): # Medias de 8 x 8: el grano del papel no se refleja
				var sides := [0.0, 0.0]
				for i in 64:
					var pixel := Vector2i(x + i % 8, y + i / 8)
					var other := Vector2i(SIZE.x - 1 - pixel.x, pixel.y)
					sides[0] += (empty.get_pixelv(pixel).r - painted.get_pixelv(pixel).r) / 64.0
					sides[1] += (empty.get_pixelv(other).r - painted.get_pixelv(other).r) / 64.0
				here += absf(sides[0])
				apart += absf(sides[0] - sides[1])
		_check(here > 5.0 and apart < 0.12 * here, "  con el mismo pigmento en cada copia (se apartan un %.0f %%)" % (100.0 * apart / here))
		_canvas.get_node("UI").visible = true
	# La goma de verdad, en una copia.
	_canvas.clear()
	_canvas._fold = 4
	await _click(_ui("Tools").get_child(LandShape.Tool.BLOT))
	_line(Vector2(700, 200), Vector2(800, 180), 0.4)
	_canvas._fold = 1
	await _click(_ui("EraseButton"))
	_line(Vector2(400, 380), Vector2(400, 480), 0.5) # Abajo a la izquierda
	_check(land.shapes.is_empty(), "Borrar una copia se lleva la forma entera")
	_canvas.undo()
	_check(land.shapes.size() == 1 and land.shapes[0].copies.size() == 4, "  y Deshacer la devuelve con todas")
	await _click(_ui("EraseButton"))
	_check(_calls() == before, "  sin que el motor se entere")
	await _click(_ui("LandButton"))
	_canvas.clear()
	_canvas.clear()
	_painting().background.show_biome(_brasas(), Vector2.ZERO, true)
	await _seconds(0.3)


## ¿Se ha pintado algo cerca de `at`? Las formas mudas son tenues y con huecos.
func _soaked(before: Image, after: Image, at: Vector2) -> bool:
	var change := 0.0
	for y in range(-6, 7, 2):
		for x in range(-6, 7, 2):
			var a := before.get_pixelv(Vector2i(at) + Vector2i(x, y))
			var b := after.get_pixelv(Vector2i(at) + Vector2i(x, y))
			change += absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)
	return change / 49.0 > 0.03


## El empuje reflejado, en la CPU: nunca pliega la cinta, no arrastra más que el lápiz y lejos de los ejes no cambia.
func _check_mirror_push() -> void:
	var center := Vector2(SIZE) / 2.0
	var field := ForceField.new()
	field.strength = 1.0
	var dice := RandomNumberGenerator.new()
	dice.seed = 5
	var squeeze := 0.0
	var furthest := 0.0
	var free := 1.0
	var uneven := 0.0
	var least := 1.0
	var spent := 0
	for turn in 240:
		var group := FieldGroup.new([2, 4, 6, 8][turn % 4], center)
		field.position = center + Vector2.from_angle(dice.randf() * TAU) * 250.0 * dice.randf()
		if turn % 5 == 0:
			field.position.x = center.x + dice.randf_range(-6.0, 6.0) # Casi en el eje
		field.drag = Vector2.from_angle(dice.randf() * TAU) * 90.0
		var begin := Time.get_ticks_usec()
		group.follow(field)
		spent += Time.get_ticks_usec() - begin
		least = minf(least, group.share)
		for i in 60:
			var at := field.position + Vector2.from_angle(dice.randf() * TAU) * field.radius * sqrt(dice.randf())
			var way := Vector2.from_angle(dice.randf() * TAU) * 0.5
			squeeze = maxf(squeeze, 1.0 - 0.5 * (_moved(group, field, at + way) - _moved(group, field, at - way)).dot(way) / way.length_squared())
			furthest = maxf(furthest, _moved(group, field, at).distance_to(at))
			var copy: Transform2D = group._copies[i % group.fold]
			uneven = maxf(uneven, (copy * _moved(group, field, at)).distance_to(_moved(group, field, copy * at)))
	field.position = center + Vector2(430.0, 178.0) # Lejos de los ejes de 2x y 4x
	field.drag = Vector2(60.0, -60.0)
	for fold: int in [1, 2, 4]:
		var group := FieldGroup.new(fold, center)
		group.follow(field)
		free = minf(free, group.share)
		uneven = maxf(uneven, _moved(group, field, field.position).distance_to(field.position + field.drag))
	_check(squeeze < 1.0, "Empujar con copias no pliega la cinta ni junto al eje (se encoge %.2f; con 1 se plegaria)" % squeeze)
	_check(furthest < 1.06 * 90.0, "  ni la lleva mas lejos que el lapiz (%.0f px de 90)" % furthest)
	_check(uneven < 0.01 and free == 1.0, "  todas se mueven igual, y lejos de los ejes es como sin copias")
	print("       freno minimo %.2f; %.0f us por simetria y fotograma" % [least, spent / 240.0])


## Dónde dejan un punto los campos de esa simetría.
func _moved(group: FieldGroup, field: ForceField, point: Vector2) -> Vector2:
	var pull := Vector2.ZERO
	for k in group.fold:
		pull += group.drags[k] * ForceField.falloff(group.positions[k].distance_to(point), field.radius)
	return point + pull * field.strength


## Tocar una copia es tocar el trazo: suena, se borra y se moja igual.
func _check_mirror_touch() -> void:
	for fold: int in [2, 4, 6, 8]:
		_canvas.clear()
		await _seconds(0.2)
		_canvas._fold = fold
		await _pick(1)
		_line(Vector2(640, 250), Vector2(760, 170), 0.6)
		_canvas._fold = 1
		var stroke: MusicalStroke = _painting().strokes[0]
		stroke.update_sound(60.0)
		var from := stroke.points[5]
		var to := stroke.points[8]
		var reached: Array[bool] = []
		var opened := PackedFloat32Array()
		var cuts := {}
		var soaked: Array[PackedFloat32Array] = []
		var uneven := 0.0
		for copy in stroke.copies:
			_painting().field.position = copy * from
			_painting().field.push = 1.0
			_painting().field.strength = 0.8
			var layer = _painting().pool.layers[0]
			layer.update(0.0, [_painting().field] as Array[ForceField])
			opened.append(layer.modulation.opening)
			_painting().field.strength = 0.0
			stroke.cut(copy * from, 12.0, true)
			cuts[stroke.gone] = true
			reached.append(stroke.gone.count(1) > 0 and stroke.gone.count(1) < stroke.points.size())
			var whole := PackedByteArray()
			whole.resize(stroke.points.size())
			stroke.show_only(whole)
			stroke.paint_shade(0, copy * to, 20.0, 0.8, true)
			soaked.append(stroke.shades[0])
			for i in stroke.points.size(): # Al girar el punto se pierden unas milésimas de píxel
				uneven = maxf(uneven, absf(soaked[-1][i] - soaked[0][i]))
			reached.append(stroke.sends.x > 0.1)
			stroke.lift_shade(0, copy * to, 400.0, true)
			stroke.show_shades([])
		_check(not reached.has(false) and cuts.size() == 1 and uneven < 0.001, "%dx: la goma y el Agua hacen lo mismo desde cualquiera de las %d copias (%d cortes, %.6f)" % [fold, fold, cuts.size(), uneven])
		var alike := Array(opened)
		_check(alike.min() > 0.5 and alike.max() - alike.min() < 0.001, "  y empujar cualquiera se oye igual (%.2f)" % alike.min())
	# Con el lápiz de verdad, sobre la copia de enfrente.
	_canvas.clear()
	await _seconds(0.2)
	_canvas._fold = 2
	_line(Vector2(700, 200), Vector2(900, 240), 0.6)
	_canvas._fold = 1
	var stroke: MusicalStroke = _painting().strokes[0]
	await _click(_ui("EraseButton"))
	_line(Vector2(352, 150), Vector2(352, 290), 0.6)
	_check(stroke.gone.has(1) and not stroke.is_gone() and _audio.layers[0].mask != 0xFFFFFFFF, "Borrar en la copia de la izquierda corta el trazo de la derecha y calla ese tramo")
	_canvas.undo()
	_check(not stroke.gone.has(1), "  y Deshacer lo devuelve")
	await _click(_ui("EraseButton"))
	await _click(_ui("ShadesButton"))
	await _click(_ui("Shades").get_child(0))
	_line(Vector2(452, 200), Vector2(252, 240), 0.9)
	await _frames(2)
	_check(_audio.layers[0].sends.x > 0.7, "Mojar la copia moja el trazo (%.2f)" % _audio.layers[0].sends.x)
	await _click(_ui("ShadesButton"))
	# Dos tamaños de ventana, dos centros: cada trazo se queda con el suyo.
	var here: FieldGroup = _painting().field_group(8, Vector2(576, 324))
	var there: FieldGroup = _painting().field_group(8, Vector2(960, 540))
	_check(here != there and _painting().field_group(8, Vector2(576, 324)) == here and there.first >= here.first + 8, "Cada simetria y cada centro tienen sus campos")
	for i in 9:
		_painting().field_group(8, Vector2(100 * i, 7))
	_check(_painting().field_groups[-1].first + _painting().field_groups[-1].fold <= ForceField.MAX_FIELDS, "  sin pasarse de los que caben en el shader")
	_canvas.clear()
	_check(_painting().field_groups.size() == 1, "  y al limpiar se sueltan")
	await _seconds(0.3)


## En la pantalla: se empuja una copia y todas se doblan como dice la CPU, también donde sus campos se solapan.
func _check_gpu_mirror() -> void:
	_canvas.get_node("UI").visible = false
	for case: Array in [[2, Vector2(620, 300), Vector2(860, 200)], [4, Vector2(610, 290), Vector2(820, 180)], [6, Vector2(610, 250), Vector2(720, 110)], [8, Vector2(610, 230), Vector2(690, 90)]]:
		_canvas.clear()
		_painting().background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
		await _seconds(0.5)
		var clean := _screen()
		_canvas._fold = case[0]
		_button(case[1], true)
		_painting().drawing.medium = 2 # La plumilla, como en _check_gpu_paper()
		_painting().drawing._ink.set_instance_shader_parameter(&"medium", 2.0)
		_painting().drawing._ink.material = _painting().paints.ink(2)
		for i in range(1, 41):
			_motion(case[1].lerp(case[2], i / 40.0), 0.5)
		_button(case[2], false)
		_canvas._fold = 1
		var stroke: MusicalStroke = _painting().strokes[0]
		stroke.update_sound(60.0)
		_canvas.set_process(false)
		var field: ForceField = _painting().field
		@warning_ignore("integer_division")
		var grabbed := stroke.points[stroke.points.size() / 3]
		field.position = stroke.copies[-1] * grabbed # El lápiz, sobre la última copia
		field.drag = Vector2(35, 70)
		field.strength = 0.9
		_painting().upload_fields()
		await _frames(4)
		var image := _screen()
		var group: FieldGroup = _painting().field_groups[-1]
		var worst := 0.0
		var moved := 0.0
		var measured := 0
		for i in range(2, stroke.points.size() - 2):
			var local := _moved(group, field, stroke.points[i])
			moved = maxf(moved, local.distance_to(stroke.points[i]))
			var ahead := _moved(group, field, stroke.points[i + 1]) - _moved(group, field, stroke.points[i - 1])
			for copy in stroke.copies:
				var expected := copy * local
				if not Rect2(Vector2.ZERO, SIZE).grow(-14.0).has_point(expected):
					continue
				var normal := copy.basis_xform(ahead).normalized().orthogonal()
				var sum := 0.0
				var weight := 0.0
				for k in range(-14, 15):
					var point := Vector2i((expected + normal * k * 0.5).floor())
					var ink := maxf(clean.get_pixelv(point).get_luminance() - image.get_pixelv(point).get_luminance() - 0.05, 0.0)
					sum += ink * k * 0.5
					weight += ink
				worst = maxf(worst, absf(sum / weight) if weight > 0.1 else INF)
				measured += 1
		_check(worst < 3.0 and moved > 20.0 and measured > 20, "%dx: la GPU dobla todas las copias como la CPU (error maximo %.1f px en %d puntos; freno %.2f, hasta %.0f px)" % [case[0], worst, measured, group.share, moved])
		await _shot("71_empuje_%dx" % case[0])
		field.strength = 0.0
		_canvas.set_process(true)
	_canvas.clear()
	_canvas.get_node("UI").visible = true
	await _seconds(0.5)


## Las copias de un trazo: la misma cinta en otro sitio, sin más trazos ni más capas.
func _check_mirror() -> void:
	_canvas.clear()
	await _pick(1)
	var added := _audio.added
	var center := Vector2(SIZE) / 2.0
	var exact := true
	for fold: int in Mirror.FOLDS:
		var places := Mirror.copies(fold, center)
		exact = exact and places.size() == fold and places[0] == Transform2D.IDENTITY
		var seen: Array[Vector2] = []
		for place in places:
			var at := place * Vector2(700, 290)
			exact = (exact and absf(at.distance_to(center) - Vector2(700, 290).distance_to(center)) < 0.01
					and seen.all(func(other: Vector2) -> bool: return other.distance_to(at) > 10.0))
			seen.append(at)
	var passed: Array[int] = []
	for i in 5:
		_key(KEY_M, true)
		_key(KEY_M, false)
		passed.append(_canvas._fold)
	var bar: Toolbar = _canvas.get_node("%Toolbar")
	_check(passed == [2, 4, 6, 8, 1] and bar.announcement[0] == "Sin simetría", "La tecla M pasa por todas y vuelve a ninguna %s" % [passed])
	_check(exact, "Cada simetria da sus copias, todas distintas y a la misma distancia del centro")
	_canvas._fold = 8
	_line(Vector2(640, 250), Vector2(760, 200), 0.6)
	await _frames(2)
	_check(_painting().strokes.size() == 1 and _audio.added == added + 1 and _painting().strokes[0].copies.size() == 8, "Un trazo a 8x es un solo trazo y una sola capa")
	for i in 40:
		_line(Vector2(200 + 15 * i, 200), Vector2(260 + 15 * i, 240), 0.5, 5)
	_check(_painting().strokes.size() == 32, "A 8x caben 32 trazos: 256 cintas (%d)" % _painting().strokes.size())
	_canvas._fold = 1
	_line(Vector2(200, 400), Vector2(300, 420), 0.5, 5)
	_check(_painting().strokes.size() == 32, "  y con el lienzo lleno tampoco entra uno sin copias")
	_canvas.undo()
	_line(Vector2(200, 400), Vector2(300, 420), 0.5, 5)
	_check(_painting().strokes.size() == 32 and _painting().strokes[-1].copies.size() == 1, "  hasta que Deshacer hace sitio")
	_canvas.clear()
	await _seconds(0.4)
	if DisplayServer.get_name() == "headless":
		return

	# En la pantalla: cada copia pinta donde le toca, con todos los matices, y el lápiz las dobla.
	_canvas.get_node("UI").visible = false
	for skin: Array in [[Papers.SHEET, "papel"], [Papers.STARS, "noche"]]:
		_painting().background.show_paper(skin[0], 0, Vector2.ZERO, true)
		var in_ink: bool = skin[1] == "papel"
		for fold: int in Mirror.FOLDS:
			_canvas.clear()
			await _seconds(0.5)
			var empty := _screen()
			_canvas._fold = fold
			_canvas._on_brush_selected(1)
			_line(Vector2(610, 270), Vector2(720, 130), 0.5)
			_canvas._on_brush_selected(0)
			_line(Vector2(700, 300), Vector2(830, 260), 0.5)
			for kind in 3:
				for point: Vector2 in _painting().strokes[1].points:
					_painting().strokes[1].paint_shade(kind, point, 30.0, 0.8, in_ink)
			await _seconds(0.6)
			var painted := _screen()
			var found := 0
			for stroke: MusicalStroke in _painting().strokes:
				@warning_ignore("integer_division")
				var middle := stroke.points[stroke.points.size() / 2]
				for copy in stroke.copies:
					found += int(_marked(empty, painted, copy * middle))
			_check(found == 2 * fold, "%dx, %s: se ven todas las copias (%d de %d)" % [fold, skin[1], found, 2 * fold])
			await _shot("70_espejo_%s_%d" % [skin[1], fold])
	_canvas._fold = 1
	_canvas.clear()
	_painting().background.show_biome(_brasas(), Vector2.ZERO, true)
	_canvas.get_node("UI").visible = true
	await _seconds(0.5)


## ¿Ha cambiado la pantalla alrededor de `at`?
func _marked(before: Image, after: Image, at: Vector2) -> bool:
	var change := 0.0
	for y in range(-4, 5, 2):
		for x in range(-4, 5, 2):
			var pixel := Vector2i(at) + Vector2i(x, y)
			if Rect2i(Vector2i.ZERO, after.get_size()).has_point(pixel):
				var a := before.get_pixelv(pixel)
				var b := after.get_pixelv(pixel)
				change += absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)
	return change / 25.0 > 0.08


## Lo que ahorra no pintar de noche el papel que tapa la hoja nocturna: el mismo lienzo con la tinta escondida y pintándola, dos
## veces y alternados; si no coinciden, no vale. Es lo que alargan cada fotograma los trazos, con la GPU a tope por el lastre:
## así no importa a qué ventana le apunte la gráfica cada parte.
func _measure_covered() -> void:
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var ballast := _new_ballast()
	var frame := func() -> float: # ms por fotograma
			await _frames(15)
			var began := Time.get_ticks_usec()
			await _frames(80)
			return (Time.get_ticks_usec() - began) / 80000.0
	var empty := {}
	for load: Array in [[0, false], [5, false], [20, false], [128, false], [128, true]]:
		_canvas.clear()
		_painting().background.show_paper(Papers.STARS, 0, Vector2.ZERO, true)
		await _seconds(0.25)
		await _fill_canvas(load[0], 1, false, load[1])
		var spent := {true: [], false: []}
		for covered: bool in [true, false, true, false]:
			_painting()._cover_ink(covered)
			spent[covered].append(await frame.call())
		_painting()._cover_ink(true)
		_painting().background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
		await _seconds(0.25)
		var paper: float = await frame.call()
		if load[0] == 0:
			empty = {"noche": 0.5 * (spent[true][0] + spent[true][1]), "papel": paper}
			print("       vacio, con el lastre: noche, %.2f ms por fotograma; papel, %.2f" % [empty.noche, paper])
			continue
		print("       noche, %3d trazos%s: %.2f y %.2f ms; pintando tambien el papel tapado, %.2f y %.2f. En papel, %.2f" % [load[0], " largos" if load[1] else "",
				spent[true][0] - empty.noche, spent[true][1] - empty.noche, spent[false][0] - empty.noche, spent[false][1] - empty.noche, paper - empty.papel])
	_canvas.clear()
	ballast.queue_free()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)


## Lo que cuestan las copias: trazos como los del grupo «matices», uno de cada cuatro con los tres. La GPU cambia de
## frecuencia según lo que se le pide, así que se la mantiene a tope con un lastre: una carga fija que se mide a la vez.
## Si el lastre no tarda siempre lo mismo, la medida no vale.
func _measure_mirror() -> void:
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var ballast := _new_ballast()
	for skin: Array in [[Papers.STARS, "noche"], [Papers.SHEET, "papel"]]:
		_painting().background.show_paper(skin[0], 0, Vector2.ZERO, true)
		# Vacío, para restarlo, y el primer caso otra vez al final. Con `true`, trazos largos y a fondo: lo peor.
		for load: Array in [[0, 1], [128, 1], [128, 2], [128, 4], [128, 8], [128, 4, true], [32, 8, true], [64, 8, true], [128, 1]]:
			_canvas.clear()
			await _seconds(0.25)
			await _fill_canvas(load[0], load[1], skin[1] == "papel", load.size() > 2)
			var spent := await _gpu_time(ballast)
			print("       %s, %3d trazos%s a %dx = %4d cintas: %5.2f ms de GPU (lastre, %.2f ms)" % [skin[1], load[0], " largos" if load.size() > 2 else "", load[1], load[0] * load[1], spent.x, spent.y])
	ballast.queue_free()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)


func _new_ballast() -> SubViewport:
	var ballast := SubViewport.new()
	ballast.size = Vector2i(1024, 1024)
	ballast.disable_3d = true
	ballast.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var weight := ColorRect.new()
	weight.size = ballast.size
	var shader := Shader.new()
	shader.code = "shader_type canvas_item; void fragment() { float v = UV.x; for (int i = 0; i < 9000; i++) { v = fract(sin(v * 12.9 + UV.y) * 43758.5); } COLOR = vec4(v); }"
	weight.material = ShaderMaterial.new()
	weight.material.shader = shader
	ballast.add_child(weight)
	root.add_child(ballast)
	return ballast


var _least_ballast := INF # Lo que tarda el lastre con la GPU a tope


## Medianas de lo que tarda la GPU en un fotograma: el lienzo, con la hoja de noche si la hay, y el lastre.
## `rest`, los ms que se deja a la GPU entre fotogramas: sin ellos, a veces se cuela en el lienzo el lastre del siguiente.
func _gpu_time(ballast: SubViewport, rest := 0) -> Vector2:
	var background: CanvasBackground = _painting().background
	var stages: Array[RID] = [root.get_viewport_rid(), background.night_stage.get_viewport_rid(), ballast.get_viewport_rid()]
	for stage in stages:
		RenderingServer.viewport_set_measure_render_time(stage, true)
	await _frames(20)
	var canvas: Array[float] = []
	var fixed: Array[float] = []
	var seen: Array[Vector2] = [] # Lienzo y lastre de cada fotograma
	for i in 600: # Solo cuentan los que tienen el lastre en su sitio: con la GPU a otra velocidad, el lienzo tampoco vale
		OS.delay_msec(rest)
		await _frames(1)
		var spent := stages.map(func(stage: RID) -> float: return RenderingServer.viewport_get_measured_render_time_gpu(stage))
		seen.append(Vector2(spent[0] + (spent[1] if background.is_night() else 0.0), spent[2]))
		if spent[2] > 0.0:
			_least_ballast = minf(_least_ballast, spent[2])
		if i >= 59 and seen.filter(func(one: Vector2) -> bool: return one.y < 1.04 * _least_ballast).size() >= 60:
			break
	var fair := seen.filter(func(one: Vector2) -> bool: return one.y < 1.04 * _least_ballast)
	if fair.size() < 60:
		print("       OJO: solo %d de %d fotogramas con el lastre en su sitio: la medida no vale" % [fair.size(), seen.size()])
	for one: Vector2 in (fair if fair.size() >= 60 else seen):
		canvas.append(one.x)
		fixed.append(one.y)
	canvas.sort()
	fixed.sort()
	@warning_ignore("integer_division")
	return Vector2(canvas[canvas.size() / 2], fixed[fixed.size() / 2])


func _fill_canvas(count: int, fold: int, in_ink: bool, heavy := false) -> void:
	for i in count:
		_canvas._on_brush_selected(i % 4)
		var place := i * 128 / float(count)
		var from := Vector2(80 + 330 * (i % 3), 60 + 4 * place)
		var length := 300
		if heavy:
			from = Vector2(80 + 40 * (i % 3), from.y)
			length = 880
		_line(from, from + Vector2(length, length / 15.0), 0.95 if heavy else 0.5, 10)
		@warning_ignore("integer_division")
		if i % 4 == (i / 4) % 4: # Uno de cada cuatro, repartidos entre las herramientas
			for kind in 3:
				for x in range(0, length + 20, 16):
					_painting().strokes[-1].paint_shade(kind, from + Vector2(x, x / 16.0), 30.0, 0.7, in_ink)
	for stroke: MusicalStroke in _painting().strokes: # Al final, para medir también por encima del tope
		stroke.set_mirror(fold, Vector2(SIZE) / 2.0)
	_check(_painting().ribbons() == count * fold, "%d cintas puestas" % (count * fold))
	await _frames(3)


## Cada herramienta sola, con cada matiz y con los tres: para mirarlo. Y lo que se puede medir: el centro del trazo no
## se quema de noche y en papel nada se mueve solo.
func _check_shades_look() -> void:
	if DisplayServer.get_name() == "headless":
		return
	_canvas.get_node("UI").visible = false
	for skin: Array in [[Papers.SHEET, "papel"], [Papers.MIST, "niebla"], [Papers.STARS, "noche"]]:
		_canvas.clear()
		_painting().background.show_paper(skin[0], 0, Vector2.ZERO, true)
		var in_ink: bool = skin[1] != "noche"
		for row in 4:
			_canvas._on_brush_selected(row)
			for column in 5:
				var from := Vector2(50 + 225 * column, 95 + 150 * row)
				_button(from, true)
				for i in range(1, 41):
					var t := i / 40.0
					_motion(from + Vector2(140.0 * t, -24.0 * sin(t * 2.6) ** 2 * cos(t * 1.5)), 0.24 + 0.22 * sin(PI * t))
				_button(from + Vector2(140, 0), false)
				var stroke: MusicalStroke = _painting().strokes[-1]
				for kind in 3:
					if column == kind + 1 or column == 4:
						for i in stroke.points.size():
							stroke.paint_shade(kind, stroke.points[i], 30.0, 0.7, in_ink)
		_audio.beat = 8.6
		await _seconds(2.2)
		await _shot("60_matices_" + skin[1])
		if skin[1] == "papel": # La niebla se mueve sola
			for stroke: MusicalStroke in _painting().strokes:
				stroke.update_sound(60.0)
			await _seconds(4.0) # Lo que falta para que seque
			var first := _screen()
			await _seconds(0.7)
			var changed := _difference(first, _screen())
			_check(changed < 0.001, "Con la musica quieta, en papel los matices no se mueven (%.4f)" % changed)
		elif not in_ink:
			var image := _screen()
			var burnt := [0, 0]
			var centre := [0.0, 0.0]
			for row in 4:
				for column in [0, 4]:
					var stroke: MusicalStroke = _painting().strokes[5 * row + column]
					var side := int(column == 4)
					for i in range(4, stroke.points.size() - 4):
						var colour := image.get_pixelv(Vector2i(stroke.points[i]))
						burnt[side] += int(minf(colour.r, minf(colour.g, colour.b)) > 0.93)
						centre[side] += colour.get_luminance()
			_check(burnt[1] <= burnt[0] + 2 and centre[1] < 1.45 * centre[0], "Con los tres matices el centro no se quema (blanco en %d puntos, %d sin ellos; brillo x%.2f)" % [burnt[1], burnt[0], centre[1] / centre[0]])

	# De cerca, para la vista: un trazo que se cruza, uno vertical y un giro muy cerrado.
	for skin: Array in [[Papers.SHEET, "papel"], [Papers.STARS, "noche"]]:
		_canvas.clear()
		_painting().background.show_paper(skin[0], 0, Vector2.ZERO, true)
		var loop := func(t: float) -> Vector2: return Vector2(150 + 330 * t, 200) + 90.0 * Vector2.from_angle(-1.2 + t * 7.5)
		var upright := func(t: float) -> Vector2: return Vector2(660 + 14 * sin(t * 5.0), 80 + 420 * t)
		var hook := func(t: float) -> Vector2: return Vector2(800 + 260 * (1.0 - absf(1.0 - 2.0 * t)), 170 + 60 * smoothstep(0.45, 0.55, t))
		for shape: Array in [[loop, 1], [upright, 0], [hook, 1]]:
			_canvas._on_brush_selected(shape[1])
			var path := _sampled(shape[0])
			_button(path[0], true)
			for point in path:
				_motion(point, 0.42)
			_button(path[-1], false)
		for pair: Array in [[0, 0], [0, 2], [1, 2], [2, 1]]:
			var stroke: MusicalStroke = _painting().strokes[pair[0]]
			for point in stroke.points:
				stroke.paint_shade(pair[1], point, 30.0, 0.8, skin[1] == "papel")
		await _seconds(2.5)
		await _shot("61_formas_" + skin[1])
	_canvas.clear()
	_painting().background.show_biome(_brasas(), Vector2.ZERO, true)
	_canvas.get_node("UI").visible = true
	await _click(_ui("ShadesButton"))
	await _shot("62_barra_matices")
	await _click(_ui("ShadesButton"))
	await _seconds(0.3)


func _check_toolbar() -> void:
	var count: int = _painting().strokes.size()
	await _click(_ui("UndoButton"))
	_check(_painting().strokes.size() == count - 1, "Boton Deshacer, sin pintar debajo")
	await _click(_ui("ClearButton"))
	_check(_audio.layers.is_empty() and _painting().strokes.is_empty(), "Boton Limpiar")
	await _click(_ui("UndoButton"))
	_check(_painting().strokes.size() == count - 1 and not _audio.layers.is_empty(), "  y Deshacer lo devuelve todo")
	_canvas.clear()
	await _seconds(0.4)
	_check(_painting().get_node("Strokes").get_child_count() == 0, "Los trazos soltados se liberan")


## Lo que cuesta un fotograma en la GPU: el papel, y de noche además su hoja y el fondo cuando se recalcula.
func _measure(skin: String) -> void:
	var background: CanvasBackground = _painting().background
	var slot: CanvasBackground.Slot = background._slots[background._front]
	var stages: Array[RID] = [root.get_viewport_rid(), background.night_stage.get_viewport_rid(), slot.stage.get_viewport_rid()]
	for stage in stages:
		RenderingServer.viewport_set_measure_render_time(stage, true)
	await _frames(30)
	var spent := [0.0, 0.0, 0.0]
	for i in 60:
		await _frames(1)
		spent[0] += RenderingServer.viewport_get_measured_render_time_gpu(stages[0]) / 60.0
		if background.is_night():
			spent[1] += RenderingServer.viewport_get_measured_render_time_gpu(stages[1]) / 60.0
	if background.is_night():
		_canvas.set_process(false) # El fondo solo se mide si se dibuja sin parar
		slot.stage.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		await _frames(30)
		for i in 30:
			await _frames(1)
			spent[2] += RenderingServer.viewport_get_measured_render_time_gpu(stages[2]) / 30.0
		_canvas.set_process(true)
	print("       en la GPU, %s: %.2f ms el lienzo, %.2f ms la hoja de noche y %.2f ms el fondo cuando se recalcula" % ([skin] + spent))


## Los cinco instrumentos en paralelo: cada uno con su reposo, su tope y su respuesta.
func _check_instruments() -> void:
	const NAMES := ["Cello", "Viola", "Arpa", "Clarinete", "Celesta"]
	const REST := [0.55, 0.45, 0.75, 0.65, 0.82]
	const TOP := [0.98, 0.98, 1.0, 0.98, 1.0]
	_canvas.clear()
	var named := true
	var live := true
	for role in 5:
		await _pick(role)
		var swatch: Button = _ui("Swatches").get_child(PICKS[role][0])
		var title: String = (Brushes.NIGHT_TITLES if _painting().background.is_night() else Brushes.TITLES)[PICKS[role][0]]
		named = named and _canvas.get_node("%Toolbar").hint_of(swatch)[0] == title and _ui("InstrumentLabel").text == title
		_button(Vector2(200, 300 + 4 * role), true)
		for x in range(200, 950, 25):
			_motion(Vector2(x, 300 + 4 * role), 0.99) # 1 exacto sería un ratón
		await _seconds(0.3)
		live = live and absf(_audio.layers[role].cutoff - TOP[role]) < 0.02
		_button(Vector2(950, 300 + 4 * role), false)
	_check(named, "La herramienta elegida se nombra en la barra y en su aviso")
	_check(live, "Al dibujar, la presion a fondo abre el filtro hasta el tope de cada uno")
	await _seconds(2.5)
	var rests := range(5).all(func(role: int) -> bool:
			return absf(_audio.layers[role].cutoff - REST[role]) < 0.01)
	_check(rests, "Al soltar, cada instrumento reposa en su filtro")

	# El mismo gesto, a fondo, sobre los cinco a la vez.
	await _shot("8_instrumentos")
	await _click(_ui("ModeButton"))
	_button(Vector2(560, 308), true)
	var highest := {}
	for i in 60:
		_motion(Vector2(560 + 130 * sin(i * 0.5), 308), 0.99)
		await _seconds(0.015)
		for role in 5:
			var layer: FakeAudioBridge.Layer = _audio.layers[role]
			var now := [layer.cutoff, layer.reverb, layer.tremolo, layer.wobble]
			var best: Array = highest.get(role, [0.0, 0.0, 0.0, 0.0])
			highest[role] = range(4).map(func(k: int) -> float: return maxf(best[k], now[k]))
	_button(Vector2(560, 308), false)
	var opens := true
	var bounded := true
	var livelier := true
	for role in 5:
		var top: Array = highest[role]
		print("       %s: filtro %.2f a %.2f, reverb %.2f, tremolo %.2f, wobble %.2f"
				% [NAMES[role], REST[role], top[0], top[1], top[2], top[3]])
		opens = opens and top[0] > lerpf(REST[role], TOP[role], 0.75)
		bounded = bounded and top[0] <= TOP[role] + 1e-4 and top.max() <= 1.0
		if role in [2, 4]: # Frente al clarinete, que está entre ambos
			for k in [1, 2, 3]:
				livelier = livelier and top[k] > 1.04 * highest[3][k]
	_check(opens and bounded, "El gesto recorre el filtro de cada instrumento sin pasarse")
	_check(livelier, "Arpa y celesta responden algo mas en reverb, tremolo y wobble")
	await _click(_ui("ModeButton"))
	_canvas.clear()
	await _seconds(0.5)


## 30 trazos: 16 seguidos de cello, 4 de cada uno de los tres siguientes y 2 de celesta.
func _check_shared_layers() -> void:
	_canvas.clear()
	await _seconds(0.3)
	var most := 0
	var fifth_was_free := false
	for role in 5:
		await _pick(role)
		if role == 4:
			fifth_was_free = _audio.layers.size() < 12 and _layers_of(4).is_empty()
		for i: int in [16, 4, 4, 4, 2][role]:
			var start := Vector2(60 + 480 * (i % 3), 60 + 35 * (i / 3) + 90 * role)
			_line(start, start + Vector2(60, 25), 0.6, 8)
			most = maxi(most, _audio.layers.size())
		await _frames(1)
	var strokes: Array = _painting().strokes
	var counts := range(5).map(func(role: int) -> int: return _layers_of(role).size())
	_check(strokes.size() == 30, "Se pintan 30 trazos, 16 seguidos de un color")
	_check(fifth_was_free and counts == [3, 3, 3, 2, 1], "Los 5 instrumentos tienen capa, tambien el ultimo %s" % [counts])
	_check(most == 12 and _audio.errors == 0, "Nunca mas de 12 capas (%d) ni de 3 por color" % most)
	_check(strokes.all(func(s: MusicalStroke) -> bool:
			return _audio.layers.has(s.layer_id) and _audio.layers[s.layer_id].pattern == s.role),
			"Cada trazo suena en una capa de su papel")
	_check(_ui("CountLabel").text == "30 trazos"
			and "%d de 12" % _audio.layers.size() in _hint_text("CountLabel"), "Contador 30 trazos")
	await _shot("9_treinta_trazos")

	var exact := true
	var kept := 0
	while not strokes.is_empty():
		var id: int = strokes[-1].layer_id
		var before := _audio.layers.size()
		var shared := strokes.slice(0, -1).any(func(s: MusicalStroke) -> bool: return s.layer_id == id)
		_key(KEY_Z, true, true)
		exact = exact and _audio.layers.has(id) == shared
		exact = exact and _audio.layers.size() == before - int(not shared)
		kept += int(shared)
	_check(exact and kept == 30 - counts.reduce(func(a: int, b: int) -> int: return a + b),
			"Deshacer solo libera la capa con su ultimo trazo (%d veces la conserva)" % kept)
	_check(_audio.layers.is_empty() and _painting().pool.layers.is_empty(), "  y al final no queda ninguna")
	await _seconds(0.3)


## Dos trazos juntos comparten sonido; el tercero, lejos, tiene el suyo.
func _check_group_sound() -> void:
	await _pick(1)
	_line(Vector2(80, 120), Vector2(280, 120), 0.6)
	_line(Vector2(850, 500), Vector2(1050, 500), 0.6)
	await _seconds(2.5)
	var near: FakeAudioBridge.Layer = _audio.layers[0]
	var far: FakeAudioBridge.Layer = _audio.layers[1]
	var solo_pan := near.pan
	var rest := MusicalStroke.REST_EXPRESSION
	_check(absf(near.expression - rest) < 0.01, "Un trazo solo reposa donde siempre")
	var touched := _audio.touched

	_button(Vector2(300, 330), true) # A 211 px del primero
	_check(_audio.layers.size() == 2 and _painting().drawing.layer_id == 0, "Un trazo cercano se une nada mas apoyar")
	_check(_audio.touched == touched + 1 and _audio.errors == 0, "  y despierta a la capa si descansaba")
	var accent := near.expression - rest
	_check(absf(accent - AudioLayer.ACCENT) < 0.02, "  con un acento de expresion (+%.2f)" % accent)
	_check(absf(near.pan - solo_pan) < 0.01, "  y sin salto de paneo")
	for x in range(300, 510, 10):
		_motion(Vector2(x, 330), 0.5)
	_button(Vector2(500, 330), false)
	await _seconds(3.0)
	var presence := near.expression - rest
	_check(presence > 0.03 and presence <= AudioLayer.MAX_PRESENCE, "El acento pasa y queda algo mas de presencia (+%.3f)" % presence)
	var center := (2.0 * 180 / SIZE.x - 1.0 + 2.0 * 400 / SIZE.x - 1.0) / 2.0
	_check(absf(near.pan - center) < 0.03, "El paneo va al centroide (%.2f a %.2f)" % [solo_pan, near.pan])

	# Cualquiera de los dos mueve el grupo, y solo el suyo.
	await _click(_ui("ModeButton"))
	for pos: Vector2 in [Vector2(120, 120), Vector2(460, 330)]:
		_button(pos, true)
		for i in 20:
			_motion(pos + Vector2(0, -3 * i), 0.8)
			await _seconds(0.015)
		_check(_opening(near) > 0.6 and _opening(far) < 0.02, "Deformar un trazo del grupo abre su capa (%.2f)" % _opening(near))
		_button(pos, false)
		await _seconds(2.0)
	await _click(_ui("ModeButton"))

	# Muchos trazos juntos: la presencia no pasa de su limite.
	for i in 20:
		_line(Vector2(90, 100 + 5 * i), Vector2(270, 100 + 5 * i), 0.5, 8)
	await _seconds(3.0)
	_check(near.expression - rest <= AudioLayer.MAX_PRESENCE + 0.005, "Con 22 trazos la presencia sigue acotada (+%.3f)" % (near.expression - rest))
	_canvas.clear()
	_check(_painting().pool.layers.is_empty(), "Limpiar suelta todas las capas")
	await _seconds(0.3)


func _check_many_strokes() -> void:
	for i in 129:
		_line(Vector2(60 + 60 * (i % 16), 60 + 55 * (i / 16)), Vector2(100 + 60 * (i % 16), 60 + 55 * (i / 16)), 0.5, 4)
	_check(_painting().strokes.size() == 128 and _painting().drawing == null, "El trazo 129 se rechaza")
	_check(_audio.layers.size() == 3, "  y 128 seguidos de lado a lado de un color ocupan sus 3 capas")
	var pans := _audio.layers.values().map(func(l: FakeAudioBridge.Layer) -> float: return l.pan)
	_check(pans.max() - pans.min() > 0.5, "  repartidas por el estereo (%.2f a %.2f)" % [pans.min(), pans.max()])
	_canvas.clear()
	await _seconds(0.3)


## Cada herramienta, su papel; cada fila de la caja, sus notas. Cada herramienta recuerda su pigmento.
func _check_brushes() -> void:
	_canvas.clear()
	await _seconds(0.3)
	var paints: PaintBox = _canvas.get_node("%PaintBox")
	_check(_ui("Swatches").get_child_count() == 4 and not paints.visible, "Cuatro herramientas y una gota; la caja, cerrada")
	var played := []
	for brush in 4:
		await _click(_ui("Swatches").get_child(brush))
		for id in [2, 7, 12]:
			await _load_pigment(id)
			_line(Vector2(300, 300), Vector2(800, 300), 0.6)
			var layer: FakeAudioBridge.Layer = _audio.layers[_painting().strokes[-1].layer_id]
			played.append([layer.pattern, layer.tone])
			_canvas.clear()
	_check(played == [[0, 1], [0, 2], [0, 3], [1, 1], [1, 2], [1, 3], [3, 1], [3, 2], [3, 3], [2, 1], [2, 2], [4, 3]],
			"La herramienta decide el papel y la fila del color, sus notas; las gotas claras son la celesta")
	await _click(_ui("Swatches").get_child(0))
	await _load_pigment(4)
	await _click(_ui("Swatches").get_child(1))
	await _load_pigment(11)
	await _click(_ui("Swatches").get_child(0))
	_check(_canvas._pigments[0] == 4 and paints._picked == 4, "Cada herramienta recuerda su pigmento")
	await _click(_ui("Swatches").get_child(1))
	_check(_canvas._pigments[1] == 11 and paints._picked == 11, "  y la otra, el suyo")

	# La caja: dentro de la pantalla, encima de la barra, y se quita sola.
	await _click(_ui("PigmentButton"))
	await _seconds(0.5)
	await _shot("70_caja_noche")
	var box: Rect2 = paints._panel.get_global_rect()
	var bar: Rect2 = _ui("Sheet").get_global_rect()
	_check(paints.is_open and Rect2(Vector2.ZERO, SIZE).encloses(box.grow(8.0)) and box.end.y < bar.position.y, "La caja se abre encima de la barra")
	_check(absf(box.get_center().x - _ui("PigmentButton").get_global_rect().get_center().x) < 60.0, "  sobre la gota")
	_check(paints.pan_of(12).global_position.y < paints.pan_of(7).global_position.y and paints.pan_of(7).global_position.y < paints.pan_of(2).global_position.y,
			"  con las luces arriba, el cuerpo en medio y las tierras abajo")
	_check(_painting().strokes.is_empty(), "  y elegir no pinta debajo")
	await _click(_ui("PaperButton"))
	_check(not paints.is_open and _canvas.get_node("%PaperPicker").is_open, "Abrir los fondos la cierra")
	await _click(_ui("PigmentButton"))
	_check(paints.is_open and not _canvas.get_node("%PaperPicker").is_open, "  y al reves")
	_line(Vector2(100, 100), Vector2(500, 100), 0.6)
	_check(not paints.is_open and _painting().strokes.size() == 1, "Apoyar el lapiz en el lienzo la pliega, y pinta")
	await _click(_ui("PigmentButton"))
	await _click(_ui("EraseButton"))
	await _click(paints.pan_of(3))
	_check(_mode() == "Pintar" and _canvas._pigments[1] == 3, "Elegir un color deja la goma")
	await _click(_ui("LandButton"))
	_check(not paints.is_open and _ui("PigmentButton").visible, "Pasar al paisaje la pliega, pero la gota sigue ahi")
	await _click(_ui("LandButton"))
	_painting().background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
	await _click(_ui("PigmentButton"))
	await _seconds(0.6)
	_check(_ui("InstrumentLabel").text == "Acuarela", "De dia y de noche, cada herramienta tiene su nombre")
	await _shot("71_caja_papel")
	await _click(_ui("PigmentButton"))
	_painting().background.show_biome(_brasas(), Vector2.ZERO, true)
	await _frames(2)
	_check(_ui("InstrumentLabel").text == "Spray", "  y la barra lo cambia con el fondo")
	_canvas.clear()

	# Se juntan por herramienta, no por color; manda el ancla.
	await _load_pigment(6)
	_line(Vector2(300, 300), Vector2(700, 300), 0.6)
	await _load_pigment(13)
	_line(Vector2(320, 340), Vector2(720, 340), 0.6)
	_check(_audio.layers.size() == 1 and _audio.layers[0].tone == 2, "Dos aguadas juntas de distinto color son una capa, con las notas de la primera")
	await _click(_ui("Swatches").get_child(0))
	await _load_pigment(13 - 10)
	_line(Vector2(320, 320), Vector2(720, 320), 0.6)
	_check(_audio.layers.size() == 2 and _painting().strokes[-1].layer_id == 1, "  y otra herramienta en el mismo sitio, otra capa")
	_key(KEY_Z, true, true)
	_key(KEY_Z, true, true)
	_key(KEY_Z, true, true)
	_check(_audio.layers.is_empty(), "  que Deshacer quita una a una")
	for role in 5:
		await _pick(role)
	_canvas.clear()
	await _seconds(0.3)


## Lo que llega al motor según dónde y cómo de largo se pinta.
func _check_brush_shapes() -> void:
	_canvas.clear()
	await _pick(1)
	_button(Vector2(300, 80), true)
	for x in range(300, 720, 20):
		_motion(Vector2(x, 80), 0.6)
	_check(_audio.layers[0].gestures == 0 and _audio.layers[0].voicing == 0, "Mientras se dibuja, la aguada suena neutra")
	_button(Vector2(720, 80), false)
	_line(Vector2(300, 324), Vector2(720, 324), 0.6) # A 244 px: aún se une
	_check(_audio.layers.size() == 1 and _audio.layers[0].voicing == 1, "Arriba, solo la nota mas aguda; quien se une no la cambia")
	_canvas.clear()
	_line(Vector2(300, 324), Vector2(720, 324), 0.6)
	_check(_audio.layers[0].voicing == 2 and _audio.layers[0].cycle == 4.0, "En el centro, el acorde completo")
	_canvas.clear()
	_line(Vector2(300, 540), Vector2(720, 540), 0.6)
	_check(_audio.layers[0].voicing == 3 and not _audio.layers[0].held, "Abajo, solo la fundamental")
	_canvas.clear()
	_line(Vector2(150, 540), Vector2(950, 540), 0.6)
	_check(_audio.layers[0].held, "  y si es largo y liso, la nota pedal de siempre")
	_canvas.clear()
	await _pick(3)
	_line(Vector2(300, 80), Vector2(400, 80), 0.6)
	_check(_audio.layers[0].voicing == 0 and _audio.layers[0].register_shift == 7 and _audio.layers[0].cycle == 1.0,
			"El lapiz conserva su registro por la altura; corto, es un motivo de un tiempo")
	_line(Vector2(300, 540), Vector2(1100, 480), 0.6)
	_check(_audio.layers[1].cycle == 0.0 and _audio.layers[1].register_shift < 0, "  y largo, la frase entera")
	_canvas.clear()
	await _seconds(0.3)


## Lo que la goma se lleva se calla, medido sobre el recorrido de cada trazo.
func _check_masks() -> void:
	const WHOLE := 0xFFFFFFFF
	_canvas.clear()
	await _pick(1)
	_line(Vector2(100, 300), Vector2(900, 300), 0.6)
	var layer: FakeAudioBridge.Layer = _audio.layers[0]
	_check(layer.masks == 0, "Un trazo entero no manda mascara")
	var beat := _audio.beat
	await _click(_ui("EraseButton"))
	_line(Vector2(80, 300), Vector2(490, 300), 0.99)
	var half := layer.mask
	_check(half & 0x7FFF == 0 and half >> 17 == 0x7FFF, "Borrar el principio calla la primera mitad (%08x)" % half)
	_check(_audio.beat == beat and _audio.playing and _audio.added > 0 and _audio.layers.size() == 1, "  sin tocar el reloj ni la capa")
	var sent := layer.masks
	await _seconds(0.2)
	_check(layer.masks == sent, "  y no se repite si nada cambia")
	_line(Vector2(700, 200), Vector2(700, 400), 0.4, 8)
	var holed := layer.mask
	_check(holed != half and holed & half == holed and holed >> 30 == 3, "Otro corte apaga solo su tramo (%08x)" % holed)
	_key(KEY_Z, true, true)
	_check(layer.mask == half, "Deshacer restaura la mascara exacta")
	_key(KEY_Z, true, true)
	_check(layer.mask == WHOLE, "  y otra vez, entera")

	# Al revés: cuenta el sentido en que se dibujó, no el lienzo.
	_canvas.clear()
	await _pick(1)
	_line(Vector2(900, 300), Vector2(100, 300), 0.6)
	await _click(_ui("EraseButton"))
	_line(Vector2(80, 300), Vector2(490, 300), 0.99)
	layer = _audio.layers[0]
	_check(layer.mask & 0x7FFF == 0x7FFF and layer.mask >> 17 == 0, "Dibujado al reves, la misma goma calla el final (%08x)" % layer.mask)

	# Unión: el tramo suena mientras alguno lo conserve.
	_canvas.clear()
	await _pick(1)
	_line(Vector2(100, 280), Vector2(900, 280), 0.6)
	_line(Vector2(300, 420), Vector2(700, 420), 0.6) # Otro recorrido, otra X
	layer = _audio.layers[0]
	_check(_audio.layers.size() == 1, "Dos trazos en una capa")
	await _click(_ui("EraseButton"))
	_line(Vector2(80, 280), Vector2(490, 280), 0.7)
	_check(layer.mask == WHOLE, "Lo que conserva el otro sigue sonando")
	_line(Vector2(260, 420), Vector2(400, 420), 0.7)
	var one: int = _painting().strokes[0].mask()
	var other: int = _painting().strokes[1].mask()
	_check(layer.mask == one | other and layer.mask != WHOLE and layer.mask & 1 == 0, "  y calla lo que ya no tiene ninguno (%08x)" % layer.mask)
	var both := layer.mask
	_button(Vector2(500, 500), true) # La goma sigue: vacío
	_button(Vector2(500, 500), false)
	await _pick(1)
	_button(Vector2(600, 350), true)
	_check(layer.mask == WHOLE and _audio.layers.size() == 1, "Un trazo nuevo que se une suena entero desde que se apoya")
	_motion(Vector2(800, 350), 0.6)
	_button(Vector2(800, 350), false)
	_key(KEY_Z, true, true)
	_check(layer.mask == both, "  y al deshacerlo vuelve el hueco")
	await _click(_ui("EraseButton"))
	_line(Vector2(80, 280), Vector2(920, 280), 0.99)
	_check(_painting().strokes.size() == 1 and layer.mask == other, "Borrado uno del todo, queda la mascara del otro")
	_line(Vector2(260, 420), Vector2(740, 420), 0.99)
	_check(_audio.layers.is_empty() and _painting().sent_masks.is_empty(), "Sin ningun tramo, la capa queda libre")
	_key(KEY_Z, true, true)
	_check(_audio.layers.size() == 1 and _audio.layers.values()[0].mask == other, "Deshacer la recupera con sus huecos")
	_key(KEY_Z, true, true)
	_check(_audio.layers.values()[0].mask == both, "  y despues, los del otro")
	await _click(_ui("EraseButton"))
	_canvas.clear()

	# Trazos cortos: menos puntos que tramos.
	await _pick(3)
	var clean := true
	for length: float in [40.0, 90.0, 170.0, 262.0]:
		_line(Vector2(300, 300), Vector2(300 + length, 300), 0.3, 10)
		var stroke: MusicalStroke = _painting().strokes[-1]
		clean = clean and stroke.mask() == WHOLE
		var count := stroke.points.size()
		for from in range(0, count, 3):
			var left := PackedByteArray()
			left.resize(count)
			for i in range(from, count):
				left[i] = 1
			stroke.gone = left
			var bits := stroke.mask()
			# Sin huecos por dentro, y vacía solo si no queda nada.
			clean = clean and (bits & (bits + 1)) == 0 and (bits == 0) == (from == 0)
		stroke.gone = PackedByteArray()
		stroke.gone.resize(count)
		_canvas.clear()
	_check(clean, "En un trazo corto cada tramo es del punto mas cercano, sin huecos falsos")
	_check(_audio.errors == 0, "Ninguna mascara invalida")
	await _seconds(0.3)


## Elige herramienta y pigmento para tocar ese papel, como lo haría una mano.
func _pick(role: int) -> void:
	await _click(_ui("Swatches").get_child(PICKS[role][0]))
	await _load_pigment(PICKS[role][1])


func _load_pigment(id: int) -> void:
	if _canvas._pigments[_canvas._brush] == id:
		return
	await _click(_ui("PigmentButton"))
	await _click(_canvas.get_node("%PaintBox").pan_of(id))
	await _click(_ui("PigmentButton"))


## Lo mismo sin pasar por la barra.
func _hold(role: int) -> void:
	_canvas._brush = PICKS[role][0]
	_canvas._pigments[_canvas._brush] = PICKS[role][1]


## Las medidas del trazo, con formas conocidas.
func _check_gesture_shapes() -> void:
	var canvas := Vector2(SIZE)
	var line := func(from: Vector2, to: Vector2) -> StrokeGesture:
		return StrokeGesture.measure(_sampled(func(t: float) -> Vector2: return from.lerp(to, t)), canvas)
	var middle: StrokeGesture = line.call(Vector2(300, 324), Vector2(700, 324))
	_check(middle.register_shift == 0 and middle.cycle_beats == 4.0, "Un trazo mediano en el centro no cambia de registro y dura un compas")
	var shifts := [40, 150, 270, 324, 380, 500, 600].map(func(y: float) -> int:
			return line.call(Vector2(300, y), Vector2(700, y)).register_shift)
	var falls := range(1, shifts.size()).all(func(i: int) -> bool: return shifts[i] <= shifts[i - 1])
	_check(shifts[0] == 7 and shifts[-1] == -7 and falls and shifts[1] in [3, 4, 5], "La altura da el registro, de octava arriba a octava abajo %s" % [shifts])
	var cycles := [60, 100, 160, 260, 300, 440, 480, 620, 660, 900].map(func(x: float) -> float:
			return line.call(Vector2(100, 324), Vector2(100 + x, 324)).cycle_beats)
	_check(cycles == [1.0, 1.0, 2.0, 2.0, 4.0, 4.0, 8.0, 8.0, 0.0, 0.0],
			"El largo da el motivo: 1 o 2 tiempos, 1 o 2 compases, o la frase entera %s" % [cycles])
	var heights := [40, 210, 230, 324, 420, 440, 620].map(func(y: float) -> int: return line.call(Vector2(300, y), Vector2(700, y)).voicing)
	_check(heights == [1, 1, 2, 2, 2, 3, 3], "La altura de una aguada: arriba un hilo, en el centro todo y abajo la raiz %s" % [heights])
	_check(middle.density < 0.15, "Un trazo recto pide un esqueleto (%.2f)" % middle.density)
	var wave := func(height: float, turns: float) -> StrokeGesture:
		return StrokeGesture.measure(_sampled(func(t: float) -> Vector2:
				return Vector2(300 + 400 * t, 324 + height * sin(TAU * turns * t))), canvas)
	var densities := [0.0, 40.0, 60.0, 90.0, 150.0].map(func(h: float) -> float: return wave.call(h, 2.0).density)
	var grows := range(1, 5).all(func(i: int) -> bool: return densities[i] > densities[i - 1] or densities[i] == 1.0)
	_check(grows and densities[-1] > 0.95, "Cuanto mas rizado, mas densidad %s" % [densities.map(func(d: float) -> String: return "%.2f" % d)])
	var curl := StrokeGesture.measure(_sampled(func(t: float) -> Vector2:
			return Vector2(500 + 90 * t, 100) + 25 * Vector2.from_angle(TAU * 3.0 * t)), canvas)
	_check(curl.cycle_beats == 2.0 and curl.density == 1.0, "Un rizo pequeno es corto aunque recorra mucho: insistente y denso")
	var closed := StrokeGesture.measure(_sampled(func(t: float) -> Vector2: return Vector2(500, 324) + 80 * Vector2.from_angle(TAU * t)), canvas)
	_check(closed.density == 1.0 and closed.cycle_beats > 0.0, "Un trazo cerrado no rompe la medida")


func _check_anchor() -> void:
	_canvas.clear()
	await _seconds(0.3)
	await _pick(2)
	_button(Vector2(150, 120), true)
	for x in range(150, 950, 20):
		_motion(Vector2(x, 120), 0.6)
	await _frames(2)
	var anchor: FakeAudioBridge.Layer = _audio.layers[0]
	_check(anchor.gestures == 0, "Mientras se dibuja, la capa suena neutra")
	_button(Vector2(950, 120), false)
	_check(anchor.gestures == 1 and anchor.register_shift >= 5 and anchor.cycle == 0.0 and anchor.density < 0.15,
			"Al soltar, el primer trazo fija la capa: registro %+d, frase entera y densidad %.2f" % [anchor.register_shift, anchor.density])
	await _seconds(0.2)
	_check(anchor.gestures == 1, "  y se manda una sola vez")

	var shift := anchor.register_shift
	var bare := anchor.density
	var touched := _audio.touched
	_line(Vector2(300, 170), Vector2(340, 330), 0.6, 10) # Corto y hacia abajo: por sí solo sería otra cosa
	_check(_audio.layers.size() == 1 and _audio.touched == touched + 1, "Un detalle cercano se une y despierta la capa")
	_check(anchor.register_shift == shift and anchor.cycle == 0.0, "  sin tocar su registro ni su frase")
	_check(anchor.density > bare + 0.05 and anchor.density < bare + 0.2, "  y sube un poco su densidad (%.2f a %.2f)" % [bare, anchor.density])
	var steps: Array[float] = [anchor.density]
	for i in 10:
		_line(Vector2(300 + 30 * i, 90), Vector2(330 + 30 * i, 60), 0.6, 5)
		steps.append(anchor.density)
	_check(range(1, 11).all(func(i: int) -> bool: return steps[i] > steps[i - 1]) and steps[-1] < 1.0 and steps[-1] > 0.75,
			"Dibujar detalles la hace florecer sin pasarse (%.2f)" % steps[-1])
	for i in 11:
		_key(KEY_Z, true, true)
	_check(is_equal_approx(anchor.density, bare) and _painting().strokes.size() == 1, "Deshacer los detalles la devuelve a su sitio")

	# El mismo instrumento, lejos: abajo y a un lado.
	_line(Vector2(150, 560), Vector2(280, 560), 0.6, 10)
	_check(_audio.layers.size() == 2 and _audio.layers[1].register_shift <= -5 and _audio.layers[1].cycle == 1.0,
			"Lejos en vertical, otra capa del mismo papel con su registro (%+d) y su motivo" % _audio.layers[1].register_shift)
	_line(Vector2(880, 420), Vector2(1080, 420), 0.6, 10)
	_check(_audio.layers.size() == 3 and _audio.layers[2].cycle == 2.0, "Lejos en horizontal, tambien")
	_check(anchor.register_shift == shift and anchor.cycle == 0.0, "  y la primera sigue como estaba")
	_canvas.clear()

	await _click(_ui("TouchButton")) # Con el sonido al soltar
	_line(Vector2(150, 560), Vector2(950, 560), 0.6)
	_check(_audio.layers[0].gestures == 1 and _audio.layers[0].register_shift <= -5, "Con 'Al tocar' desactivado, el gesto llega igual")
	await _click(_ui("TouchButton"))
	_canvas.clear()
	await _seconds(0.3)


func _check_eraser() -> void:
	_canvas.clear()
	await _seconds(0.3)
	await _pick(0)
	_line(Vector2(850, 500), Vector2(1080, 500), 0.6)
	await _pick(1)
	_line(Vector2(100, 100), Vector2(400, 100), 0.6) # Ancla
	_line(Vector2(100, 200), Vector2(400, 200), 0.6) # Detalle
	var shared: FakeAudioBridge.Layer = _audio.layers[1]
	var full := shared.density
	var shift := shared.register_shift
	_check(_audio.layers.size() == 2, "Tres trazos en dos capas")

	await _click(_ui("EraseButton"))
	_check(_mode() == "Borrar" and _ui("EraseButton").button_pressed, "El boton activa la goma")
	_hover_at(Vector2(700, 300))
	await _seconds(0.3)
	_check(_cursor().visible and _cursor().position == Vector2(700, 300) and _cursor().level > 0.9, "Un anillo sigue al lapiz")
	_line(Vector2(700, 300), Vector2(750, 300), 0.6, 5)
	_check(_painting().strokes.size() == 3 and _painting().history.size() == 3, "Borrar en vacio no hace nada ni gasta un Deshacer")

	var detail: MusicalStroke = _painting().strokes[2]
	var anchor: MusicalStroke = _painting().strokes[1]
	_line(Vector2(80, 200), Vector2(420, 200), 0.99)
	_check(_painting().strokes.size() == 2 and detail not in _painting().strokes and _audio.layers.size() == 2, "Repasarlo entero borra ese trazo y ningun otro")
	_check(shared.density < full and shared.register_shift == shift and _audio.layers.has(1), "  su capa sigue sonando")
	_check(shared.density < full, "  con menos densidad (%.2f a %.2f)" % [full, shared.density])
	await _seconds(0.1)
	_check(detail.visible and detail._brightness < 0.95 and detail._brightness > 0.2, "  y se desvanece poco a poco (%.2f)" % detail._brightness)
	await _shot("16_goma")
	await _seconds(0.5)
	_check(not detail.visible, "  hasta desaparecer")
	var removed := _audio.removed
	var alone := shared.density
	_line(Vector2(80, 100), Vector2(420, 100), 0.99)
	_check(_audio.removed == removed + 1 and not _audio.layers.has(1) and _painting().pool.layers.size() == 1, "Borrar el ultimo de la capa la apaga y libera su sitio")
	_check(_ui("CountLabel").text == "1 trazo", "  y el contador lo dice")

	_key(KEY_Z, true, true)
	var back: FakeAudioBridge.Layer = _audio.layers.get(1)
	_check(back != null and _painting().strokes[1] == anchor and anchor.layer_id == 1, "Deshacer devuelve el trazo, su sitio y su capa")
	_check(back.pattern == 1 and back.register_shift == shift and is_equal_approx(back.density, alone), "  con el mismo registro y la misma densidad")
	_key(KEY_Z, true, true)
	_check(_painting().strokes == [_painting().strokes[0], anchor, detail] and _audio.layers.size() == 2 and is_equal_approx(back.density, full), "  y otra vez, el anterior")
	await _seconds(0.5)
	_check(anchor.visible and detail.visible and detail._brightness == 1.0, "  ya visibles")

	# Sin el ancla, la capa conserva lo que ella fijó.
	_line(Vector2(80, 100), Vector2(420, 100), 0.99)
	_check(_audio.layers.size() == 2 and back.register_shift == shift and back.density < full, "Borrar el ancla no cambia el registro de los demas")
	_key(KEY_Z, true, true)
	_check(_painting().pool.by_id(1).strokes[0] == anchor, "  y al recuperarla vuelve a ser el ancla")

	# Una pasada rápida: muestras muy separadas.
	_button(Vector2(70, 100), true)
	_motion(Vector2(430, 100), 0.99)
	_motion(Vector2(430, 200), 0.99)
	_motion(Vector2(70, 200), 0.99)
	_check(_painting().strokes.size() == 1, "Una pasada rapida no se salta ningun trozo")
	_motion(Vector2(830, 500), 0.99)
	_motion(Vector2(1100, 500), 0.99)
	_button(Vector2(1100, 500), false)
	_check(_painting().strokes.is_empty() and _audio.layers.is_empty(), "  y sigue borrando hasta levantar")
	_check(_ui("ClearButton").disabled and not _ui("UndoButton").disabled, "Con todo borrado solo queda Deshacer")
	_key(KEY_Z, true, true)
	_check(_painting().strokes.size() == 3 and _audio.layers.size() == 2 and _painting().history.size() == 3, "Deshacer revierte la pasada entera")

	# Otros trazos después de borrar: la ranura libre se reutiliza y Deshacer va en orden.
	_line(Vector2(830, 500), Vector2(1100, 500), 0.99)
	_check(not _audio.layers.has(0), "La capa 0 queda libre")
	await _pick(4)
	_check(_mode() == "Pintar", "Elegir un color deja la goma")
	_line(Vector2(850, 200), Vector2(1080, 200), 0.6)
	_check(_audio.layers[0].pattern == 4, "  y el trazo nuevo ocupa el sitio libre")
	_key(KEY_Z, true, true)
	_check(not _audio.layers.has(0), "Deshacer quita primero el nuevo")
	_key(KEY_Z, true, true)
	_check(_audio.layers[0].pattern == 0 and _painting().strokes.size() == 3, "  y luego recupera el borrado")
	for i in 3:
		_key(KEY_Z, true, true)
	_check(_painting().strokes.is_empty() and _audio.layers.is_empty() and _ui("UndoButton").disabled, "  y por ultimo quita los tres, sin restos")
	await _seconds(0.5)
	_check(_hidden() == _nodes() and _painting().sent_shapes.is_empty() and _painting().sent_masks.is_empty(), "  ni a la vista ni en el motor: solo los que esperan a Rehacer (%d)" % _nodes())
	_painting().forget_undone()
	await _seconds(0.5)
	_check(_nodes() == 0, "  y al soltarlos, ni en memoria")

	# Limpiar es una pasada más.
	for i in 3:
		_line(Vector2(100, 100 + 150 * i), Vector2(400, 100 + 150 * i), 0.6)
	await _click(_ui("EraseButton"))
	_line(Vector2(80, 100), Vector2(420, 100), 0.99)
	await _click(_ui("ClearButton"))
	_check(_painting().strokes.is_empty() and _audio.layers.is_empty() and not _ui("UndoButton").disabled, "Limpiar tras borrar se puede deshacer")
	_key(KEY_Z, true, true)
	_check(_painting().strokes.size() == 2, "  primero vuelve lo que se llevo la papelera")
	_key(KEY_Z, true, true)
	_check(_painting().strokes.size() == 3 and _painting().history.size() == 3, "  y despues, lo que se habia llevado la goma")
	await _check_wipe()

	# Lo borrado no se acumula sin fin.
	for pass_index in 5:
		await _pick(pass_index)
		for i in 30:
			_line(Vector2(100 + 30 * i, 100), Vector2(100 + 30 * i, 140), 0.6, 4)
		await _click(_ui("EraseButton"))
		_line(Vector2(60, 120), Vector2(1060, 120), 0.6, 20)
	await _seconds(0.6)
	_check(_painting().strokes.is_empty() and _painting().get_node("Strokes").get_child_count() == 120, "De 150 borrados se guardan como mucho 128")
	for i in 4:
		_key(KEY_Z, true, true)
		for k in 30:
			_key(KEY_Z, true, true)
	_check(_painting().strokes.is_empty() and _painting().history.is_empty() and _audio.layers.is_empty(), "  y Deshacer sigue cuadrando")
	await _click(_ui("EraseButton"))
	await _seconds(0.5)


## La papelera, con el lienzo lleno: todo vuelve a su sitio y sin desbordar la cola del audio, que admite 64 órdenes.
func _check_wipe() -> void:
	_canvas.clear()
	await _seconds(0.3)
	for i in 128:
		if i % 32 == 0:
			await _pick([1, 3, 2, 4][i / 32])
		var from := Vector2(80 + 125 * (i % 8), 70 + 110 * (i / 8 % 4) + 6 * (i / 32))
		_line(from, from + Vector2(70, 20), 0.6, 4)
	_line(Vector2(80, 470), Vector2(180, 480), 0.6) # No cabe: no cuenta
	await _click(_ui("ShadesButton"))
	_line(Vector2(60, 80), Vector2(300, 90), 0.8)
	await _click(_ui("ShadesButton"))
	var strokes: Array = _painting().strokes.duplicate()
	var history: int = _painting().history.size()
	var ids: Array = strokes.map(func(stroke: MusicalStroke) -> int: return stroke.layer_id)
	var shades: Array = strokes.map(func(stroke: MusicalStroke) -> Array: return stroke.shades)
	await _seconds(2.0) # Cada capa se asienta en su sitio
	var sound := _heard()
	_check(strokes.size() == 128 and _audio.layers.size() > 6, "Un lienzo lleno: 128 trazos en %d capas" % _audio.layers.size())
	await _click(_ui("ClearButton"))
	_check(_painting().strokes.is_empty() and _audio.layers.is_empty() and _painting().history.size() == history + 1, "La papelera se lo lleva todo en un solo paso")
	_check("Deshacer" in _canvas.get_node("%Toolbar").announcement[1], "  y recuerda que se puede deshacer")
	var before := [_audio.touched, _audio.added]
	_key(KEY_Z, true, true)
	_check(_painting().strokes == strokes and _painting().history.size() == history, "Deshacer devuelve los 128, en su orden")
	_check(strokes.map(func(stroke: MusicalStroke) -> int: return stroke.layer_id) == ids and _heard() == sound, "  con sus mismas capas y su mismo sonido")
	_check(strokes.map(func(stroke: MusicalStroke) -> Array: return stroke.shades) == shades, "  y sus matices")
	var orders: int = _audio.touched - before[0] + _audio.added - before[1] + 2 * _audio.layers.size()
	_check(orders <= 48, "  sin llenar la cola del audio (%d ordenes como mucho)" % orders)
	await _seconds(0.5)
	_check(strokes.all(func(stroke: MusicalStroke) -> bool: return stroke.visible and stroke._brightness == 1.0), "  y todos a la vista")
	_key(KEY_Z, true, true)
	_check(_painting().strokes.size() == 128 and _painting().history.size() == history - 1, "  y se sigue deshaciendo desde ahi")

	# El paisaje, igual; y las dos capas, una detrás de otra.
	_canvas.clear()
	_line(Vector2(200, 300), Vector2(600, 300), 0.6)
	await _click(_ui("LandButton"))
	var land: CanvasBackground.Landscape = _painting().landscape
	for tool: int in [0, 2, 3]:
		await _click(_ui("Tools").get_child(tool))
		_line(Vector2(200 + 100 * tool, 200), Vector2(400 + 100 * tool, 230), 0.6)
	var shapes := land.shapes.duplicate()
	await _click(_ui("ClearButton"))
	await _click(_ui("ClearButton"))
	_check(land.shapes.is_empty() and _painting().strokes.is_empty() and _ui("ClearButton").disabled, "Dos toques vacian paisaje y musica")
	await _click(_ui("UndoButton"))
	_check(_painting().strokes.size() == 1 and land.shapes.is_empty() and _audio.layers.size() == 1, "  y se deshacen uno a uno: primero la musica")
	await _click(_ui("UndoButton"))
	_check(land.shapes == shapes and _painting().history.size() == 4, "  y luego el paisaje")
	await _click(_ui("Tools").get_child(LandShape.Tool.BLOT))
	for i in 5: # Vaciar una y otra vez no guarda máscaras sin fin
		for k in 40:
			_line(Vector2(60 + 20 * k, 420), Vector2(90 + 20 * k, 440), 0.3, 3)
		_canvas.wipe()
	_check(land._masks.size() in range(80, 129), "  sin acumular formas borradas sin fin (%d)" % land._masks.size())
	await _click(_ui("LandButton"))
	_canvas.clear()
	_canvas.clear()
	await _seconds(0.3)


## Lo que fija el sonido de cada capa.
func _heard() -> Dictionary:
	var all := {}
	for id: int in _audio.layers:
		var layer: FakeAudioBridge.Layer = _audio.layers[id]
		all[id] = [layer.pattern, layer.register_shift, snappedf(layer.density, 0.001), snappedf(layer.pan, 0.05)]
	return all


## La goma se lleva el trozo que toca; el resto del trazo sigue, con su sitio y su capa.
func _check_cutting() -> void:
	_canvas.clear()
	await _seconds(0.3)
	await _pick(1)
	_line(Vector2(100, 300), Vector2(900, 300), 0.6)
	var stroke: MusicalStroke = _painting().strokes[0]
	var full: float = _audio.layers[0].density
	var pan := stroke.pan
	await _click(_ui("EraseButton"))
	for ink in [false, true]:
		var skin := "papel" if ink else "de noche"
		_painting().background.show_paper(Papers.SHEET if ink else Papers.STARS, 0, Vector2.ZERO, true)
		await _frames(2)
		_check(_paints(stroke, Vector2(500, 300), ink) and _paints(stroke, Vector2(300, 300), ink), "El trazo esta entero (%s)" % skin)
		var whole := [stroke._vertices.duplicate(), stroke._indices.duplicate(), stroke._ink_axis.duplicate(), stroke._ink_indices.duplicate()]
		var history: int = _painting().history.size()
		_line(Vector2(500, 200), Vector2(500, 400), 0.4, 8)
		await _frames(2)
		_check(_painting().strokes == [stroke] and _audio.layers.size() == 1 and _painting().history.size() == history + 1, "Cruzarlo con la goma no se lleva el trazo ni su capa")
		_check(not _paints(stroke, Vector2(500, 300), ink) and _paints(stroke, Vector2(300, 300), ink) and _paints(stroke, Vector2(700, 300), ink), "  solo el trozo que toca")
		_check(stroke.distance_to(Vector2(500, 300)) > 15.0 and stroke.distance_to(Vector2(300, 300)) < 1.0, "  y ahi ya no hay trazo que deformar (%.0f px)" % stroke.distance_to(Vector2(500, 300)))
		await _shot("57_corte_" + ("papel" if ink else "noche"))
		_key(KEY_Z, true, true)
		await _frames(2)
		_check(not stroke.gone.has(1) and whole == [stroke._vertices, stroke._indices, stroke._ink_axis, stroke._ink_indices], "  Deshacer lo deja como estaba, vertice a vertice")

	# Varias pasadas: la capa se aligera, el paneo sigue a lo que queda y no quedan motas.
	_line(Vector2(80, 300), Vector2(480, 300), 0.99)
	await _seconds(0.2)
	var worn: int = _audio.layers[0].mask
	_check(worn & 0x7FFF == 0 and worn >> 17 == 0x7FFF and stroke.pan > pan + 0.1 and _audio.layers[0].density == full,
			"Sin media pincelada, la capa calla esa mitad (%08x) y se va hacia lo que queda" % worn)
	for x in range(560, 900, 45):
		_line(Vector2(x, 200), Vector2(x, 400), 0.05, 8)
	var run := 0
	var shortest := 1000
	for i in stroke.gone.size() + 1:
		if i < stroke.gone.size() and not stroke.gone[i]:
			run += 1
		elif run > 0:
			shortest = mini(shortest, run)
			run = 0
	_check(shortest >= MusicalStroke.MIN_PIECE, "Ningun resto es una mota (%d puntos el menor)" % shortest)
	_line(Vector2(480, 300), Vector2(920, 300), 0.99)
	_check(_painting().strokes.is_empty() and _audio.layers.is_empty(), "Al irse el ultimo trozo se va el trazo y calla su capa")
	_key(KEY_Z, true, true)
	await _frames(2)
	_check(_painting().strokes == [stroke] and stroke.points_left() > 0 and stroke.gone.has(1) and _audio.layers.size() == 1, "Deshacer devuelve los trozos que habia antes de esa pasada")
	while not _painting().history.is_empty() and _painting().history[-1] != stroke:
		_key(KEY_Z, true, true)
	_check(not stroke.gone.has(1) and is_equal_approx(_audio.layers[0].density, full) and _audio.layers[0].mask == 0xFFFFFFFF, "  y, una a una, todas las demas")

	# Cuanto más se aprieta, más abarca.
	var bites: Array[int] = []
	for pressure: float in [0.05, 0.5, 0.95]:
		_press_at(Vector2(500, 300), pressure)
		bites.append(stroke.gone.count(1))
		_key(KEY_Z, true, true)
	_check(bites[0] > 0 and bites[1] > bites[0] and bites[2] > bites[1], "Apretando la goma se borra mas de una vez %s" % [bites])


## Trazos largos, bajos y lisos: una nota que no se mueve, para construir encima.
func _check_held_notes() -> void:
	_canvas.clear()
	await _seconds(0.3)
	await _pick(0)
	_line(Vector2(150, 560), Vector2(950, 560), 0.6)
	_check(_audio.layers[0].held and _audio.layers[0].gestures == 1, "Un trazo largo y bajo es una nota sostenida")
	_line(Vector2(200, 540), Vector2(980, 540), 0.6)
	_check(_audio.layers.size() == 1 and _audio.layers[0].held, "  y otro igual que se le une no la mueve")
	_line(Vector2(300, 520), Vector2(380, 500), 0.6, 10)
	_check(not _audio.layers[0].held, "  un detalle encima la pone en marcha")
	_key(KEY_Z, true, true)
	_check(_audio.layers[0].held, "  y al deshacerlo vuelve a quedarse quieta")
	_canvas.clear()
	await _seconds(0.3)
	var held := func(from: Vector2, to: Vector2, height := 0.0) -> bool:
		return StrokeGesture.measure(_sampled(func(t: float) -> Vector2:
				return from.lerp(to, t) + Vector2(0.0, height * sin(TAU * 4.0 * t))), Vector2(SIZE)).held
	_check(held.call(Vector2(200, 560), Vector2(900, 560), 12.0), "Una mano algo temblorosa tambien vale")
	_check(not held.call(Vector2(200, 300), Vector2(900, 300)) and not held.call(Vector2(200, 560), Vector2(500, 560))
			and not held.call(Vector2(200, 520), Vector2(900, 520), 90.0), "Arriba, corto o rizado, no")


## ¿Pinta algo el trazo en `at`, según su malla en reposo?
func _paints(stroke: MusicalStroke, at: Vector2, ink: bool) -> bool:
	if ink: # Esta malla lleva solo el eje: el ancho lo pone el shader
		for i in range(0, stroke._ink_indices.size(), 3):
			var from: Vector2 = stroke._ink_axis[stroke._ink_indices[i]]
			var to: Vector2 = stroke._ink_axis[stroke._ink_indices[i + 2]]
			if Geometry2D.get_closest_point_to_segment(at, from, to).distance_to(at) < 1.0:
				return true
		return false
	var vertices: PackedVector2Array = stroke._vertices
	var indices: PackedInt32Array = stroke._indices
	for i in range(0, indices.size(), 3):
		if Geometry2D.is_point_in_polygon(at + Vector2(0.3, 0.7), PackedVector2Array([vertices[indices[i]], vertices[indices[i + 1]], vertices[indices[i + 2]]])):
			return true
	return false


## Apoya el lápiz con esa presión y lo levanta, sin moverlo.
func _press_at(pos: Vector2, pressure: float) -> void:
	_button(pos, true)
	_motion(pos, pressure)
	_button(pos, false)


func _check_pen_eraser() -> void:
	_canvas.clear()
	await _pick(2)
	_line(Vector2(200, 200), Vector2(700, 200), 0.6)
	_line(Vector2(200, 480), Vector2(700, 480), 0.6)
	_hover_at(Vector2(450, 100), true)
	await _frames(2)
	_check(_mode() == "Borrar" and _cursor().visible, "Dar la vuelta al lapiz basta para ver la goma")
	_button(Vector2(450, 150), true)
	for i in 10:
		_motion(Vector2(450, 150 + 10 * i), 0.6, MOUSE_BUTTON_MASK_LEFT, true)
	_button(Vector2(450, 240), false)
	_check(_painting().strokes.size() == 2 and _painting().strokes[0].gone.has(1) and _painting().drawing == null, "  y borra al pasar, sin pintar")
	_hover_at(Vector2(460, 240))
	await _frames(2)
	_check(_mode() == "Pintar" and _canvas._mode == Toolbar.Mode.PAINT, "Al volver a la punta sigue la herramienta de antes")
	_line(Vector2(200, 100), Vector2(700, 100), 0.6)
	_check(_painting().strokes.size() == 3, "  y pinta")
	var layers := _audio.layers.size()

	# El driver solo lo dice con el lápiz ya apoyado.
	_button(Vector2(450, 420), true)
	_check(_painting().drawing != null, "Si al apoyar no se sabe aun, empieza un trazo")
	for i in 10:
		_motion(Vector2(450, 430 + 10 * i), 0.6, MOUSE_BUTTON_MASK_LEFT, true)
	_button(Vector2(450, 520), false)
	_check(_painting().drawing == null and _painting().strokes.size() == 3 and _painting().strokes[1].gone.has(1) and _audio.layers.size() == layers, "  que se descarta en cuanto se sabe, y borra")
	_hover_at(Vector2(460, 520))
	_canvas.clear()
	await _seconds(1.0)
	await _pick(2)
	_line(Vector2(200, 300), Vector2(500, 300), 0.6)
	await _click(_ui("EraseButton"))
	_line(Vector2(180, 300), Vector2(520, 300), 0.99)
	_check(_painting().strokes.is_empty(), "Y frotando, un trazo entero")

	# Otra escena entre borrar y deshacer: vuelve con los colores de ahora.
	_audio.active_scene = 3
	await _seconds(1.5)
	_key(KEY_Z, true, true)
	_check(_painting().strokes.size() == 1 and _wears(_canvas._biomes[3]), "Lo recuperado lleva los colores de la escena que suena")
	_audio.active_scene = 0
	_key(KEY_SPACE, true)
	_check(_canvas.is_deforming(), "Con la goma, Espacio tambien deforma un momento")
	_key(KEY_SPACE, false)
	await _click(_ui("EraseButton"))
	_canvas.clear()
	await _seconds(1.5)


func _cursor() -> Node2D:
	return _canvas.get_node("EraserCursor")


func _hover_at(pos: Vector2, inverted := false) -> void:
	_motion(pos, 0.0, 0, inverted)


## Puntos de una curva, de t = 0 a 1.
func _sampled(curve: Callable) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in 201:
		points.append(curve.call(i / 200.0))
	return points


# Escenas inventadas, nunca las del usuario: tres de Jazz y una de cada uno de los demás géneros.
# La carpeta lleva además tres archivos que hay que omitir.
const IMPORTED := ["Ambient & Downtempo - Minor Prog 15", "Jazz - Major Prog 07", "Folk - Minor Prog 3",
		"Neo-Soul - Major Prog 19", "Techno & Melodic Techno - Minor Prog 17", "Reggae - Major Prog 1",
		"Una escena de nombre larguísimo", "Jazz - Minor Prog 08", "Jazz - Major Prog 09", "Disco - Major Prog 1",
		"Funk - Major Prog 1", "Soul & Motown - Minor Prog 1"]


## La app recién abierta, con un puente falso y sin tocar los archivos del usuario.
func _painting() -> Painting:
	return _canvas.get_node("Painting")


func _open_app(folder: String, welcome: bool) -> void:
	_canvas = load("res://scenes/main_canvas.tscn").instantiate()
	var real := _canvas.get_node("AudioBridge")
	_canvas.remove_child(real)
	real.free()
	_audio = FakeAudioBridge.new()
	_audio.name = "AudioBridge"
	_canvas.add_child(_audio)
	_canvas.scenes_folder = folder
	_canvas.memory_path = _memory()
	_canvas.works_folder = _works_for_app # Nunca la del usuario
	_canvas.show_welcome = welcome
	root.add_child(_canvas)
	await _frames(3)


func _memory() -> String:
	return OS.get_user_data_dir().path_join("biomas_de_prueba_%d.cfg" % OS.get_process_id())


func _folder() -> String:
	return OS.get_user_data_dir().path_join("escenas_de_prueba_%d" % OS.get_process_id())


func _make_scenes_folder(names: Array = IMPORTED) -> String:
	DirAccess.make_dir_absolute(_folder())
	var files := {"notas.txt": "chroma-scene 1\nchord 4 0 0 0", "rota.chroma-scene": "chroma-scene 1\nname Rota",
			"binaria.chroma-scene": "a" + char(1) + "b"}
	for i in names.size():
		files["%02d.chroma-scene" % i] = ("chroma-scene 1\nname %s\nmode %s\nbpm 84\nchord 4 0 0 0 4 7"
				% [names[i], "AMinor" if "Minor" in names[i] else "CMajor"])
	for file: String in files:
		FileAccess.open(_folder().path_join(file), FileAccess.WRITE).store_string(files[file])
	return _folder()


func _remove_scenes_folder() -> void:
	for file in DirAccess.get_files_at(_folder()):
		DirAccess.remove_absolute(_folder().path_join(file))
	DirAccess.remove_absolute(_folder())


func _check_library() -> void:
	var titles: Array = _strip()._cards.map(func(c: SceneCard) -> String: return c.biome.title)
	_check(titles == ["Ambient", "Neo-Soul", "Folk", "Jazz", "Techno", "Reggae", "Una escena de…", "Disco", "Funk", "Soul"],
			"La tira tiene una tarjeta por genero, y se omiten los archivos que no sirven %s" % [titles])
	_check(_canvas._biomes.size() == 5 + IMPORTED.size() and _card("Jazz").biome.scenes.size() == 3, "  con las tres escenas de Jazz en la misma")
	var bridge := FakeAudioBridge.new()
	var alone := SceneLibrary.load_all(bridge, _folder().path_join("no_existe"))
	bridge.free()
	var choices := SceneLibrary.choices(alone)
	_check(alone.size() == 5 and choices.size() == 1 and choices[0].title == "Brasas", "Sin carpeta se ofrece solo Brasas")
	_check(SceneLibrary.or_own(_make_scenes_folder()) == _folder() and SceneLibrary.or_own(_folder().path_join("no_existe")) == SceneLibrary.OWN_FOLDER,
			"Sin escenas importadas se usan las de la app")
	_remove_scenes_folder()
	bridge = FakeAudioBridge.new()
	var ours := SceneLibrary.choices(SceneLibrary.load_all(bridge, SceneLibrary.OWN_FOLDER))
	bridge.free()
	_check(ours.map(func(b: SceneLibrary.Biome) -> String: return b.title) == ["Ambient", "Clásica", "Neo-Soul", "Folk", "Gospel", "Jazz", "Pop", "Techno"]
			and ours.all(func(b: SceneLibrary.Biome) -> bool: return b.scenes.size() == 3), "  y salen las ocho criaturas, con tres cada una")
	_check_palettes(_canvas._biomes.values().map(func(b: SceneLibrary.Biome) -> PackedColorArray: return b.palette))


## Lo que promete la baraja: todas antes de repetir, y nunca dos veces seguidas la misma.
func _check_shuffle() -> void:
	var biome := SceneLibrary.Biome.new()
	biome.scenes = [5, 6, 7, 8, 9, 10, 11, 12]
	var complete := true
	var back_to_back := false
	var firsts := {}
	var last := -1
	for turn in 60:
		var heard := {}
		for i in 8:
			var id := biome.next_scene()
			if i == 0:
				firsts[id] = true
			back_to_back = back_to_back or id == last
			heard[id] = true
			biome.hear(id)
			last = id
		complete = complete and heard.size() == 8
	_check(complete and not back_to_back, "Un bioma suena entero antes de repetir, y nunca dos veces seguidas lo mismo")
	_check(firsts.size() > 3, "  en un orden que cambia (%d comienzos distintos)" % firsts.size())
	var kept := SceneLibrary.Biome.new()
	kept.scenes = [1, 2]
	kept.hear(1)
	_check(range(20).all(func(_i: int) -> bool: return kept.next_scene() == 2), "Lo que se pide y no llega a sonar sigue pendiente")
	var single := SceneLibrary.Biome.new()
	single.scenes = [3]
	var first := single.next_scene()
	single.hear(3)
	_check(first == 3 and single.next_scene() == 3, "Un bioma con una sola escena la da siempre")


func _check_palettes(palettes: Array) -> void:
	var ordered := true
	var distinct := true
	for palette: PackedColorArray in palettes:
		ordered = ordered and _is_a_box(palette)
		for role in range(1, 5): # Los que lleva cada herramienta de entrada, y la celesta
			for other in role:
				var a := palette[PICKS[role][1]]
				var b := palette[PICKS[other][1]]
				distinct = distinct and Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length() > 0.22
	_check(ordered, "En todas las cajas, de abajo arriba: tierras, cuerpo y luces")
	_check(distinct, "  y los colores de entrada se distinguen entre si")


## 15 pigmentos: cada familia se aclara de fila en fila, y ninguna tierra es más clara que una luz.
func _is_a_box(palette: PackedColorArray) -> bool:
	var ok := palette.size() == 15
	var darkest_light := 1.0
	var lightest_earth := 0.0
	for column in 5:
		for row in range(1, 3):
			ok = ok and palette[5 * row + column].ok_hsl_l > palette[5 * row - 5 + column].ok_hsl_l + 0.03
		lightest_earth = maxf(lightest_earth, palette[column].ok_hsl_l)
		darkest_light = minf(darkest_light, palette[10 + column].ok_hsl_l)
	for one in palette.size():
		for other in one:
			ok = ok and Vector3(palette[one].r - palette[other].r, palette[one].g - palette[other].g, palette[one].b - palette[other].b).length() > 0.05
	return ok and darkest_light > lightest_earth + 0.2


## En papel la regla es la contraria: el pigmento tiene que verse sobre la hoja más clara.
func _check_inks(biomes: Array[SceneLibrary.Biome]) -> void:
	var sheet := Color(Papers.TINTS[0][1])
	var weakest := INF
	var distinct := true
	var ordered := true
	for biome in biomes:
		ordered = ordered and _is_a_box(biome.ink)
		for pigment in biome.ink:
			weakest = minf(weakest, _contrast(pigment, sheet))
		for role in 5:
			for other in role:
				var a := biome.ink[PICKS[role][1]]
				var b := biome.ink[PICKS[other][1]]
				distinct = distinct and Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length() > 0.15
	_check(ordered, "  y tambien las de papel")
	_check(weakest > 1.5 and distinct, "Los pigmentos se ven sobre el papel (contraste minimo %.1f) y se distinguen entre si" % weakest)


static func _contrast(a: Color, b: Color) -> float:
	var one := a.srgb_to_linear().get_luminance() + 0.05
	var other := b.srgb_to_linear().get_luminance() + 0.05
	return maxf(one, other) / minf(one, other)


## Los géneros van desordenados a propósito, con un modo de cada y dos que no tienen criatura.
func _check_biomes() -> void:
	var names := []
	for genre: String in ["Reggae", "Jazz", "Techno & Melodic Techno", "Pop & Future Pop", "Gospel", "Folk", "Neo-Soul",
			"Classical", "Ambient & Downtempo", "Disco"]:
		names.append_array([genre + " - Major Prog 01", genre + " - Minor Prog 02"])
	names.append("Hecha a mano")
	names.append("Jazz - Minor Prog 03")
	var bridge := FakeAudioBridge.new()
	var all := SceneLibrary.load_all(bridge, _make_scenes_folder(names))
	var second := FakeAudioBridge.new()
	var again := SceneLibrary.load_all(second, _folder())
	second.free()
	_remove_scenes_folder()
	var biomes := SceneLibrary.choices(all)
	var titles := biomes.map(func(b: SceneLibrary.Biome) -> String: return b.title)
	_check(titles.slice(0, 8) == ["Ambient", "Clásica", "Neo-Soul", "Folk", "Gospel", "Jazz", "Pop", "Techno"],
			"Los ocho biomas salen siempre en el mismo orden %s" % [titles.slice(0, 8)])
	var others := titles.slice(8)
	others.sort()
	_check(others == ["Disco", "Hecha a mano", "Reggae"], "  y detras, los generos sin criatura")

	var grouped := 0
	var consistent := true
	for biome in biomes:
		grouped += biome.scenes.size()
		for id in biome.scenes:
			consistent = consistent and biome.genre == bridge.scenes[id].name.get_slice(" - ", 0)
	_check(consistent and grouped == names.size(), "Cada escena esta en el bioma de su genero, y en uno solo (%d)" % grouped)
	_check(biomes[5].scenes.size() == 3 and biomes[0].scenes.size() == 2, "  con mayores y menores juntas")
	var shaders := {}
	for biome in biomes.slice(0, 8):
		shaders[biome.creature] = true
	_check(shaders.size() == 8 and not shaders.has(SceneLibrary.FLOWER), "Cada bioma tiene su propia criatura")
	_check(biomes.slice(8).all(func(b: SceneLibrary.Biome) -> bool: return b.creature == SceneLibrary.FLOWER and b.paper == Papers.PETALS),
			"  y los demas generos, una flor")
	_check_palettes(biomes.map(func(b: SceneLibrary.Biome) -> PackedColorArray: return b.palette))
	_check_inks(biomes)
	var day := biomes.slice(0, 8).filter(func(b: SceneLibrary.Biome) -> bool: return not Papers.at(b.paper).night)
	_check(day.map(func(b: SceneLibrary.Biome) -> String: return b.title) == ["Ambient", "Clásica", "Folk", "Pop"],
			"Cuatro biomas nacen en papel y cuatro de noche")
	var same := true
	var repeated := SceneLibrary.choices(again)
	for i in biomes.size():
		same = same and biomes[i].palette == repeated[i].palette and biomes[i].ink == repeated[i].ink and biomes[i].petals_tint == repeated[i].petals_tint
	_check(same, "Al volver a abrir la app cada genero conserva su aspecto")
	_check(all.size() == biomes.size() + 5 and all.slice(0, 5).all(func(b: SceneLibrary.Biome) -> bool: return b.genre.is_empty()),
			"Las cinco escenas propias no se ofrecen si hay biomas")
	bridge.free()

	# Las criaturas, dormidas y despiertas, tal como las dibuja la tarjeta.
	var wall := ColorRect.new()
	wall.color = Color("fffaf0")
	wall.size = SIZE
	wall.z_index = 100
	root.add_child(wall)
	var cards: Array[SceneCard] = []
	for i in 16:
		var card := SceneCard.new()
		card.setup(biomes[i % 8], _strip().font)
		card.position = Vector2(40 + 138 * (i % 8), 110 + 260 * (i / 8))
		card.is_active = i >= 8
		wall.add_child(card)
		cards.append(card)
	for i in 40:
		for card in cards:
			card.animate(0.03, 0.3, 0.0)
		await _frames(1)
	_check(cards.all(func(c: SceneCard) -> bool: return (c._creature.awake > 0.9) == c.is_active), "Las ocho criaturas duermen y se despiertan")
	await _shot("16_biomas")
	wall.queue_free()


func _check_welcome_layout() -> void:
	var biomes: Array[SceneLibrary.Biome] = []
	for genre: String in SceneLibrary.GENRES:
		biomes.append(SceneLibrary._biome_of(genre))
	for i in 6:
		biomes.append(SceneLibrary._biome_of("Genero %d" % i))
	var inside := true
	var apart := true
	var clear := true
	var readable := true
	var air := INF
	for count: int in [1, 8, 14]:
		var welcome: Welcome = load("res://ui/welcome.tscn").instantiate()
		root.add_child(welcome)
		welcome.set_anchors_preset(Control.PRESET_TOP_LEFT)
		welcome.setup(biomes.slice(0, count))
		for area: Vector2 in [Vector2(1152, 648), Vector2(1920, 1080), Vector2(2560, 1080), Vector2(1024, 768), Vector2(640, 360)]:
			welcome.size = area
			welcome._arrange()
			welcome.update(0.001, Vector2.ZERO)
			if area.x >= 1000.0: # Del botón del cuaderno al dibujo de la C, que además flota y se levanta
				var fit: float = welcome._letters[0].scale.x * welcome._info.px * welcome._scale
				var at := welcome._to_screen(welcome._letters[0].position)
				var size: float = welcome._info.title.size
				var ink := Rect2(at + Vector2(-0.62 * size, -1.62 * size) * fit, Vector2(1.24 * size, 1.72 * size) * fit)
				var book := Rect2(welcome._book.position, Welcome.BOOK_SIZE)
				var gap := (ink.position - book.end).max(Vector2.ZERO)
				air = minf(air, gap.length())
			var taken: Array[Rect2] = []
			for woken in 9: # Las ocho dormidas y, después, con cada una despierta
				if count == 8 and area.x >= 1000.0:
					readable = readable and _tags_are_clear(welcome, woken - 1)
			for i in welcome._actors.size():
				var actor: Welcome.Actor = welcome._actors[i]
				var unit: float = actor.spot[2] * welcome._scale
				var at := welcome._to_screen(actor.place)
				var body := Rect2(at - Vector2.ONE * 0.7 * unit, Vector2.ONE * 1.4 * unit)
				var tag := welcome._to_screen(actor.tag.position)
				inside = inside and Rect2(Vector2.ZERO, area).encloses(body) and Rect2(Vector2.ZERO, area).has_point(tag)
				if i < 8: # Las ocho de siempre tienen su sitio; las flores van por el prado
					apart = apart and taken.all(func(other: Rect2) -> bool: return not other.intersects(body))
					clear = clear and body.position.y > welcome._to_screen(Vector2(0.0, 250.0)).y
				taken.append(body)
		welcome.free()
	_check(inside and apart, "De 1 a 14 biomas caben en la portada, y las ocho criaturas no se pisan, en cinco pantallas")
	_check(clear, "  y ninguna tapa el titulo")
	_check(readable, "  cada nombre va debajo de la suya, sin tocar a ninguna ni a otro nombre, dormida o despierta")
	_check(air >= 24.0, "  ni el boton del cuaderno, tampoco en 4:3 (al menos %.0f px de aire)" % air)

	# Cada pastilla sale del tamaño de sus letras: el mismo aire a los lados, y arriba sitio para la tilde.
	var tags: Dictionary = (load("res://art/cover/tags.json") as JSON).data
	_check(["Ambient", "Clásica", "Neo-Soul", "Folk", "Gospel", "Jazz", "Pop", "Techno"].all(func(title: String) -> bool: return title in str(tags)),
			"Los ocho nombres estan dibujados a mano")


## Los nombres, con esa criatura despierta (-1, ninguna).
func _tags_are_clear(welcome: Welcome, woken: int) -> bool:
	for i in welcome._actors.size():
		welcome._actors[i].awake = 1.0 if i == woken else 0.0
		welcome._hovered = welcome._actors[woken] if woken >= 0 else null
	welcome.update(0.0, Vector2.ZERO)
	var tags: Array[Rect2] = []
	var bodies: Array[Rect2] = []
	for actor in welcome._actors:
		var size: float = actor.tag.scale.x
		var width: float = welcome._tags.tags[actor.biome.title].size[0] * size
		tags.append(Rect2(actor.tag.position - Vector2(0.5 * width, Welcome.TAG_RISE * size), Vector2(width, (Welcome.TAG_RISE + Welcome.TAG_DROP) * size)))
		var unit: float = actor.creature.unit
		var top := actor.place + Vector2(-0.6, -0.6) * unit
		bodies.append(Rect2(top, actor.place + Welcome.FEET[actor.biome.creature] * unit + Vector2(0.6 * unit, 0.0) - top))
	var ok := true
	for i in tags.size():
		ok = ok and tags[i].end.y < Welcome.HEIGHT and tags[i].position.y >= bodies[i].end.y
		for j in tags.size():
			ok = ok and not tags[i].intersects(bodies[j]) and (i == j or not tags[i].intersects(tags[j]))
	for actor in welcome._actors:
		actor.awake = 0.0
	welcome._hovered = null
	welcome.update(0.0, Vector2.ZERO)
	return ok


func _check_welcome() -> void:
	var usual := _canvas
	var usual_audio := _audio
	root.remove_child(usual) # Su interfaz recibiría también el ratón
	var names := []
	for genre: String in SceneLibrary.GENRES:
		for i in 4:
			names.append("%s - Major Prog %d" % [genre, i])
	var folder := _make_scenes_folder(names)
	await _open_app(folder, true)
	var welcome: Welcome = _ui("Welcome")
	_check(welcome.visible and welcome._actors.size() == 8 and not _ui("Toolbar").visible and not _strip().visible,
			"Al abrir solo se ve la portada, con los ocho biomas")
	_check(not _audio.playing and _audio.scene_requests == 0, "  y nada suena hasta elegir")
	_motion(Vector2(5, 5), 0.0, 0)
	welcome._peek_left = 9.0
	await _seconds(0.3)
	_check(welcome._actors.all(func(a: Welcome.Actor) -> bool: return a.awake < 0.1), "  con todas las criaturas dormidas")
	await _shot("17_portada")
	welcome._peek_left = 0.0
	await _seconds(0.6)
	_check(_awake(welcome).size() == 1, "Cada poco, una abre un ojo sola")
	welcome._peeking = null
	welcome._peek_left = 9.0
	var jazz: Welcome.Actor = welcome._actors[5]
	var gospel: Welcome.Actor = welcome._actors[4]
	_motion(_seen(welcome, jazz), 0.0, 0)
	await _seconds(0.7)
	_check(jazz.awake > 0.9 and _awake(welcome) == [jazz], "Al acercar el lapiz se despierta esa, y solo esa")
	await _shot("18_portada_encima")
	_line(_seen(welcome, gospel), _seen(welcome, jazz), 0.6)
	_line(Vector2(20, 100), Vector2(20, 600), 0.6)
	await _frames(2)
	_check(_painting().strokes.is_empty() and welcome.is_waiting(), "Arrastrar por la portada ni pinta ni elige")
	await _click(welcome._sound)
	_check(_audio.muted and welcome.is_waiting() and welcome._sound_name.text == "En silencio", "En la portada se puede entrar en silencio")
	await _shot("18_portada_silencio")

	_tap(_seen(welcome, jazz))
	await _frames(1)
	_check(jazz.biome.scenes.has(_audio.active_scene) and _audio.scene_requests == 1 and _painting().background.biome == jazz.biome,
			"Tocar una criatura trae su bioma en el acto")
	_check(not _audio.playing and _audio.added == 0, "  pero la musica espera")
	await _seconds(0.7)
	await _shot("19_mancha")
	await _seconds(0.45)
	var bar: Toolbar = _canvas.get_node("%Toolbar")
	_check(bar.visible and welcome.visible and not _strip().visible and bar._creature.fade == 0.0,
			"La barra aparece con la tira plegada, mientras la criatura vuela")
	await _shot("20_vuelo")
	await _seconds(0.9)
	_check(not welcome.visible and bar._creature.fade == 1.0 and bar._creature.biome == jazz.biome, "  hasta ocupar su sitio en el boton")
	_check(welcome.mouse_filter == Control.MOUSE_FILTER_IGNORE, "  y la portada ya no estorba")
	_check(not _audio.playing and _ui("PlayButton").icon_kind == IconButton.Icon.PLAY, "  y en silencio: el boton ofrece Play")
	_check(_ui("SoundButton").icon_kind == IconButton.Icon.MUTED and _ui("SoundButton").button_pressed and _audio.muted, "  La barra recuerda que se ha entrado sin sonido")
	await _click(_ui("SoundButton"))
	_check(not _audio.muted and not _audio.playing and _ui("SoundButton").icon_kind == IconButton.Icon.SOUND and not _ui("SoundButton").button_pressed, "  y lo devuelve sin poner nada en marcha")
	_check_centred(bar)
	await _shot("22_lienzo_libre")
	_line(Vector2(150, 90), Vector2(900, 130), 0.6)
	_check(_audio.playing and _audio.added == 1 and _painting().strokes[0]._flame == Palette.JAZZ[0], "El primer trazo pone en marcha la musica, con los colores del bioma")

	var heard := _audio.active_scene

	# Volver a la portada, con la goma en la mano, un trazo, paisaje y un instrumento callado.
	var painting := _painting()
	_canvas._set_land(true)
	_line(Vector2(200, 560), Vector2(900, 560), 0.6)
	_balance()._set_level(0, 0.0)
	_canvas._set_mode(Toolbar.Mode.ERASE)
	var seed_before: int = _canvas.tape.seed_value
	_back_to_cover()
	await _seconds(0.6)
	_check(welcome.is_waiting() and not bar.visible and painting.strokes.size() == 1 and painting.landscape.shapes.size() == 1 and _audio.playing,
			"Se puede volver a la portada: hasta que se elija, el dibujo y la musica siguen")
	var requests := _audio.scene_requests
	_audio.section = 1
	_tap(_seen(welcome, jazz))
	_check(painting.is_blank() and _audio.layers.is_empty() and not _audio.playing and _canvas._waiting, "Tocar una criatura, aunque sea la misma, abre un lienzo en blanco y en silencio")
	_check(_audio.scene_requests == requests + 1 and jazz.biome.scenes.has(_audio.active_scene) and _audio.active_scene != heard, "  con otra de sus progresiones")
	heard = _audio.active_scene # La última de Jazz, para otro día
	_check(_canvas.tape.is_empty() and painting.history.is_empty() and _canvas.tape.seed_value != seed_before and _audio.variation_seed == _canvas.tape.seed_value,
			"  sin nada que deshacer ni que volver a ver, y con otra semilla")
	_check(_balance().levels.count(1.0) == 5 and _audio.instrument_levels[0] == 1.0, "  con los cinco instrumentos en su nivel")
	_check(_canvas._mode == Toolbar.Mode.PAINT and not _canvas._on_land, "  y con el pincel en la mano")
	await _seconds(2.0)
	_check(not welcome.visible and bar.visible and painting.is_blank() and _count_strokes() == 0, "  Del anterior no queda ni rastro")
	_canvas.undo()
	_check(painting.is_blank(), "  y Deshacer no lo devuelve")
	_line(Vector2(150, 90), Vector2(900, 130), 0.6)
	_check(_audio.playing and painting.strokes.size() == 1, "  El primer trazo pone en marcha la musica")
	var opener: Tape.Take = _canvas.tape.first_take()
	_check(opener != null and opener.kind == Tape.Kind.STROKE and _canvas.tape.reel({}).opening.scene == _audio.active_scene, "  y con el empieza su cinta, en su escena")

	_back_to_cover()
	await _seconds(0.6)
	var folk: Welcome.Actor = welcome._actors[3]
	_tap(_seen(welcome, folk))
	await _seconds(2.0)
	_check(folk.biome.scenes.has(_audio.active_scene) and not _audio.playing and painting.is_blank(), "Otra criatura, lo mismo con su bioma")
	_check(not painting.background.is_night() and painting.background.paper == folk.biome.paper, "  de la noche al papel")
	_audio.beat = 8.0
	await _seconds(0.2)
	_check(_audio.errors == 0, "Ninguna orden invalida al puente desde la bienvenida")
	_canvas.free()

	# Otros días: la misma carpeta, y la memoria de lo último que sonó.
	var firsts := {}
	for day in 24:
		var bridge := FakeAudioBridge.new()
		var biomes := SceneLibrary.load_all(bridge, folder)
		bridge.free()
		SceneLibrary.recall(biomes, _memory())
		var first := SceneLibrary.choices(biomes)[5].next_scene()
		firsts[first] = true
	_check(not firsts.has(heard) and firsts.size() == 3, "Otro dia, Jazz empieza por una cualquiera menos la ultima que sonó")
	_remove_scenes_folder()

	await _open_app(_folder().path_join("no_existe"), true)
	welcome = _ui("Welcome")
	_check(welcome._actors.size() == 1 and welcome._actors[0].biome.title == "Brasas", "Sin escenas importadas da la bienvenida Brasas")
	_tap(_seen(welcome, welcome._actors[0]))
	await _seconds(2.0)
	_check(not _audio.playing and _audio.active_scene == 0 and not welcome.visible and _strip()._cards.size() == 1
			and _painting().background.biome.title == "Brasas", "  y se entra igual")
	# Con prisa: pintar mientras la criatura vuela.
	_canvas.free()
	await _open_app(_folder().path_join("no_existe"), true)
	welcome = _ui("Welcome")
	_tap(_seen(welcome, welcome._actors[0]))
	await _seconds(0.7)
	_button(Vector2(200, 200), true)
	for x in range(200, 700, 10):
		_motion(Vector2(x, 200), 0.6)
	await _frames(2)
	_check(welcome.visible and _painting().drawing != null, "Se puede pintar desde el mismo toque")
	await _seconds(1.3)
	_check(not welcome.visible and _painting().drawing != null, "  y el trazo sigue cuando la criatura llega")
	_button(Vector2(700, 200), false)
	_canvas.free()
	_canvas = usual
	_audio = usual_audio
	root.add_child(usual)


func _back_to_cover() -> void:
	_canvas._on_cover_chosen()


## Los que aún se dibujan, también los que se están yendo.
func _count_strokes() -> int:
	return _painting().get_node("Strokes").get_child_count()


func _seen(welcome: Welcome, actor: Welcome.Actor) -> Vector2:
	return welcome.global_position + welcome._to_screen(actor.at)


func _awake(welcome: Welcome) -> Array:
	return welcome._actors.filter(func(a: Welcome.Actor) -> bool: return a.awake > 0.4)


func _check_scene_change() -> void:
	_canvas.clear()
	_audio.beat = 1.0
	_line(Vector2(100, 480), Vector2(330, 480), 0.6) # Donde estaría la tira abierta
	_check(_painting().strokes.size() == 1 and not _strip().visible, "Cerrada, la tira no estorba al lapiz")
	_canvas.clear()
	for role in 5:
		await _pick(role)
		_line(Vector2(120 + 40 * role, 60 + 55 * role), Vector2(900 + 40 * role, 90 + 55 * role), 0.6)
	await _seconds(0.3)
	var strokes: Array = _painting().strokes.duplicate()
	var layers: Array = _audio.layers.keys()
	_check(_wears(_brasas()), "Los trazos nacen con la paleta de Brasas")

	await _click(_ui("ScenesButton"))
	await _seconds(0.8)
	_check(_strip().visible and _ui("ScenesButton").button_pressed, "El boton abre la tira")
	await _shot("10_tira_abierta")
	_check(_strip()._cards.all(func(c: SceneCard) -> bool: return not c.is_active), "Brasas suena de fondo, sin tarjeta")
	var tide := _card("Neo-Soul")
	var folk := _card("Folk")
	_hover(tide)
	await _seconds(0.5)
	_check(tide._creature.awake > 0.9 and folk._creature.awake < 0.1, "Al acercar el lapiz, la criatura se despierta; las demas duermen")
	await _shot("11_lapiz_encima")
	await _click(tide)
	_audio.beat = 2.0
	await _seconds(0.3)
	_check(tide.biome.scenes.has(_audio.pending_scene) and tide.is_queued and _audio.active_scene == 0, "Tocar una tarjeta la pone en cola y lo que suena sigue")
	_check(_ui("ScenesButton").badge.a > 0.0 and _wears(_brasas()), "  el boton avisa y los colores no cambian todavia")
	_check(_painting().strokes.size() == 5, "  y no se pinta debajo")
	_audio.beat = 3.0
	await _frames(2)
	await _shot("12_en_cola")
	var progress: float = tide._progress
	_check(absf(progress - 2.0 / 3.0) < 0.01, "  con el anillo a dos tercios del camino (%.2f)" % progress)

	_audio.beat = 4.0
	await _seconds(0.35)
	var flame: Color = strokes[2]._flame
	_check(flame != Palette.box(Palette.OWN[0])[7] and flame != Palette.box(Palette.OWN[3])[7], "Al entrar, el color pasa poco a poco")
	await _seconds(1.4)
	_check(_wears(tide.biome), "  hasta la paleta de Neo-Soul, en los trazos y en los botones")
	_check(_painting().strokes == strokes and _audio.layers.keys() == layers, "  y los trazos y sus capas siguen vivos")
	_check(tide.is_active and not tide.is_queued and _ui("ScenesButton").badge.a == 0.0, "  con su tarjeta activa y sin aviso")
	await _shot("13_neo_soul")

	_line(Vector2(120, 340), Vector2(700, 340), 0.6)
	_check(_painting().strokes[-1]._flame == Palette.OWN[3][4], "Un trazo nuevo nace ya con la paleta del bioma")
	_check(not _strip().is_open and not _ui("ScenesButton").button_pressed, "  y al empezarlo la tira se pliega sola")
	await _click(_ui("ScenesButton"))
	await _seconds(0.8)
	var requests := _audio.scene_requests
	await _click(tide)
	_check(_audio.scene_requests == requests, "Tocar el que suena no hace nada si solo tiene una escena")
	await _click(folk)
	await _click(folk)
	_check(_audio.scene_requests == requests + 1, "Tocar dos veces el que esta en cola lo pide una sola")
	await _click(tide)
	_audio.beat = 8.0
	await _seconds(0.2)
	_check(tide.biome.scenes.has(_audio.active_scene) and _wears(tide.biome), "Volver a tocar el que suena retira el que esperaba")
	await _click(_ui("PlayButton"))
	await _click(_card("Techno"))
	await _frames(2)
	_check(_card("Techno").biome.scenes.has(_audio.active_scene), "En pausa entra en el acto")
	await _seconds(1.5)
	_check(_wears(_card("Techno").biome), "  con sus colores")
	await _shot("14_techno")
	await _click(_ui("PlayButton"))

	# Dos cambios seguidos: el segundo color parte de donde iba el primero.
	await _click(folk)
	_audio.beat = 12.0
	await _seconds(0.3)
	await _click(tide)
	_audio.beat = 16.0
	await _seconds(1.5)
	_check(_wears(tide.biome), "Un cambio encima de otro acaba en la ultima paleta")


## Tocar la criatura despierta: otra progresión del mismo bioma, en la siguiente frontera.
func _check_jump() -> void:
	var jazz := _card("Jazz")
	var tide := _card("Neo-Soul")
	await _click(jazz)
	_audio.beat = 20.0
	await _seconds(1.5)
	var heard := [_audio.active_scene]
	var requests := _audio.scene_requests
	await _click(jazz)
	_audio.beat = 22.0
	await _seconds(0.3)
	_check(_audio.scene_requests == requests + 1 and jazz.biome.scenes.has(_audio.pending_scene) and _audio.pending_scene != heard[0],
			"Tocar la criatura despierta pide otra progresion de su bioma")
	_check(jazz.is_active and jazz.is_queued and _audio.active_scene == heard[0], "  que espera al compas, con su anillo, mientras sigue la actual")
	await _shot("15_salto_en_cola")
	await _click(jazz)
	_check(_audio.scene_requests == requests + 1, "  y mientras espera, tocarla mas veces no cambia nada")
	var colors: Array = _painting().strokes.map(func(s: MusicalStroke) -> Color: return s._flame)
	_audio.beat = 24.0
	await _frames(2)
	_check(jazz._flash > 0.5, "Al entrar, la criatura lo celebra")
	_check(_painting().strokes.map(func(s: MusicalStroke) -> Color: return s._flame) == colors, "  y los colores no se mueven")
	await _seconds(0.3)
	_check(jazz.is_active and not jazz.is_queued and _wears(jazz.biome), "  y sigue despierta")
	heard.append(_audio.active_scene)
	await _click(jazz)
	_audio.beat = 28.0
	await _seconds(0.2)
	heard.append(_audio.active_scene)
	heard.sort()
	_check(heard == Array(jazz.biome.scenes), "En tres toques suenan sus tres progresiones")
	var last := _audio.active_scene
	await _click(tide)
	await _click(jazz)
	_audio.beat = 32.0
	await _seconds(0.2)
	_check(_audio.active_scene == last and _audio.pending_scene == -1, "Con otro bioma en cola, tocarla lo retira sin saltar")
	await _click(_ui("PlayButton"))
	await _click(jazz)
	await _seconds(0.2)
	_check(_audio.active_scene != last and jazz.biome.scenes.has(_audio.active_scene), "En pausa salta en el acto")
	await _click(_ui("PlayButton"))


func _check_scene_strip() -> void:
	var strip := _strip()
	_check(strip._panel.get_global_rect().end.y < _ui("ScenesButton").get_global_rect().position.y - 4.0
			and strip._panel.get_global_rect().position.x >= 0.0, "La tira cabe en pantalla y no tapa la barra")
	var requests := _audio.scene_requests
	strip.offset_right -= 300.0 # Como en una ventana estrecha: en esta caben todas
	strip._scroll_target = 0.0
	await _seconds(0.5)
	var from: Vector2 = _card("Jazz").get_global_rect().get_center()
	_button(from, true)
	for i in 30:
		_motion(from - Vector2(12 * i, 0), 0.6)
		await _frames(1)
	_button(from - Vector2(348, 0), false)
	await _seconds(0.5)
	_check(strip._scroll > 50.0 and absf(strip._scroll - strip._max_scroll()) < 1.0 and _audio.scene_requests == requests,
			"Arrastrar la desplaza sin elegir nada (%.0f de %.0f px)" % [strip._scroll, strip._max_scroll()])
	_check(_card("Soul").get_global_rect().end.x < strip._panel.get_global_rect().end.x, "  hasta la ultima tarjeta, sin pasarse")
	strip.offset_right += 300.0
	await _seconds(0.5)
	var soul := _card("Soul")
	await _click(soul)
	_check(soul.biome.scenes.has(_audio.pending_scene), "Un genero con flor se elige igual")
	_audio.beat = 36.0
	await _seconds(1.6)
	_check(_wears(soul.biome), "  y trae su propia paleta")
	await _shot("15_flores")

	# Una pasada con el lápiz apoyado desde el lienzo pinta, no despierta tarjetas.
	_button(Vector2(500, 200), true)
	for i in 20:
		_motion(Vector2(500, 200 + 15 * i), 0.6)
	await _frames(2)
	_check(strip._hovered == null and _painting().drawing != null, "Un trazo que cruza la tira sigue pintando")
	_button(Vector2(500, 500), false)
	await _seconds(1.0)
	_check(not strip.visible, "  y la tira ya no esta")

	await _click(_ui("ScenesButton"))
	await _seconds(0.8)
	_check(strip.visible, "El boton la abre")
	await _click(_ui("ScenesButton"))
	await _seconds(1.0)
	_check(not strip.visible, "  y la cierra")
	await _click(_ui("ScenesButton"))
	await _seconds(0.8)
	var shown: Rect2 = soul.get_global_rect()
	_check(strip._panel.get_global_rect().encloses(shown), "Al reabrirla, la escena activa esta a la vista")
	var start := Time.get_ticks_usec()
	for i in 50:
		strip.update(0.016, 1.0, true, soul.biome.scenes[0], -1)
	print("       tira abierta: %.2f ms de CPU por fotograma" % ((Time.get_ticks_usec() - start) / 50000.0))
	await _click(_ui("ScenesButton"))
	_audio.playing = true
	_canvas.clear()
	await _seconds(0.8)


# --- Fondos y actividad ------------------------------------------------------------


## La pieza pasa a otra sección: cambia la luz del sitio y la criatura salta. Nada más.
func _check_sections() -> void:
	var background: CanvasBackground = _painting().background
	var bar: Toolbar = _canvas.get_node("%Toolbar")
	var bridge := FakeAudioBridge.new()
	var text := "chroma-scene 1\nname x\nmode CMajor\nbpm 90\nchord 4 0 0 0 4 7\nsection B\nchord 4 5 5 5 9 0\nchord 4 0 0 0 4 7"
	_check(bridge.load_scene(text).form == PackedInt32Array([0, 0, 1, 1]) and bridge.load_scene(text + "\nform A B").form == PackedInt32Array([0, 1]),
			"El puente falso entiende las secciones")
	bridge.free()
	_canvas.clear()
	_audio.beat = 1.0
	_line(Vector2(200, 200), Vector2(800, 220), 0.6)
	await _seconds(2.5) # Que se calme el último salto
	var stroke: MusicalStroke = _painting().strokes[0]
	var before := [_canvas._scene, _audio.scene_requests, _audio.added, _audio.removed, _audio.touched, stroke._flame, stroke._pigment,
			background.biome, background.paper]
	_check(background.hour == 0.0 and bar._creature._flash < 0.05, "En la A, la luz de siempre")
	_audio.section = 1
	await _frames(2)
	_check(bar._creature._flash > 0.7, "Al entrar la B, la criatura da un saltito")
	_check(not _strip().visible and _strip()._cards.all(func(c: SceneCard) -> bool: return absf(c._speed) < 1.0), "  y no guarda otro para cuando se abra la tira")
	await _seconds(0.5)
	_check(background.hour > 0.2 and background.hour < 0.8, "  y la luz cambia poco a poco (%.2f)" % background.hour)
	await _seconds(1.8)
	_check(background.hour == 1.0 and bar._creature._flash < 0.2, "  hasta otra hora del mismo sitio, con un solo salto")
	var after := [_canvas._scene, _audio.scene_requests, _audio.added, _audio.removed, _audio.touched, stroke._flame, stroke._pigment,
			background.biome, background.paper]
	_check(after == before, "  sin tocar la musica, los trazos ni el fondo elegido")
	_audio.section = 0
	await _seconds(2.0)
	_check(background.hour == 0.0, "Con la A vuelve la luz de siempre")
	_audio.section = 1
	await _seconds(2.0)
	await _click(_ui("ScenesButton"))
	await _seconds(0.8)
	await _click(_card("Techno") if not _card("Techno").biome.scenes.has(_canvas._scene) else _card("Folk"))
	_audio.beat = 4.0
	await _seconds(2.5)
	_check(_canvas._section == 0 and background.hour == 0.0, "Otra escena empieza por la A, con su luz")
	if _strip().is_open:
		await _click(_ui("ScenesButton"))
	_canvas.clear()
	await _seconds(0.8)


## De noche, el papel tapado no se pinta, y no se nota: la misma imagen, byte a byte, que pintándolo todo, también en cada momento
## del cambio entre papel y noche. Con una obra que tiene de todo: copias, matices, arcos, soplo, gotas, paisaje, goma y empuje.
func _check_covered_paper() -> void:
	await _start_blank()
	await _paint_a_piece()
	var painting: Painting = _painting()
	var background: CanvasBackground = painting.background
	var strokes: Node2D = painting.get_node("Strokes")
	var both := CanvasBackground.LIGHT_LAYER | CanvasBackground.INK_LAYER
	var is_real := DisplayServer.get_name() != "headless"
	_canvas.get_node("UI").visible = false
	var field: ForceField = painting.field
	var look := func(covered: bool) -> PackedByteArray: # Con el lienzo parado, lo único que cambia es si se pinta la tinta
			painting._cover_ink(covered)
			await _frames(3)
			return root.get_texture().get_image().get_data()
	var names := {Papers.SHEET: "papel", Papers.HILLS: "colinas", Papers.STARS: "estrellas", Papers.EMBERS: "brasas"}
	for change: Array in [[Papers.SHEET, Papers.STARS], [Papers.STARS, Papers.HILLS], [Papers.STARS, Papers.EMBERS], [Papers.SHEET, Papers.HILLS]]:
		var wrong := PackedStringArray()
		var moments := 0
		background.show_paper(change[0], 0, Vector2.ZERO, true)
		await _seconds(0.3)
		background.show_paper(change[1], 0, Vector2(400, 300))
		_check(not background.is_covered or (Papers.at(change[0]).night and Papers.at(change[1]).night),
				"De %s a %s: la tinta esta desde el primer fotograma" % [names[change[0]], names[change[1]]])
		for wave: float in [0.0, 0.04, 0.3, 0.6, 0.97, 1.0]:
			_canvas.set_process(true)
			background.wave = wave
			await _frames(3)
			_canvas.set_process(false)
			background.wave = wave
			background._show_wave()
			field.position = Vector2(480, 520)
			field.drag = Vector2(40, -50)
			field.strength = 0.9
			painting.upload_fields()
			painting.show_sound(0.0)
			var covered := background.is_covered
			var night_whole: bool = Papers.at(change[1]).night and (wave == 1.0 or Papers.at(change[0]).night)
			if covered != night_whole or strokes.visibility_layer != (CanvasBackground.LIGHT_LAYER if covered else both):
				wrong.append("%.2f, mal decidido" % wave)
			if is_real:
				var seen: PackedByteArray = await look.call(covered)
				var whole: PackedByteArray = await look.call(false)
				if seen != whole:
					wrong.append("%.2f, otra imagen" % wave)
				if wave in [0.3, 0.6] and not covered and (await look.call(true)) == whole: # A medias asoma el papel: la prueba tiene que ver si falta
					wrong.append("%.2f, no se distingue" % wave)
				painting._cover_ink(covered)
			moments += 1
		_check(wrong.is_empty(), "  y en %d momentos del cambio, %s%s" % [moments, "la imagen es identica byte a byte" if is_real else "se decide bien que pintar", "" if wrong.is_empty() else ": " + ", ".join(wrong)])
	field.strength = 0.0
	painting.upload_fields()
	_canvas.set_process(true)
	background.show_paper(Papers.STARS, 0, Vector2.ZERO, true)
	_check(background.is_covered and strokes.visibility_layer == CanvasBackground.LIGHT_LAYER, "Sin transicion, la noche tapa el papel en el acto")
	await _shot("29_noche_sin_papel")
	background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
	_check(not background.is_covered and strokes.visibility_layer == both, "  y el papel vuelve en el acto")
	await _shot("29_papel_de_vuelta")
	_canvas.get_node("UI").visible = true
	background.show_biome(_brasas(), Vector2.ZERO, true)
	await _start_blank()


func _check_backgrounds() -> void:
	var background: CanvasBackground = _painting().background
	var biomes: Array[SceneLibrary.Biome] = []
	for genre: String in SceneLibrary.GENRES:
		biomes.append(SceneLibrary._biome_of(genre))
	biomes.append(SceneLibrary._biome_of("Reggae"))
	var papers := {}
	for biome in biomes:
		papers[biome.paper] = true
	_check(papers.size() == 9 and biomes[8].paper == Papers.PETALS, "Cada bioma tiene su fondo; los generos sin criatura, petalos")

	# Transición, y otro cambio antes de que acabe.
	background.show_biome(biomes[0], Vector2(576, 600))
	var before := background.matter()
	await _seconds(0.5)
	_check(background.wave > 0.05 and background.wave < 0.6 and background.matter() != before, "El fondo nuevo entra poco a poco (%.2f)" % background.wave)
	background.show_biome(biomes[6], Vector2(576, 600))
	background.show_biome(biomes[7], Vector2(576, 600))
	_check(background.paper == biomes[0].paper, "  si llegan otros, el que entra termina")
	await _seconds(1.2)
	_check(background.biome == biomes[7] and background.paper == biomes[7].paper, "  y le sigue el ultimo que se pidio")
	await _seconds(3.0)
	_check(background.wave == 1.0 and background.matter().is_equal_approx(biomes[7].matter), "  hasta quedarse")

	# La regla de contraste, medida en pantalla.
	if DisplayServer.get_name() != "headless":
		_canvas.get_node("UI").visible = false
		_canvas.clear()
		await _seconds(0.3)
		for i in biomes.size():
			background.show_biome(biomes[i], Vector2.ZERO, true)
			# Cambia con el tiempo: se mide en varios momentos y cuenta el peor.
			if not background.is_night():
				await _check_day_contrast(biomes[i])
				await _shot("30_fondo_%d" % i)
				await _check_other_hour(biomes[i])
				await _shot("30_fondo_%d_b" % i)
				_set_hour(0)
				continue
			var middle := Vector2(1.0, 0.0)
			var high := 0.0
			var top := 0.0
			for moment in 16: # Los ocho últimos, con la luz de la B
				_set_hour(moment / 8)
				background._clock = 20.0 + 97.0 * (moment % 8)
				await _seconds(0.08)
				var image := root.get_texture().get_image()
				if root.use_hdr_2d:
					image.convert(Image.FORMAT_RGBAH)
					image.linear_to_srgb()
				var levels: Array[float] = []
				for y in range(0, SIZE.y, 5):
					for x in range(0, SIZE.x, 5):
						levels.append(image.get_pixel(x, y).get_luminance())
				levels.sort()
				middle = Vector2(minf(middle.x, levels[levels.size() / 2]), maxf(middle.y, levels[levels.size() / 2]))
				high = maxf(high, levels[int(levels.size() * 0.99)])
				top = maxf(top, levels[-1])
			_check(middle.x > 0.008 and middle.y < 0.13 and high < 0.25 and top < 0.65,
					"%s: oscuro y sin competir (mediana %.3f a %.3f, 99 %% por debajo de %.3f, maximo %.3f)"
					% [biomes[i].title, middle.x, middle.y, high, top])
			await _shot("30_fondo_%d_b" % i)
			await _check_other_hour(biomes[i])
			await _shot("30_fondo_%d" % i)
		# Los cinco colores sobre cada fondo.
		for i in biomes.size():
			background.show_biome(biomes[i], Vector2.ZERO, true)
			for role in 5:
				_hold(role)
				_canvas._scene = 0
				var y := 90.0 + 105.0 * role
				_button(Vector2(130, y), true)
				for k in range(1, 91):
					var t := k / 90.0
					_motion(Vector2(130 + 880 * t, y + 38 * sin(t * (5.0 + role))), 0.12 + 0.8 * pow(sin(PI * t * (1.0 + 0.4 * role)), 2.0))
				_button(Vector2(1010, y), false)
				_painting().strokes[-1].set_brush(PICKS[role][0], PICKS[role][1], biomes[i].palette, biomes[i].ink)
			for id in 5:
				_audio.levels[id] = 0.12 if id != 3 or i % 2 == 0 else 0.0
			await _seconds(0.9)
			await _shot("31_trazos_%d" % i)
			_canvas.clear()
			await _seconds(0.25)
		_audio.levels.fill(0.0)
		_hold(0)
		_canvas.get_node("UI").visible = true
	background.show_biome(_brasas(), Vector2.ZERO, true)


## La luz de una sección, sin esperar a que llegue.
func _set_hour(section: int) -> void:
	_audio.section = section
	_painting().background.hour = section


## La B se nota, pero es el mismo sitio: mismo momento, con las dos luces. Deja puesta la que no estaba.
func _check_other_hour(biome: SceneLibrary.Biome) -> void:
	var means: Array[Vector3] = []
	var from: int = _audio.section
	for section: int in [from, 1 - from]:
		_set_hour(section)
		await _seconds(0.1)
		var image := _screen()
		var sum := Vector3.ZERO
		for y in range(0, SIZE.y, 9):
			for x in range(0, SIZE.x, 9):
				var c := image.get_pixel(x, y)
				sum += Vector3(c.r, c.g, c.b)
		means.append(sum / (ceili(SIZE.x / 9.0) * ceili(SIZE.y / 9.0)))
	var brightest := maxf(means[0][means[0].max_axis_index()], 0.001)
	var change := (means[1] - means[0]).abs()
	var ratio := change[change.max_axis_index()] / brightest
	_check(ratio > 0.04 and ratio < 0.30, "%s: la otra hora se nota sin ser otro sitio (%.0f %%)" % [biome.title, 100.0 * ratio])


## De día manda lo contrario: claro y sin detalles que compitan. Se mide con lo más débil que se puede pintar,
## el pigmento más claro del bioma, sobre cada punto de la hoja.
func _check_day_contrast(biome: SceneLibrary.Biome) -> void:
	await _seconds(0.1)
	var image := _screen()
	var levels: Array[float] = []
	for y in range(0, SIZE.y, 5):
		for x in range(0, SIZE.x, 5):
			levels.append(image.get_pixel(x, y).get_luminance())
	levels.sort()
	_check(levels[levels.size() / 2] > 0.55 and levels[int(levels.size() * 0.02)] > 0.22,
			"%s: claro (mediana %.2f, 98 %% por encima de %.2f)" % [biome.title, levels[levels.size() / 2], levels[int(levels.size() * 0.02)]])


## Lo que se ve en la ventana, en los colores de la pantalla.
func _screen() -> Image:
	var image := root.get_texture().get_image()
	if root.use_hdr_2d:
		image.convert(Image.FORMAT_RGBAH)
		image.linear_to_srgb()
	return image


# --- Papel ------------------------------------------------------------------------


## El fondo se elige aparte del bioma, y la piel del lienzo va con él.
func _check_paper_choice() -> void:
	var background: CanvasBackground = _painting().background
	var picker: Control = _canvas.get_node("%PaperPicker")
	_canvas.clear()
	await _pick(1)
	_line(Vector2(200, 200), Vector2(800, 220), 0.6)
	_check(background.is_night() and background.night_sheet.visible and not background._day.visible, "Brasas es de noche: el papel ni se dibuja")
	var requests := _audio.scene_requests
	var sent := [_audio.added, _audio.removed, _audio.playing]
	await _click(_ui("PaperButton"))
	await _seconds(0.5)
	_check(picker.is_open and _ui("PaperButton").button_pressed and not picker.get_node("%Card").visible, "El boton Fondo abre las miniaturas")
	var offered: Array = picker._buttons.keys().filter(func(id: int) -> bool: return picker._buttons[id].visible)
	_check(offered.size() == 10, "  cinco de dia y cinco de noche")
	await _shot("50_selector")
	await _click(picker._buttons[Papers.SHEET])
	await _seconds(0.9)
	_check(background.wave > 0.2 and background.wave < 0.9 and background._day.visible and background.night_sheet.visible,
			"De la noche al papel se pasa con una ola (%.2f)" % background.wave)
	await _shot("51_ola")
	await _seconds(1.4)
	_check(not background.is_night() and background._day.visible and not background.night_sheet.visible, "  y al acabar, la hoja de noche no cuesta nada")
	_check(is_equal_approx(_canvas.get_node("%Toolbar")._night, 0.0) and _wears(_brasas()), "  la barra es de papel y los botones llevan pigmento")
	_check(picker.get_node("%Card").visible and picker.is_open, "Con Papel sale la carta de color")
	await _seconds(0.3)
	await _shot("52_carta")
	await _click(picker._tints[8])
	await _seconds(2.0)
	_check(background.tint == 8 and background.paper == Papers.SHEET, "  y tocar una muestra tiñe la hoja")
	await _shot("53_lavanda")
	_check(_audio.scene_requests == requests and [_audio.added, _audio.removed, _audio.playing] == sent and background.biome == _brasas(),
			"Cambiar de fondo no toca la musica ni el bioma")
	_line(Vector2(200, 300), Vector2(800, 320), 0.6)
	_check(not picker.is_open and _painting().strokes.size() == 2, "Al pintar se pliega")
	var skins := []
	for id: int in Papers.count():
		_canvas._change_paper(id, 0, Vector2.ZERO)
		background.wave = 1.0
		background.update(0.0, 0.0)
		skins.append(background.is_night())
	_check(skins == [false, false, false, false, false, true, true, true, true, true, true], "Todos los fondos se pueden poner con cualquier bioma")
	background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)


## Presión y estabilidad del trazo en papel.
func _check_ink() -> void:
	_canvas.clear()
	var paper: CanvasBackground = _painting().background
	paper.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
	var thin := []
	var wide := []
	var faint := []
	for role in 5:
		await _pick(role)
		_button(Vector2(100, 80 + 100 * role), true)
		for i in range(1, 101):
			_motion(Vector2(100 + 9.5 * i, 80 + 100 * role), 0.03 if i < 50 else 0.95)
		_button(Vector2(1050, 80 + 100 * role), false)
		var stroke: MusicalStroke = _painting().strokes[-1]
		var third := int(stroke.points.size() * 0.3)
		thin.append(stroke.half_width_at(third, true))
		faint.append(stroke._loads[third])
		wide.append(stroke.half_width_at(int(stroke.points.size() * 0.75), true))
	_check(thin.min() > 0.9 and thin.max() < 5.0 and faint.min() > 0.2, "El roce mas leve ya deja una linea fina y visible (%.1f px, carga %.2f)" % [thin.min(), faint.min()])
	_check(range(5).all(func(i: int) -> bool: return wide[i] > 4.0 * thin[i]), "  y apretando se ensancha, cada material a su manera %s" % [wide.map(func(w: float) -> int: return roundi(w))])
	# Lineal: a pasos iguales de presión, pasos iguales de ancho, de día y de noche.
	_canvas.clear()
	await _pick(1)
	var widths := [[], []]
	for step in 5:
		_line(Vector2(100, 80 + 110 * step), Vector2(700, 80 + 110 * step), 0.1 + 0.18 * step)
		var stroke: MusicalStroke = _painting().strokes[-1]
		for skin in 2:
			var sum := 0.0
			for i in range(15, stroke.points.size() - 15):
				sum += stroke.half_width_at(i, skin == 1)
			widths[skin].append(sum / (stroke.points.size() - 30))
	for skin in 2:
		var w: Array = widths[skin]
		var mean: float = (w[4] - w[0]) / 4.0
		_check(range(1, 5).all(func(i: int) -> bool: return absf(w[i] - w[i - 1] - mean) < 0.2 * mean) and w[4] > 5.0 * w[0],
				"El ancho crece en linea recta con la presion (%s): %s" % [["noche", "papel"][skin], w.map(func(x: float) -> int: return roundi(2.0 * x))])
	_canvas.clear()
	for role in 5:
		await _pick(role)
		_line(Vector2(100, 80 + 100 * role), Vector2(1050, 80 + 100 * role), 0.03, 100)
	if DisplayServer.get_name() == "headless":
		return
	# Sin nada que lo mueva, el trazo no cambia ni un píxel con el tiempo.
	_canvas.get_node("UI").visible = false
	_audio.beat = 1.0
	for stroke: MusicalStroke in _painting().strokes:
		stroke.update_sound(60.0)
	await _seconds(6.0) # Lo que tarda en secar
	var before := _screen()
	await _seconds(1.0)
	var changed := _difference(before, _screen())
	_check(changed < 0.001, "El grano esta pegado al trazo: ya seco, un segundo despues es la misma imagen (%.4f)" % changed)
	# La línea leve se ve entera, sin huecos: la media de tinta en cada tramo de 12 px.
	var sheet := before.get_pixel(100, 600)
	var gaps := 0
	for role in 5:
		for x in range(160, 520, 12):
			var ink := 0.0
			for dx in 12:
				for dy in range(-6, 7):
					var pixel := before.get_pixel(x + dx, 80 + 100 * role + dy)
					ink = maxf(ink, absf(pixel.r - sheet.r) + absf(pixel.g - sheet.g) + absf(pixel.b - sheet.b))
			gaps += int(ink < 0.12)
	_check(gaps == 0, "  y ni la linea mas leve tiene cortes (%d)" % gaps)
	await _shot("54_materiales")
	_canvas.get_node("UI").visible = true


## La mayor diferencia media entre dos imágenes, por celdas de 32 px.
func _difference(a: Image, b: Image) -> float:
	var worst := 0.0
	for top in range(0, SIZE.y - 32, 32):
		for left in range(0, SIZE.x - 32, 32):
			var sum := 0.0
			for y in range(top, top + 32, 4):
				for x in range(left, left + 32, 4):
					sum += absf(a.get_pixel(x, y).get_luminance() - b.get_pixel(x, y).get_luminance())
			worst = maxf(worst, sum / 64.0)
	return worst


## Zigzags y rizos muy cerrados: ningún triángulo del revés, que pintaría dos veces, y ningún hueco dentro.
func _check_tight_turns() -> void:
	_canvas.clear()
	_hold(1)
	var shapes := {"zigzag": func(t: float) -> Vector2:
			var turn := t * 8.0
			var x := fposmod(turn, 1.0)
			return Vector2(300 + 260 * (x if int(turn) % 2 == 0 else 1.0 - x), 120 + 200 * t),
			"rizo": func(t: float) -> Vector2: return Vector2(700 + 140 * t, 250) + 26.0 * Vector2.from_angle(t * 30.0),
			"vuelta": func(t: float) -> Vector2: return Vector2(300 + 300 * (1.0 - absf(1.0 - 2.0 * t)), 450)}
	var flipped := 0
	var holes := 0
	for title: String in shapes:
		var path := _sampled(shapes[title])
		_button(path[0], true)
		for point in path:
			_motion(point, 0.85)
		_button(path[-1], false)
		var stroke: MusicalStroke = _painting().strokes[-1]
		var corners := PackedVector2Array()
		for vertex in stroke._ink_indices:
			corners.append(stroke._ink_edge(vertex >> 1, vertex & 1))
		var quads: Array[PackedVector2Array] = []
		for i in range(0, corners.size(), 3):
			flipped += int((corners[i + 1] - corners[i]).cross(corners[i + 2] - corners[i]) < -0.5)
			quads.append(corners.slice(i, i + 3))
		# Alrededor del eje, a menos de medio ancho, todo punto tiene que caer en algún triángulo.
		for i in range(8, stroke.points.size() - 12):
			for a in 8:
				var point := stroke.points[i] + Vector2.from_angle(a * TAU / 8.0 + 0.2) * 0.5 * stroke.half_width_at(i, true)
				if not quads.any(func(q: PackedVector2Array) -> bool: return Geometry2D.point_is_inside_triangle(point, q[0], q[1], q[2])):
					holes += 1
	_check(flipped == 0, "En los giros cerrados la cinta no se pliega (%d triangulos del reves)" % flipped)
	_check(holes == 0, "  ni deja huecos dentro (%d)" % holes)
	if DisplayServer.get_name() != "headless":
		await _check_seam()
	_hold(0)


## La cinta de luz, en los mismos giros. Como la luz se suma, donde se pisan dos secciones sale una rayita clara de lado a
## lado: ni un triángulo del revés y, con ventana, ni una rayita en los píxeles, tampoco al empujar.
func _check_light_turns() -> void:
	_canvas.clear()
	_hold(1)
	var shapes := {"zigzag": func(t: float) -> Vector2:
			var turn := t * 8.0
			var x := fposmod(turn, 1.0)
			return Vector2(300 + 260 * (x if int(turn) % 2 == 0 else 1.0 - x), 120 + 200 * t),
			"rizo": func(t: float) -> Vector2: return Vector2(700 + 140 * t, 250) + 26.0 * Vector2.from_angle(t * 30.0),
			"onda": func(t: float) -> Vector2: return Vector2(200 + 500 * t, 500 + 38 * sin(14 * t)),
			"vuelta": func(t: float) -> Vector2: return Vector2(300 + 300 * (1.0 - absf(1.0 - 2.0 * t)), 450)}
	var flipped := 0
	var folded := 0 # Los que habría si las secciones no se apartasen: que la prueba pruebe algo
	var leftovers := false
	for title: String in shapes:
		var path := _sampled(shapes[title])
		_button(path[0], true)
		for point in path:
			_motion(point, 0.85)
		_button(path[-1], false)
		var stroke: MusicalStroke = _painting().strokes[-1]
		var edges := PackedVector2Array()
		var whole := PackedVector2Array()
		for i in stroke.points.size():
			edges.append_array(stroke._light_edges(i))
			for vertex: int in [2 * i, 2 * i + 1]:
				var side := stroke._vertices[vertex] - stroke.points[i]
				whole.append(stroke.points[i] + side * MusicalStroke.LIGHT_REACH * pow(1.0 + pow(1.1 * side.length() * stroke._custom[4 * vertex + 2], 4.0), -0.25))
		flipped += _flipped(stroke._indices, edges)
		folded += _flipped(stroke._indices, whole)
		# Lo que se construye a trozos, mientras se dibuja, es igual que hecho de una vez.
		var indices := stroke._indices.duplicate()
		var beside := stroke._beside.duplicate()
		stroke._reshape()
		leftovers = leftovers or indices != stroke._indices or beside != stroke._beside
	_check(flipped == 0 and folded > 20, "De noche, la cinta tampoco se pliega en los giros cerrados (%d triangulos del reves; sin apartarse, %d)" % [flipped, folded])
	_check(not leftovers, "  y dibujada a trozos es la misma que hecha de una vez")
	if DisplayServer.get_name() != "headless":
		await _check_light_lines()
	_hold(0)
	_canvas.clear()


func _flipped(indices: PackedInt32Array, corners: PackedVector2Array) -> int:
	var count := 0
	for i in range(0, indices.size(), 3):
		var from := corners[indices[i]]
		count += int((corners[indices[i + 1]] - from).cross(corners[indices[i + 2]] - from) < -0.01)
	return count


## Recorre el nervio de una U y de una onda, quietas y empujadas, en busca de píxeles sueltos más claros que los de al lado.
func _check_light_lines() -> void:
	_canvas.clear()
	_canvas.get_node("UI").visible = false
	var background: CanvasBackground = _painting().background
	background.show_biome(_brasas(), Vector2.ZERO, true)
	background._night.visible = false
	background.environment.glow_enabled = false
	var gain: Variant = _painting().stroke_material.get_shader_parameter("hdr_gain")
	seed(14) # El mismo grano siempre
	for curve: Callable in [
			func(t: float) -> Vector2: return Vector2(260 + 50 * cos(PI * clampf(3.0 * t - 1.0, 0.0, 1.0)), 380 - 50 * sin(PI * clampf(3.0 * t - 1.0, 0.0, 1.0))
					+ 480 * maxf(absf(t - 0.5) - 1.0 / 6.0, 0.0)),
			func(t: float) -> Vector2: return Vector2(500 + 500 * t, 320 + 38 * sin(16 * t))]:
		var path := _sampled(curve)
		_button(path[0], true)
		for point in path:
			_motion(point, 0.8)
		_button(path[-1], false)
	await _seconds(0.3)
	_canvas.set_process(false)
	_painting().stroke_material.set_shader_parameter("hdr_gain", 0.4) # Sin saturar
	var field: ForceField = _painting().field
	for push: Array in [["quieta", 0.0, Vector2.ZERO], ["empujada", 1.0, Vector2(20, 85)], ["empujada hacia dentro", 1.0, Vector2(-15, -80)]]:
		var lines := 0
		var worst := 0.0
		for stroke: MusicalStroke in _painting().strokes:
			field.position = stroke.center()
			field.strength = push[1]
			field.drag = push[2]
			_painting().upload_fields()
			await _frames(4)
			var image := _screen()
			var levels := PackedFloat32Array()
			for i in range(12, stroke.points.size() - 12):
				var from := _pushed(field, stroke.points[i])
				var to := _pushed(field, stroke.points[i + 1])
				for step in 16:
					levels.append(image.get_pixelv(Vector2i(from.lerp(to, step / 16.0).floor())).get_luminance())
			for i in range(6, levels.size() - 6): # El nervio serpentea, pero no en 3 px
				var jump := levels[i] / maxf(maxf(levels[i - 6], levels[i + 6]), 0.02)
				worst = maxf(worst, jump)
				lines += int(jump > 1.4 and levels[i] > levels[i - 1])
		_check(lines == 0, "  ni se ve una rayita que la cruce, %s (%d; como mucho, %.2f veces lo de al lado)" % [push[0], lines, worst])
		await _shot("55_giros_noche_%s" % push[0].replace(" ", "_"))
	field.strength = 0.0
	field.drag = Vector2.ZERO
	_painting().stroke_material.set_shader_parameter("hdr_gain", gain)
	background._night.visible = true
	background.environment.glow_enabled = true
	_canvas.set_process(true)
	_canvas.get_node("UI").visible = true


## Los dos brazos de una vuelta cerrada se encuentran en medio: ahí no puede verse una rayita, ni oscura ni clara.
func _check_seam() -> void:
	_canvas.clear()
	_painting().background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
	_canvas.get_node("UI").visible = false
	var path := _sampled(func(t: float) -> Vector2:
			return Vector2(500 + 260 * (1.0 - absf(1.0 - 2.0 * t)), 300 + 24 * smoothstep(0.45, 0.55, t)))
	_button(path[0], true)
	for point in path:
		_motion(point, 0.42)
	_button(path[-1], false)
	await _seconds(2.0)
	var image := _screen()
	var level := func(x: int, y: int) -> float:
		var sum := 0.0
		for dx in range(-3, 4):
			for dy in range(-1, 2):
				sum += image.get_pixel(x + dx, y + dy).get_luminance() / 21.0
		return sum
	var worst := 0.0
	for x in range(730, 744, 2): # Junto al pivote: más atrás ya son dos pasadas, que sí se suman
		worst = maxf(worst, absf(level.call(x, 312) / (0.5 * (level.call(x, 302) + level.call(x, 322))) - 1.0))
	_check(level.call(735, 302) < 0.75 * level.call(900, 302) and worst < 0.25, "  ni se ve una rayita donde se juntan los dos brazos (%.0f %%)" % (100.0 * worst))
	_canvas.get_node("UI").visible = true


## Con la música sonando y callando, la tinta en papel cambia despacio y nunca palidece.
func _check_calm_ink() -> void:
	_canvas.clear()
	_audio.levels.fill(0.0)
	await _pick(3)
	_line(Vector2(150, 200), Vector2(900, 200), 0.6)
	await _seconds(2.0)
	var stroke: MusicalStroke = _painting().strokes[0]
	var fastest := 0.0
	var last := stroke._calm
	var span := Vector2(1.0, 0.0)
	for i in 80:
		_audio.levels[stroke.layer_id] = 0.05 if int(i / 6.0) % 2 == 0 else 0.0 # Notas picadas
		var from := Time.get_ticks_usec()
		await _seconds(0.02)
		var passed := (Time.get_ticks_usec() - from) / 1e6
		fastest = maxf(fastest, absf(stroke._calm - last) / maxf(passed, 0.016))
		last = stroke._calm
		span = Vector2(minf(span.x, last), maxf(span.y, last))
	_check(fastest < 4.5, "En papel, la actividad no da saltos entre notas (%.1f por segundo como mucho)" % fastest)
	_audio.levels.fill(0.0)
	_check(is_equal_approx(stroke._brightness, 1.0), "  y la tinta conserva toda su carga aunque su capa calle")
	_canvas.clear()
	_painting().background.show_biome(_brasas(), Vector2.ZERO, true)
	await _seconds(0.5)


# --- Paisaje mudo --------------------------------------------------------------------


## Todo lo que el puente ha recibido hasta ahora.
func _calls() -> Array:
	return [_audio.added, _audio.removed, _audio.touched, _audio.layers.size(), _audio.scene_requests, _audio.playing, _audio.errors]


## Con ventana: una forma nueva queda encima de las anteriores desde el primer momento, no cuando algo la repinte.
func _check_land_order() -> void:
	await _start_blank()
	_canvas._change_paper(Papers.SHEET, 0, Vector2.ZERO)
	await _seconds(2.2)
	var land: CanvasBackground.Landscape = _painting().landscape
	var wrong := 0
	for i in 8: # Cada una, dentro de la anterior
		var box := Rect2(200, 60, 700, 480).grow(-24.0 * i)
		_painting().begin_shape(LandShape.Tool.FIGURE, [3, 13, 1][i % 3], Brushes.Nib.NORMAL, 1, box.position, 0.5, 0.3)
		for corner: Vector2 in [Vector2(1, 0), Vector2(1, 1), Vector2(0, 1), Vector2.ZERO]:
			var from := land.sketch.points[-1]
			for k in 20:
				_painting().extend_to(from.lerp(box.position + corner * box.size, (k + 1) / 20.0), 0.5)
		_painting().finish_drawing()
		await _frames(6)
		await RenderingServer.frame_post_draw
		var seen: PackedByteArray = land.texture(true).get_image().get_data()
		if land.is_live():
			_check(false, "La forma %d ya esta en el paisaje" % (i + 1))
		land._repaint_in = 0
		await _frames(6)
		await RenderingServer.frame_post_draw
		wrong += int(land.texture(true).get_image().get_data() != seen)
	_check(wrong == 0, "Cada forma nueva se pinta encima de las que ya habia (%d mal)" % wrong)
	await _start_blank()


## Una forma a golpe de obra. Sin `sorted`, encima de todo, como en las de antes.
func _shape(tool: LandShape.Tool, from: Vector2, to: Vector2, sorted: bool, finish := true) -> void:
	_painting().begin_shape(tool, LandShape.NATURAL_COLOR[tool], Brushes.Nib.NORMAL, 1, from, 0.6, 0.3, 0.5 * _painting().canvas, sorted)
	for i in range(1, 41):
		_painting().extend_to(from.lerp(to, i / 40.0) + Vector2(0, 30 * sin(i * 0.15)), 0.6)
	if finish:
		_painting().finish_drawing()


func _land_tools(painting := _painting()) -> Array:
	return painting.landscape.shapes.map(func(shape: LandShape) -> int: return shape.tool)


## Se pinte cuando se pinte, el cielo queda detrás de todo y las colinas, detrás de lo demás.
func _check_land_depths() -> void:
	const T := LandShape.Tool
	await _start_blank()
	_canvas._set_land(true)
	for tool: int in [T.FIGURE, T.GRAPHITE, T.HILL, T.GRASS, T.SKY, T.BLOT, T.HILL, T.SKY]:
		_canvas._tool = tool
		var i := _painting().landscape.shapes.size()
		_line(Vector2(120, 250 + 20 * i), Vector2(1000, 330 + 20 * i), 0.6)
	var land: CanvasBackground.Landscape = _painting().landscape
	_check(_land_tools() == [T.SKY, T.SKY, T.HILL, T.HILL, T.FIGURE, T.GRAPHITE, T.GRASS, T.BLOT], "El cielo va detras, delante las colinas y despues lo demas, por orden de creacion (%s)" % [_land_tools()])
	_check(land.shapes[0].points[0].y < land.shapes[1].points[0].y and land.shapes[2].points[0].y < land.shapes[3].points[0].y, "  tambien entre dos cielos o dos colinas")
	var order := land.shapes.duplicate()
	_check(_canvas.tape.takes.all(func(take: Tape.Take) -> bool: return take.kind != Tape.Kind.SHAPE or take.settings.get("sorted", false)), "  y cada toma lo dice")
	_button(Vector2(300, 300), true) # Otra colina, que se deja a medias
	_canvas._tool = T.HILL
	_canvas.undo()
	_button(Vector2(300, 300), false)
	_check(land.shapes == order and land.sketch == null, "Dejar una a medias no mueve a las demas")
	await _down_and_up("Paisaje ordenado")
	_check(land.shapes == order, "  cada una en su sitio")
	await _click(_ui("EraseButton"))
	_tap(Vector2(560, 540)) # Solo hay colinas
	var left := land.shapes.duplicate()
	_canvas.undo()
	_check(left.size() == 7 and land.shapes == order, "La goma se lleva una de en medio, y Deshacer la devuelve ahi")
	await _click(_ui("EraseButton"))
	var made := _look_of(_painting(), false)
	_check(_same_look(made, _replay(_canvas.tape.reel({0: 64.0}))[-1]), "Volver a verla da el mismo orden")
	await _check_land_saved("  y al abrirla")
	await _start_blank()


## Guardada y abierta: el mismo orden, en el lienzo y al repetir su cinta.
func _check_land_saved(label: String) -> void:
	var made := _final_look()
	_keeper().folder = _works()
	_keeper().turn_over()
	_keeper()._kept = -1 # Ya estaba pintada
	_keeper().flush(true)
	var path := _works().path_join(_files()[0])
	_canvas.wipe()
	var opened: bool = _canvas.open_work(path) and _same_look(made, _final_look())
	var replayed: Array = _replay(_canvas.tape.reel({0: 64.0}))[-1]
	replayed[1] = 0
	_check(opened and _same_look(made, replayed) and (WorkFile.read(path) as WorkFile).head.format == 2, label + ", tambien repetida, sin cambiar de formato")
	_keeper().folder = ""
	_remove_works()


## Una obra de antes conserva su orden, y lo que se pinte ahora encima se coloca sin moverla.
func _check_old_land() -> void:
	const T := LandShape.Tool
	await _start_blank()
	for tool: int in [T.HILL, T.FIGURE, T.SKY, T.HILL]:
		_shape(tool, Vector2(150, 300), Vector2(1000, 320), false)
	var land: CanvasBackground.Landscape = _painting().landscape
	var old := land.shapes.duplicate()
	_check(_land_tools() == [T.HILL, T.FIGURE, T.SKY, T.HILL], "Sin la marca, cada forma va encima de las anteriores")
	_check(not _canvas.tape.takes.any(func(take: Tape.Take) -> bool: return take.settings.has("sorted")), "  y la toma es la de siempre")
	await _check_land_saved("  y se guarda y se abre asi")
	old = land.shapes.duplicate()
	_canvas._set_land(true)
	for tool: int in [T.SKY, T.HILL, T.BLOT]:
		_canvas._tool = tool
		_line(Vector2(200, 400), Vector2(900, 420), 0.6)
	_check(_land_tools() == [T.SKY, T.HILL, T.HILL, T.FIGURE, T.SKY, T.HILL, T.BLOT], "Lo nuevo se coloca detras o delante (%s)" % [_land_tools()])
	_check(land.shapes.filter(func(shape: LandShape) -> bool: return shape in old) == old, "  sin mover lo que ya habia")
	await _check_land_saved("  y se guarda y se abre asi")
	_canvas._tool = T.BLOT
	await _start_blank()


## Con ventana: una colina se ve en su sitio desde que se empieza, y al soltarla no cambia nada.
func _check_land_sketch() -> void:
	for paper: int in [Papers.SHEET, Papers.STARS]:
		var title := "noche" if Papers.at(paper).night else "papel"
		await _start_blank()
		_painting().background.show_paper(paper, 0, Vector2.ZERO, true)
		var land: CanvasBackground.Landscape = _painting().landscape
		var corners: Array[Vector2] = [Vector2(400, 250), Vector2(700, 250), Vector2(700, 550), Vector2(400, 550), Vector2(400, 250)]
		_painting().begin_shape(LandShape.Tool.FIGURE, 3, Brushes.Nib.NORMAL, 1, corners[0], 0.5, 0.3, 0.5 * _painting().canvas, true)
		for i in 4:
			for k in 20:
				_painting().extend_to(corners[i].lerp(corners[i + 1], (k + 1) / 20.0), 0.5)
		_painting().finish_drawing()
		await _frames(6)
		await RenderingServer.frame_post_draw
		var alone := land.texture(true).get_image()
		_shape(LandShape.Tool.HILL, Vector2(100, 350), Vector2(1050, 380), true, false)
		_check(land._is_among() and land.sketch != null, "La colina en curso va detras de la silueta (%s)" % title)
		await _frames(6)
		await RenderingServer.frame_post_draw
		var during := land.texture(true).get_image()
		await _shot("63_colina_en_curso_" + title)
		var through := _land_gap(alone, during, Rect2i(430, 280, 240, 240)).x # La silueta es aguada: algo se transparenta
		_check(through > 0.0 and through < 0.1 and during.get_pixel(200, 560).a > 0.5 and alone.get_pixel(200, 560).a == 0.0 and not land.is_live(),
				"  se ve mientras se dibuja, y la silueta sigue delante (%.3f)" % through)
		_painting().finish_drawing()
		var worst := Vector2.ZERO
		var settled: Image
		for i in 6: # Ni un fotograma sin ella. Con su propia máscara, el contorno se mueve menos de un píxel, como siempre
			await _frames(1)
			await RenderingServer.frame_post_draw
			settled = land.texture(true).get_image()
			worst = worst.max(_land_gap(during, settled, Rect2i(0, 0, SIZE.x, SIZE.y)))
		_check(worst.x < 0.2 and worst.y < 0.005, "  y al soltarla no parpadea ni cambia de sitio (%.3f, en el %.2f %%)" % [worst.x, 100.0 * worst.y])
		_shape(LandShape.Tool.SKY, Vector2(150, 200), Vector2(1000, 220), true, false)
		await _frames(3)
		_painting().cancel_drawing()
		await _frames(6)
		await RenderingServer.frame_post_draw
		_check(_land_gap(settled, land.texture(true).get_image(), Rect2i(0, 0, SIZE.x, SIZE.y)).x == 0.0, "  y un cielo que se deja a medias no deja rastro")
	await _start_blank()


## Entre dos paisajes, por casillas de 8 px: la mayor diferencia media y qué parte de ellas cambia a la vista.
func _land_gap(a: Image, b: Image, box: Rect2i) -> Vector2:
	var worst := 0.0
	var seen := 0
	var all := 0
	for y in range(box.position.y, box.end.y - 7, 8):
		for x in range(box.position.x, box.end.x - 7, 8):
			var d := Vector4.ZERO
			for i in 16:
				var p := a.get_pixel(x + 2 * (i % 4), y + 2 * (i / 4))
				var q := b.get_pixel(x + 2 * (i % 4), y + 2 * (i / 4))
				d += Vector4(p.r - q.r, p.g - q.g, p.b - q.b, p.a - q.a) / 16.0
			var gap := d.abs()[d.abs().max_axis_index()]
			worst = maxf(worst, gap)
			seen += int(gap > 0.05)
			all += 1
	return Vector2(worst, seen / float(all))


## Lo que cuesta dibujar una colina con el paisaje lleno: detrás de todo, que obliga a repintarlo, y delante, como antes.
func _measure_land() -> void:
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	for load: Array in [[8, 20], [63, 256]]:
		await _start_blank()
		_painting().background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
		for i in int(load[0]):
			_shape(i % 5, Vector2(60 + 9 * i, 120 + 5 * i), Vector2(600 + 8 * i, 160 + 6 * i), true)
		for i in int(load[1]):
			_shape(LandShape.Tool.GRAPHITE, Vector2(40 + 3 * i, 100 + i), Vector2(300 + 3 * i, 200 + i), true)
		await _frames(20)
		var land: CanvasBackground.Landscape = _painting().landscape
		var stages: Array[RID] = [land._stages[0].get_viewport_rid(), land._stages[1].get_viewport_rid(), land._live.get_viewport_rid(), land._live_mask.get_viewport_rid()]
		for stage in stages:
			RenderingServer.viewport_set_measure_render_time(stage, true)
		for sorted: bool in [false, true]:
			_painting().begin_shape(LandShape.Tool.HILL, 2, Brushes.Nib.NORMAL, 1, Vector2(30, 300), 0.6, 0.3, 0.5 * _painting().canvas, sorted)
			await _frames(5)
			var gpu: Array[float] = []
			var cpu: Array[float] = []
			var whole: Array[float] = []
			var last := Time.get_ticks_usec()
			for i in 150:
				var began := Time.get_ticks_usec()
				_painting().extend_to(Vector2(30 + 7.2 * i, 300 + 60 * sin(i * 0.1)), 0.6)
				cpu.append((Time.get_ticks_usec() - began) * 0.001)
				await _frames(1)
				whole.append((Time.get_ticks_usec() - last) * 0.001)
				last = Time.get_ticks_usec()
				var spent := 0.0
				for stage: RID in stages.slice(2) + [stages[land._front]] if sorted else stages.slice(2):
					spent += RenderingServer.viewport_get_measured_render_time_gpu(stage)
				gpu.append(spent)
			_painting().cancel_drawing()
			for list: Array[float] in [gpu, cpu, whole]:
				list.sort()
			print("       %d formas y %d lineas, una colina %s: GPU %.2f ms (peor %.2f), alargarla %.2f ms de CPU, fotograma entero %.2f (peor %.2f)" % [
					load[0], load[1], "detras" if sorted else "delante", gpu[75], gpu[-1], cpu[75], whole[75], whole[-1]])
			await _frames(5)
	await _start_blank()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)


func _check_land() -> void:
	_canvas.clear()
	await _seconds(0.3)
	_canvas._hold_music()
	var before := _calls()
	_check(not _ui("Tools").visible, "De entrada se pinta la musica")
	await _click(_ui("LandButton"))
	_check(_ui("Tools").visible and _ui("PigmentButton").visible and not _ui("Swatches").visible and _ui("CountLabel").text == "0 formas",
			"Paisaje cambia los materiales por las herramientas mudas; la gota se queda")
	for tool in 5:
		await _click(_ui("Tools").get_child(tool))
		_line(Vector2(120 + 160 * tool, 200), Vector2(300 + 160 * tool, 320 if tool == LandShape.Tool.FIGURE else 220), 0.6)
	var land: CanvasBackground.Landscape = _painting().landscape
	_check(land.shapes.map(func(shape: LandShape) -> int: return shape.tool) == [1, 2, 0, 3, 4] and _ui("CountLabel").text == "5 formas",
			"Las cinco herramientas dejan su forma")
	_check(land.shapes.map(func(shape: LandShape) -> int: return shape.color) == [1, 2, 0, 3, 4].map(func(tool: int) -> int: return LandShape.NATURAL_COLOR[tool]), "  cada una con su color natural")
	_check(_calls() == before and _painting().strokes.is_empty(), "  y al motor no le llega nada: ni la musica se pone en marcha")
	await _click(_ui("Tools").get_child(LandShape.Tool.HILL))
	_line(Vector2(500, 300), Vector2(510, 300), 0.6)
	_check(land.shapes.size() == 5 and land.sketch == null, "Un roce se descarta")
	await _check_land_colors(land)
	_key(KEY_Z, true, true)
	_check(land.shapes.size() == 5, "Deshacer quita la ultima forma")
	await _shot("60_paisaje_noche")
	_canvas._change_paper(Papers.GARDEN, 0, Vector2.ZERO)
	await _seconds(2.2)
	await _shot("61_paisaje_dia")
	_check(land._papers[land._front] == Papers.GARDEN and land.shapes.size() == 5, "Con otro fondo, las mismas formas toman sus pigmentos")

	# La música va siempre por encima.
	await _click(_ui("LandButton"))
	await _pick(0)
	_line(Vector2(200, 260), Vector2(900, 260), 0.8)
	_check(_audio.playing and _audio.added == before[0] + 1, "De vuelta a la musica, el trazo suena")
	_check(_painting().background.layer < 0 and land.get_parent() == _painting().background, "  y se dibuja encima del paisaje")
	if DisplayServer.get_name() != "headless":
		await _seconds(1.5)
		var image := _screen()
		_check(image.get_pixel(560, 260).get_luminance() < 0.45, "  tambien en la pantalla (%.2f)" % image.get_pixel(560, 260).get_luminance())

	# No caben infinitas.
	await _click(_ui("LandButton"))
	await _click(_ui("Tools").get_child(LandShape.Tool.BLOT))
	for i in 70:
		_line(Vector2(60 + 14 * i, 420), Vector2(70 + 14 * i, 440), 0.2, 3)
	_check(land.shapes.size() == 64, "Caben 64 formas")
	await _seconds(0.4)
	var start := Time.get_ticks_usec()
	for i in 20:
		_canvas._process(0.0)
	print("       64 formas quietas: %.2f ms de CPU por fotograma" % ((Time.get_ticks_usec() - start) / 20000.0))
	_canvas.clear()
	_canvas.clear()


## La misma gota y la misma caja que en la música, con los colores del paisaje.
func _check_land_colors(land: CanvasBackground.Landscape) -> void:
	var paints: PaintBox = _ui("PaintBox")
	var colors: PackedColorArray = Papers.at(_painting().background.paper).land
	var sounding: Array = _canvas._pigments.duplicate()
	for tool in 5:
		await _click(_ui("Tools").get_child(tool))
		var marked := _ui("Tools").get_children().filter(func(button: Button) -> bool: return button.button_pressed)
		if marked != [_ui("Tools").get_child(tool)]:
			_check(false, "Solo hay una herramienta marcada")
		await _click(_ui("PigmentButton"))
		await _seconds(0.4)
		if tool == LandShape.Tool.GRASS:
			await _shot("62_caja_paisaje")
		await _click(paints.pan_of(tool))
		if paints._picked != tool or _ui("PigmentButton").tint != Papers.swatch(colors[tool], _painting().background.darkness()):
			_check(false, "Un solo color marcado: " + LandShape.TITLES[tool])
		await _click(_ui("PigmentButton"))
	_check(paints._names[0].text == "oscuros" and not paints.is_open, "La gota abre la caja tambien en el paisaje, con un solo color marcado")
	await _click(_ui("Tools").get_child(LandShape.Tool.GRASS))
	_line(Vector2(700, 500), Vector2(900, 480), 0.6)
	_check(land.shapes[-1].color == LandShape.Tool.GRASS and _canvas._land_pigments.slice(0, 5) == [0, 1, 2, 3, 4], "  y cada herramienta recuerda el suyo")
	await _click(_ui("LandButton"))
	_check(_canvas._pigments == sounding and _ui("PigmentButton").visible and paints._names[0].text == "tierras" and paints._picked == sounding[_canvas._brush],
			"  sin tocar los de la musica")
	await _click(_ui("LandButton"))
	var apart := INF
	for id in Papers.count():
		var box := Papers.at(id).land
		if box.size() != 15:
			_check(false, "Quince colores en " + Papers.at(id).title)
		for i in 5:
			for j in i:
				for row in [0, 10]:
					apart = minf(apart, Vector3(box[row + i].r, box[row + i].g, box[row + i].b).distance_to(Vector3(box[row + j].r, box[row + j].g, box[row + j].b)))
	_check(apart > 0.08, "  y en todos los fondos hay cinco familias que se distinguen (%.2f)" % apart)


func _check_land_eraser() -> void:
	var land: CanvasBackground.Landscape = _painting().landscape
	if not _canvas._on_land:
		await _click(_ui("LandButton"))
	var calls := [_audio.added, _audio.removed, _audio.touched]
	for tool in 5:
		await _click(_ui("Tools").get_child(tool))
		_line(Vector2(300, 200), Vector2(600, 260 if tool == LandShape.Tool.FIGURE else 200), 0.6)
		if tool == LandShape.Tool.FIGURE: # Una silueta necesita un contorno
			_canvas.undo()
			_button(Vector2(300, 200), true)
			for i in 40:
				_motion(Vector2(400, 200) + 100.0 * Vector2.from_angle(PI + i * TAU / 40.0), 0.6)
			_button(Vector2(300, 200), false)
		await _click(_ui("EraseButton"))
		var at := Vector2(400, 200)
		if tool == LandShape.Tool.GRASS: # Por las puntas, no solo por el pie
			at = land.shapes[0]._stems[41] + Vector2(0.0, -EraserCursor.RADIUS * 0.7)
		_tap(at)
		if not land.shapes.is_empty():
			_check(false, "La goma borra: " + LandShape.TITLES[tool])
		_key(KEY_Z, true, true)
		if land.shapes.size() != 1:
			_check(false, "Deshacer devuelve: " + LandShape.TITLES[tool])
		_canvas.clear()
	_check(land.shapes.is_empty() and land._masks.is_empty(), "La goma borra las cinco clases de forma, y Deshacer las devuelve")
	_check([_audio.added, _audio.removed, _audio.touched] == calls, "  sin decirle nada al motor")

	# Con trazos encima, la goma respeta la capa en la que se está.
	await _click(_ui("Tools").get_child(LandShape.Tool.HILL))
	_line(Vector2(200, 300), Vector2(900, 300), 0.6)
	await _click(_ui("LandButton"))
	_line(Vector2(200, 400), Vector2(900, 400), 0.6)
	await _click(_ui("EraseButton"))
	_line(Vector2(180, 400), Vector2(920, 400), 0.99)
	_check(_painting().strokes.is_empty() and land.shapes.size() == 1, "Desde la musica, la goma borra el trazo y no la colina")
	_line(Vector2(550, 340), Vector2(550, 460), 0.6)
	_check(land.shapes.is_empty(), "  y si ya no queda musica, tambien el paisaje")
	_key(KEY_Z, true, true)
	_key(KEY_Z, true, true)
	_check(_painting().strokes.size() == 1 and land.shapes.size() == 1, "  Deshacer devuelve las dos cosas")
	# Una pasada muy rápida: dos muestras muy separadas.
	_button(Vector2(550, 100), true)
	_motion(Vector2(550, 620), 0.6)
	_button(Vector2(550, 620), false)
	_check(_painting().strokes[0].gone.has(1), "Por deprisa que vaya, la goma no se salta nada")
	await _click(_ui("EraseButton"))


# --- Grafito --------------------------------------------------------------------------


## Un lienzo en blanco con el Grafito en la mano.
func _hold_graphite() -> void:
	await _start_blank()
	await _click(_ui("LandButton"))
	await _click(_ui("Tools").get_child(LandShape.Tool.GRAPHITE))


func _lines() -> Array:
	return _painting().landscape.shapes.filter(func(shape: LandShape) -> bool: return shape is GraphiteLine)


## Qué parte de la línea se ve a la altura de esa X.
func _is_drawn(line: GraphiteLine, x: float) -> bool:
	for i in line.points.size():
		if not line.gone[i] and absf(line.points[i].x - x) < 3.0:
			return true
	return false


func _check_graphite() -> void:
	await _hold_graphite()
	var paints: PaintBox = _canvas.get_node("%PaintBox")
	_check(_ui("InstrumentLabel").text == "Grafito" and _ui("CountLabel").text == "0 líneas" and not _ui("TouchButton").visible, "Grafito es la sexta herramienta, con su propio contador")
	_check(paints.get_node("%Nibs").visible and paints._nib == Brushes.Nib.NORMAL, "  y la unica del paisaje con puntas")
	_canvas._hold_music()
	var before := _calls()
	_line(Vector2(200, 200), Vector2(800, 260), 0.9)
	var line: GraphiteLine = _lines()[0]
	_check(line.points[0] == Vector2(200, 200) and line.points[-1] == Vector2(800, 260), "La linea empieza y acaba donde el lapiz")
	var widths := []
	for nib in 3:
		_canvas._graphite_nib = nib
		widths.append([])
		for pressure: float in [0.02, 0.9]:
			_line(Vector2(200, 300), Vector2(800, 300), pressure)
			widths[-1].append(snappedf(2.0 * _lines()[-1].half_width_at(80), 0.1))
	_canvas._graphite_nib = Brushes.Nib.NORMAL
	_check(widths == [[1.0, 3.0], [1.6, 7.0], [4.2, 14.0]], "La presion y la punta deciden el ancho, siempre fino %s" % [widths])
	_painting().begin_shape(LandShape.Tool.GRAPHITE, 0, Brushes.Nib.NORMAL, 1, Vector2(300, 500), 0.5)
	_painting().extend_to(Vector2(300, 500), 0.3)
	_painting().extend_to(Vector2(301, 500), 0.7)
	_painting().extend_to(Vector2(301, 500), 0.1)
	_painting().finish_drawing()
	var dot: GraphiteLine = _lines()[-1]
	_check(dot.points.size() == 1 and absf(dot.pressures[0] - 0.7) < 0.001 and dot.mesh.get_surface_count() == 1, "Un toque deja un punto, con lo mas que se ha apretado")
	await _frames(4)
	_check(_calls() == before and _painting().strokes.is_empty() and not _audio.playing, "  y al motor no le llega nada: ni la musica se pone en marcha")
	_check(_painting().landscape._masks.is_empty() and _painting().landscape._stages[_painting().landscape._front].get_child_count() == 8, "No gasta una textura por linea")

	# La malla: tramos que se tocan sin pisarse, tambien en una curva, y del tamaño que toca.
	_button(Vector2(400, 300), true)
	for i in range(1, 121):
		_motion(Vector2(400, 300) + Vector2(260.0 * sin(i * 0.05), 90.0 * sin(i * 0.1)), 0.8)
	_button(Vector2(400, 300), false)
	line = _lines()[-1]
	var apart := 0
	var flipped := 0
	for i in range(1, line.points.size() - 1):
		apart += int(line._vertices[4 * i] != line._vertices[4 * i - 2] or line._vertices[4 * i + 1] != line._vertices[4 * i - 1])
		flipped += int((line._vertices[4 * i + 1] - line._vertices[4 * i]).cross(line._vertices[4 * i + 2] - line._vertices[4 * i]) <= 0.0)
	var first := (line._vertices[1] - line._vertices[0]).cross(line._vertices[2] - line._vertices[0])
	_check(line.points.size() > 150 and apart == 0 and flipped in [0, line.points.size() - 2] and first != 0.0,
			"Los tramos se juntan sin huecos ni triangulos del reves (%d puntos, %d sueltos, %d)" % [line.points.size(), apart, flipped])


func _check_graphite_eraser() -> void:
	await _hold_graphite()
	_line(Vector2(200, 300), Vector2(900, 300), 0.6)
	_line(Vector2(200, 420), Vector2(900, 420), 0.6)
	var line: GraphiteLine = _lines()[0]
	var full := line.gone
	var calls := _calls()
	await _click(_ui("EraseButton"))
	_line(Vector2(550, 250), Vector2(550, 350), 0.3, 10)
	_check(not _is_drawn(line, 550) and _is_drawn(line, 500) and _is_drawn(line, 600) and _is_drawn(line, 210) and _is_drawn(line, 890), "La goma se lleva solo el tramo que toca")
	_check(not _lines()[1].gone.has(1) and _lines().size() == 2, "  y no el de la otra linea")
	var hidden := 0
	for i in line.points.size() - 1:
		if line.gone[i] or line.gone[i + 1]:
			hidden += int(line._vertices[4 * i] == line._vertices[4 * i + 3])
		else:
			hidden -= int(line._vertices[4 * i] == line._vertices[4 * i + 3])
	_check(hidden >= line.gone.count(1), "  tampoco queda en la malla (%d tramos)" % hidden)
	var cut := line.gone
	_canvas.undo()
	_check(line.gone == full and _is_drawn(line, 550), "Deshacer lo devuelve")
	_canvas.redo()
	_check(line.gone == cut, "  y Rehacer se lo vuelve a llevar")
	_line(Vector2(180, 300), Vector2(560, 300), 0.3)
	_check(not _is_drawn(line, 300) and _is_drawn(line, 700) and _lines().size() == 2, "Lo que queda sigue siendo la misma linea")
	_line(Vector2(560, 300), Vector2(920, 300), 0.3)
	_check(_lines().size() == 1, "  y con el ultimo tramo se va entera")
	await _down_and_up("Grafito")
	_check(_lines().size() == 1 and _calls() == calls, "  sin decirle nada al motor")

	# Con simetría, el mismo tramo en todas las copias.
	await _hold_graphite()
	_canvas._fold = 4
	_line(Vector2(200, 100), Vector2(500, 150), 0.6)
	_canvas._fold = 1
	await _click(_ui("EraseButton"))
	_tap(Vector2(SIZE.x - 350, 125))
	line = _lines()[0]
	_check(line.copies.size() == 4 and not _is_drawn(line, 350) and _is_drawn(line, 250) and _is_drawn(line, 450), "Borrar en una copia lo borra en todas")
	await _click(_ui("EraseButton"))


## Cada pasada se queda con lo primero que toca del paisaje.
func _check_graphite_catch() -> void:
	await _hold_graphite()
	var land: CanvasBackground.Landscape = _painting().landscape
	await _click(_ui("Tools").get_child(LandShape.Tool.GRAPHITE))
	_line(Vector2(700, 480), Vector2(900, 480), 0.6) # Quedará debajo
	_shape(LandShape.Tool.HILL, Vector2(150, 300), Vector2(1000, 300), false) # Como en una obra de antes
	await _click(_ui("Tools").get_child(LandShape.Tool.GRAPHITE))
	_line(Vector2(250, 420), Vector2(600, 420), 0.5)
	var hill := land.shapes[1]
	var below: GraphiteLine = land.shapes[0]
	var line: GraphiteLine = land.shapes[2]
	await _click(_ui("EraseButton"))
	_tap(Vector2(400, 420 + 13)) # A 13 px: dentro del círculo, pero no encima
	_check(hill in land.shapes and not _is_drawn(line, 400) and _is_drawn(line, 350), "Corregir una linea sobre una colina no borra la colina, tampoco desviandose unos px")
	_line(Vector2(330, 420), Vector2(330, 560), 0.3, 20)
	_check(hill in land.shapes and not _is_drawn(line, 330), "  ni si la pasada sigue por la colina")
	_line(Vector2(780, 470), Vector2(820, 490), 0.3, 6)
	_check(hill not in land.shapes and not below.gone.has(1), "Una linea tapada no cuenta: se va la colina, y la linea sigue entera")
	_canvas.undo()
	_line(Vector2(560, 560), Vector2(560, 380), 0.3, 30)
	_check(hill not in land.shapes and line in land.shapes and _is_drawn(line, 560), "Si lo primero es la colina, la pasada se la lleva y no toca las lineas")
	_canvas.undo()
	_check(land.shapes == [below, hill, line], "  y Deshacer la devuelve a su sitio")
	await _click(_ui("EraseButton"))
	await _click(_ui("LandButton"))
	_line(Vector2(300, 200), Vector2(800, 200), 0.6)
	_check(_calls()[0] > 0 and _painting().strokes.size() == 1, "La musica sigue por encima")
	var made := _look_of(_painting(), false)
	_check(_same_look(made, _replay(_canvas.tape.reel({0: 64.0}))[-1]), "Volver a verla da lo mismo")


func _check_graphite_limit() -> void:
	await _hold_graphite()
	var land: CanvasBackground.Landscape = _painting().landscape
	for i in 260:
		_line(Vector2(40 + 4 * i, 200), Vector2(60 + 4 * i, 260), 0.5, 4)
	_check(land.count(true) == 256 and _ui("CountLabel").text == "256 líneas", "Caben 256 lineas")
	await _frames(2)
	_check(_canvas.get_node("%Toolbar").size.x <= SIZE.x - 24, "  y la barra sigue cabiendo (%.0f px)" % _canvas.get_node("%Toolbar").size.x)
	await _click(_ui("Tools").get_child(LandShape.Tool.BLOT))
	_line(Vector2(300, 400), Vector2(400, 420), 0.5)
	_check(land.count(false) == 1 and _ui("CountLabel").text == "1 forma", "  aparte de las 64 formas")
	await _click(_ui("ClearButton"))
	_check(_painting().is_blank(), "La papelera se las lleva")
	_canvas.undo()
	_check(land.shapes.size() == 257, "  y Deshacer las devuelve")
	await _start_blank()
	_check(land._views[0].is_empty() or land._repaint_in >= 0, "Al vaciar no queda ninguna")


## Con ventana: el grano, las puntas y un corte, en papel y de noche.
func _check_graphite_look() -> void:
	for skin: Array in [[Papers.SHEET, "papel"], [Papers.STARS, "noche"]]:
		await _hold_graphite()
		_painting().background.show_paper(skin[0], 0, Vector2.ZERO, true)
		for nib in 3:
			_canvas._graphite_nib = nib
			_button(Vector2(90, 120 + 95 * nib), true)
			for i in range(1, 151):
				_motion(Vector2(90 + 3.2 * i, 120 + 95 * nib + 26 * sin(i * 0.13)), 0.05 + 0.9 * i / 150.0)
			_button(Vector2(570, 120 + 95 * nib), false)
			for i in 9: # Trama
				_line(Vector2(620 + 13 * i, 90 + 95 * nib), Vector2(600 + 13 * i, 150 + 95 * nib), 0.15 + 0.09 * i, 8)
			_tap(Vector2(780, 120 + 95 * nib))
		_canvas._graphite_nib = Brushes.Nib.THICK
		_button(Vector2(900, 200), true) # Vueltas cerradas y un pico
		for i in range(1, 121):
			_motion(Vector2(900, 200) + (8.0 + i * 0.5) * Vector2.from_angle(i * 0.33), 0.35)
		_motion(Vector2(1080, 90), 0.35)
		_motion(Vector2(1090, 260), 0.35)
		_button(Vector2(1090, 260), false)
		_canvas._graphite_nib = Brushes.Nib.NORMAL
		await _click(_ui("EraseButton"))
		_line(Vector2(400, 90), Vector2(400, 380), 0.2, 20)
		await _click(_ui("EraseButton"))
		_canvas.get_node("UI").visible = false # La barra sí se mueve
		await _seconds(1.2)
		var still := _screen()
		var land: CanvasBackground.Landscape = _painting().landscape
		var painted := land.texture(true).get_image()
		await _seconds(0.5)
		land._repaint_in = 0
		await _seconds(0.1)
		_check(not painted.is_invisible() and land.texture(true).get_image().get_data() == painted.get_data(), "El grano es fijo: repintado mas tarde, no cambia ni un pixel (%s)" % skin[1])
		if skin[1] == "papel":
			_check(still.get_pixel(400, 310).get_luminance() > 0.75, "  y donde ha pasado la goma se ve la hoja")
		_canvas.get_node("UI").visible = true
		await _shot("91_grafito_" + skin[1])
	await _start_blank()


## Limpiar no deja restos, ni siquiera de lo que aún se está dibujando.
func _check_clear() -> void:
	var land: CanvasBackground.Landscape = _painting().landscape
	_canvas.clear()
	_canvas.clear()
	await _seconds(0.5)
	for role in 5:
		await _pick(role)
		_line(Vector2(200, 100 + 70 * role), Vector2(900, 110 + 70 * role), 0.7)
	_button(Vector2(200, 500), true)
	for x in range(200, 600, 10):
		_motion(Vector2(x, 500), 0.7)
	_canvas.clear()
	_check(_painting().strokes.is_empty() and _painting().drawing == null and _audio.layers.is_empty(), "Limpiar se lleva hasta el trazo a medias")
	_motion(Vector2(700, 500), 0.7)
	_button(Vector2(700, 500), false)
	_check(_painting().strokes.is_empty() and _audio.layers.is_empty(), "  y lo que quedaba de ese gesto no deja otro")
	await _seconds(0.5)
	_check(_painting().get_node("Strokes").get_child_count() == 0, "  sin nada en la pantalla")
	await _click(_ui("LandButton"))
	for tool in 5:
		await _click(_ui("Tools").get_child(tool))
		_line(Vector2(200, 100 + 70 * tool), Vector2(900, 110 + 70 * tool), 0.7)
	_button(Vector2(200, 500), true)
	for x in range(200, 600, 10):
		_motion(Vector2(x, 500), 0.7)
	await _frames(1)
	_canvas.clear()
	_button(Vector2(600, 500), false)
	await _seconds(0.3)
	_check(land.shapes.is_empty() and land.sketch == null and not land.is_live() and land._masks.is_empty()
			and land._stages.all(func(stage: SubViewport) -> bool: return stage.get_child_count() == 0),
			"  y del paisaje tampoco queda nada, ni la forma en curso")

	# Con las dos capas llenas, una cada vez.
	_line(Vector2(200, 300), Vector2(900, 300), 0.6)
	await _click(_ui("LandButton"))
	_line(Vector2(200, 400), Vector2(900, 400), 0.6)
	await _click(_ui("ClearButton"))
	var bar: Toolbar = _canvas.get_node("%Toolbar")
	_check(_painting().strokes.is_empty() and land.shapes.size() == 1 and "otro toque" in bar.announcement[1], "Limpiar borra la musica y avisa de que queda el paisaje")
	await _click(_ui("ClearButton"))
	_check(land.shapes.is_empty() and "blanco" in bar.announcement[1] and _ui("ClearButton").disabled, "  y otro toque, tambien el paisaje")
	if DisplayServer.get_name() != "headless":
		_painting().background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
		await _seconds(1.0)
		_canvas.get_node("UI").visible = false
		await _seconds(0.2)
		var clean := _screen()
		_canvas.get_node("UI").visible = true
		await _pick(1)
		_line(Vector2(150, 300), Vector2(1000, 300), 0.9)
		await _seconds(0.3)
		await _click(_ui("ClearButton"))
		await _seconds(1.0)
		_canvas.get_node("UI").visible = false
		await _seconds(0.2)
		_check(_difference(clean, _screen()) < 0.002, "  la hoja queda igual que antes de pintar (%.4f)" % _difference(clean, _screen()))
		_canvas.get_node("UI").visible = true
	_painting().background.show_biome(_brasas(), Vector2.ZERO, true)
	await _seconds(0.3)


func _check_activity() -> void:
	_canvas.clear()
	_audio.beat = 1.0
	for role: int in [3, 4]:
		await _pick(role)
		_line(Vector2(150, 120 + 260 * (role - 3)), Vector2(900, 120 + 260 * (role - 3)), 0.6)
	var clarinet: MusicalStroke = _painting().strokes[0]
	var celesta: MusicalStroke = _painting().strokes[1]
	await _frames(2)
	_check(celesta._shown.x > 0.9, "La tinta recien puesta esta encendida")
	_audio.levels[clarinet.layer_id] = 0.05
	await _seconds(3.0)
	_check(clarinet._shown.x > 0.85, "Mientras su capa canta, el trazo sigue vivo (%.2f)" % clarinet._shown.x)
	_check(celesta._shown.x < 0.05 and celesta._shown.y < 0.02, "  y el que calla se atenua (%.2f)" % celesta._shown.x)
	_audio.levels[clarinet.layer_id] = 0.0
	_audio.levels[celesta.layer_id] = 0.04
	await _frames(3)
	var strike := celesta._shown.z
	_check(celesta._shown.y > 0.7, "Al atacar, la celesta chispea (%.2f)" % celesta._shown.y)
	_audio.levels[celesta.layer_id] = 0.004
	await _seconds(0.4)
	_audio.levels[celesta.layer_id] = 0.04
	await _frames(3)
	_check(celesta._shown.z != strike, "  y en cada ataque, con otro reparto de chispas")
	await _seconds(2.0)
	_check(clarinet._shown.x < 0.05 and clarinet._shown.y == 0.0, "El descanso del clarinete se ve, sin chispas")
	await _click(_ui("PlayButton"))
	_audio.levels.fill(0.0)
	await _seconds(2.0)
	_check(absf(clarinet._shown.x - MusicalStroke.REST_ACTIVITY) < 0.03 and absf(celesta._shown.x - MusicalStroke.REST_ACTIVITY) < 0.03,
			"En pausa todos quedan a media luz")
	await _click(_ui("PlayButton"))

	# Caligrafía.
	_canvas.clear()
	_button(Vector2(150, 300), true)
	for i in range(1, 91):
		_motion(Vector2(150 + 9 * i, 300), 0.06 if i < 45 else 0.95)
	_button(Vector2(960, 300), false)
	var stroke: MusicalStroke = _painting().strokes[-1]
	var width := func(i: int) -> float: return absf(stroke._uvs[2 * i].y)
	var count := stroke.points.size()
	_check(width.call(int(count * 0.3)) < 6.0 and width.call(int(count * 0.7)) > 25.0, "De un hilo a una pincelada ancha, segun la presion (%.1f a %.1f px)"
			% [width.call(int(count * 0.3)), width.call(int(count * 0.7))])
	_check(width.call(0) < 2.0 and width.call(count - 1) < 1.0 and width.call(count - 4) < 0.75 * width.call(count - 25), "  con las puntas afinadas")
	# Lo que se construye a trozos es igual que hecho de una vez.
	var live := stroke._vertices.duplicate()
	stroke._vertices.clear()
	stroke._uvs.clear()
	stroke._custom.clear()
	var ink := stroke._ink_custom.duplicate()
	var sections := stroke._sections.duplicate()
	stroke._ink_custom.clear()
	stroke._sections.clear()
	stroke._indices.clear()
	stroke._rebuild()
	var worst := 0.0
	for i in live.size():
		worst = maxf(worst, live[i].distance_to(stroke._vertices[i]))
	for i in ink.size():
		worst = maxf(worst, absf(ink[i] - stroke._ink_custom[i]))
	_check(worst < 0.01 and live.size() == stroke._vertices.size() and sections == stroke._sections, "  y sin restos de cuando la punta estaba antes (%.3f px)" % worst)
	_canvas.clear()
	await _seconds(0.3)


# --- Arranque y avisos --------------------------------------------------------------


func _check_silence() -> void:
	_canvas.clear()
	await _pick(3)
	if not _audio.playing:
		await _click(_ui("PlayButton"))
	_audio.beat = 5.0
	await _click(_ui("ScenesButton"))
	await _seconds(0.8)
	var added := _audio.added
	await _click(_card("Neo-Soul"))
	await _seconds(0.2)
	_check(_card("Neo-Soul").biome.scenes.has(_audio.active_scene) and not _audio.playing and _audio.added == added,
			"Con el lienzo vacio, cambiar de bioma lo prepara en silencio")
	_check(_ui("PlayButton").icon_kind == IconButton.Icon.PLAY and _hint_text("PlayButton").begins_with("Música"), "  y el boton ofrece empezar")
	await _click(_card("Folk"))
	await _click(_card("Neo-Soul"))
	_check(not _audio.playing, "  tambien si se prueban varios")
	await _click(_ui("PlayButton"))
	_check(_audio.playing, "Play la pone en marcha")
	await _click(_card("Folk"))
	_check(not _audio.playing, "  y otro bioma sin nada pintado vuelve a esperar")

	# El primer trazo.
	_button(Vector2(300, 200), true)
	_check(_audio.playing and _audio.layers.size() == 1, "El primer trazo arranca la musica y suena al apoyar")
	_motion(Vector2(308, 200), 0.5)
	_button(Vector2(308, 200), false)
	_check(not _audio.playing and _audio.layers.is_empty(), "  pero un roce que se descarta la deja esperando")
	_line(Vector2(300, 200), Vector2(700, 200), 0.6)
	_check(_audio.playing and _audio.layers.size() == 1, "  y el siguiente trazo la arranca")

	# Con el reloj a cero, la capa espera a que eche a andar.
	_canvas.clear()
	_canvas._hold_music()
	_audio.beat = 0.0
	_button(Vector2(300, 200), true)
	for x in range(300, 500, 10):
		_motion(Vector2(x, 200), 0.6)
	await _frames(2)
	_check(_audio.playing and _audio.layers.is_empty(), "En el beat 0 la capa espera al reloj")
	_audio.beat = 0.02
	await _frames(2)
	_check(_audio.layers.size() == 1 and _painting().drawing.layer_id >= 0, "  y entra en cuanto se mueve")
	_button(Vector2(500, 200), false)
	_check(_audio.layers.size() == 1 and _audio.added > added, "  una sola vez")

	# Con trazos sonando, todo como siempre.
	await _click(_ui("ScenesButton"))
	await _seconds(0.8)
	await _click(_card("Techno"))
	_check(_audio.playing and _audio.pending_scene >= 0, "Con trazos sonando, el cambio espera al compas sin cortar la musica")
	_audio.beat = 4.0
	await _seconds(0.2)
	_check(_card("Techno").biome.scenes.has(_audio.active_scene) and _audio.playing and _painting().background.biome.title == "Techno",
			"  y entra con su fondo")
	_check(_ui("Toolbar")._creature.biome.title == "Techno", "  y su criatura en la barra")

	# La pausa que pide el usuario se respeta.
	await _click(_ui("PlayButton"))
	_line(Vector2(300, 400), Vector2(700, 400), 0.6)
	_check(not _audio.playing, "En pausa se puede pintar sin que arranque nada")
	await _click(_ui("PlayButton"))
	_canvas.clear()
	await _seconds(1.0)


func _check_hints() -> void:
	var hint: Control = _canvas.get_node("%Hint")
	var bar: Toolbar = _canvas.get_node("%Toolbar")
	_hover_at(Vector2(300, 200))
	# Con otro aviso a la vista, o recién apagado, el siguiente sale antes: se espera a que no quede ninguno.
	var deadline := Time.get_ticks_msec() + 6000
	while (hint.visible or hint._warm > 0.0) and Time.get_ticks_msec() < deadline:
		await process_frame
	var harp: Control = _ui("Swatches").get_child(2) # El lápiz
	_hover(harp)
	await _seconds(0.25)
	_check(not hint.visible, "Pasar deprisa por un boton no enseña nada")
	await _seconds(0.7)
	_check(hint.visible and hint.modulate.a > 0.9 and _ui_text(hint) == "Lápiz", "Con el lapiz quieto sale su aviso")
	await _shot("40_aviso_lapiz")
	var inside := true
	var short := true
	var plain := true
	var told := 0
	for control: Control in bar._hints:
		if not control.is_visible_in_tree(): # Los del paisaje y los matices salen al pintarlos
			_canvas._set_shades(control.get_parent() == _ui("Shades"))
			if control.get_parent() == _ui("Tools"):
				_canvas._set_land(true)
			await _frames(2)
		told += 1
		_hover(control)
		await _seconds(0.45)
		var box := hint.get_global_rect()
		inside = inside and hint.visible and Rect2(Vector2.ZERO, SIZE).encloses(box) and box.end.y < bar.get_global_rect().position.y
		inside = inside and _ui_text(hint) == bar.hint_of(control)[0]
		short = short and "\n" not in bar.hint_of(control)[1] and bar.hint_of(control)[1].length() < 80
		for word: String in ["capa", "audio", "BPM", "MIDI", "filtro", "acorde"]:
			plain = plain and word not in bar.hint_of(control)[1]
		plain = plain and control.tooltip_text.is_empty()
	_canvas._set_land(false)
	_check(told == bar._hints.size() and told == 30 and inside, "Todos los botones tienen el suyo, dentro de la pantalla y sin tapar la barra")
	_check(short and plain, "  breves y sin tecnicismos")
	_hover(_ui("EraseButton"))
	await _seconds(0.5)
	await _shot("41_aviso_goma")
	await _click(_ui("EraseButton"))
	await _seconds(0.4)
	_check(not hint.visible, "Al pulsar, el aviso se va")
	await _click(_ui("EraseButton"))
	_hover_at(Vector2(300, 200))
	await _seconds(0.3)
	_button(Vector2(300, 200), true)
	for i in 30:
		_motion(Vector2(300, 200).lerp(harp.get_global_rect().get_center(), i / 29.0), 0.6)
	await _seconds(0.9)
	_check(not hint.visible and _painting().drawing != null, "Pintando por encima de la barra no sale ninguno")
	_button(harp.get_global_rect().get_center(), false)
	_canvas.clear()
	await _seconds(0.3)


func _ui_text(hint: Control) -> String:
	return hint.get_node("%Name").text


func _hint_text(unique_name: String) -> String:
	return " — ".join(_canvas.get_node("%Toolbar").hint_of(_ui(unique_name)))


func _strip() -> Control:
	return _canvas.get_node("%SceneStrip")


func _card(title: String) -> SceneCard:
	for card: SceneCard in _strip()._cards:
		if card.biome.title == title:
			return card
	return null


func _brasas() -> SceneLibrary.Biome:
	return _canvas._biomes[0]


func _hover(control: Control) -> void:
	_motion(control.get_global_rect().get_center(), 0.0, 0)


## Los trazos y los botones llevan la paleta de ese bioma.
func _wears(biome: SceneLibrary.Biome) -> bool:
	var night: float = _painting().background.darkness()
	var palette := biome.palette
	var ok := true
	for brush in 4:
		var pigment: int = _canvas._pigments[brush]
		ok = ok and _ui("Swatches").get_child(brush).tint.is_equal_approx(biome.ink[pigment].lerp(palette[pigment], night))
	for stroke: MusicalStroke in _painting().strokes:
		ok = ok and stroke._flame.is_equal_approx(palette[stroke.pigment]) and stroke._pigment.is_equal_approx(biome.ink[stroke.pigment])
	return ok


## El modo que enseña la barra.
func _mode() -> String:
	for mode: Array in [["ModeButton", Toolbar.Mode.DEFORM], ["EraseButton", Toolbar.Mode.ERASE]]:
		if _ui(mode[0]).button_pressed:
			return Toolbar.MODE_NAMES[mode[1]]
	return Toolbar.MODE_NAMES[Toolbar.Mode.PAINT]


func _layers_of(role: int) -> Array:
	return _audio.layers.values().filter(func(l: FakeAudioBridge.Layer) -> bool: return l.pattern == role)


## Parte del recorrido del filtro de su instrumento que ha abierto la capa.
func _opening(layer: FakeAudioBridge.Layer) -> float:
	return inverse_lerp(RoleSound.REST_CUTOFF[layer.pattern], RoleSound.TOP_CUTOFF[layer.pattern],
			layer.cutoff)


## Dibuja una recta, la deforma en vertical y busca el núcleo en los píxeles.
func _check_gpu_matches_cpu() -> void:
	_canvas.clear()
	await _seconds(0.3)
	_line(Vector2(150, 400), Vector2(990, 400), 0.6)
	_canvas.set_process(false)
	_painting().stroke_material.set_shader_parameter("hdr_gain", 0.4) # Sin saturar
	_painting().stroke_material.set_shader_parameter("wander", 0.0) # El nervio, justo en el eje
	_painting().background.show_biome(_brasas(), Vector2.ZERO, true)
	_painting().background._night.visible = false
	_painting().background.environment.glow_enabled = false
	var field: ForceField = _painting().field
	field.position = Vector2(560, 400)
	field.drag = Vector2(0, -80)
	field.strength = 0.9
	_painting().upload_fields()
	await _frames(4)
	var image := root.get_texture().get_image()
	var worst := 0.0
	for x in range(300, 820, 20):
		var brightest := 0.0
		var found := 0
		for y in range(250, 450):
			var level := image.get_pixel(x, y).get_luminance()
			if level > brightest:
				brightest = level
				found = y
		var distance: float = _painting().strokes[0].distance_to(Vector2(x, 400)) # ~0: está en la recta
		var weight := ForceField.falloff(field.position.distance_to(Vector2(x, 400)), field.radius)
		var expected := 400.0 + distance + field.drag.y * weight * field.strength
		worst = maxf(worst, absf(found + 0.5 - expected))
	_check(worst < 3.0, "GPU y CPU deforman igual (error maximo %.1f px)" % worst)


## Y en papel: la plumilla es fina, así que se busca su centro. El halo de los matices tiene que ir con ella.
func _check_gpu_paper() -> void:
	_canvas.set_process(true)
	_painting().background._night.visible = true
	_painting().background.environment.glow_enabled = true
	_canvas.clear()
	_painting().background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
	_canvas.get_node("UI").visible = false
	await _seconds(0.5)
	var clean := _screen()
	# Con la plumilla, que no tiene botón: su línea es continua, y el centro del lápiz baila con su grano.
	seed(100) # Siempre el mismo grano: el borde del agua es irregular, y uno de cada muchos rozaba el límite de abajo
	_button(Vector2(150, 400), true)
	randomize()
	_painting().drawing.medium = 2
	_painting().drawing._ink.set_instance_shader_parameter(&"medium", 2.0)
	_painting().drawing._ink.material = _painting().paints.ink(2)
	for i in range(1, 41):
		_motion(Vector2(150 + 21 * i, 400), 0.5)
	_button(Vector2(990, 400), false)
	_painting().strokes[0].update_sound(60.0)
	_canvas.set_process(false)
	var field: ForceField = _painting().field
	field.position = Vector2(560, 400)
	field.drag = Vector2(30, -80)
	field.strength = 0.9
	_painting().upload_fields()
	await _frames(4)
	var image := _screen()
	var worst := 0.0
	for x in range(300, 820, 10):
		var expected := _pushed(field, Vector2(x, 400))
		var normal := (_pushed(field, Vector2(x + 1, 400)) - _pushed(field, Vector2(x - 1, 400))).normalized().orthogonal()
		var sum := 0.0
		var weight := 0.0
		for i in range(-20, 21):
			var point := Vector2i((expected + normal * i * 0.5).floor())
			var ink := maxf(clean.get_pixelv(point).get_luminance() - image.get_pixelv(point).get_luminance() - 0.05, 0.0)
			sum += ink * i * 0.5
			weight += ink
		worst = maxf(worst, absf(sum / weight) if weight > 0.1 else INF)
	_check(worst < 3.0, "En papel, la GPU deforma igual que la CPU (error maximo %.1f px)" % worst)
	await _shot("7_empuje_papel")

	# Con Agua, el papel mojado a cada lado de la línea: igual de ancho en el tramo empujado que en el quieto.
	var stroke: MusicalStroke = _painting().strokes[0]
	for point in stroke.points:
		stroke.paint_shade(0, point, 40.0, 0.99, true)
	stroke.tidy() # El lienzo está parado: nadie más lo rehace
	await _frames(4)
	image = _screen()
	var sides := []
	for x: int in [560, 940]: # En pleno empuje y donde ya no llega
		for way: float in [-1.0, 1.0]:
			var last := 0
			for i in range(4, 60):
				var point := Vector2i(_pushed(field, Vector2(x, 400)) + Vector2(0.0, way * i))
				if clean.get_pixelv(point).get_luminance() - image.get_pixelv(point).get_luminance() > 0.03:
					last = i
			sides.append(last)
	_check(sides.min() > 8 and sides.max() < 45 and sides.max() - sides.min() < 24, "  y el agua viaja con el trazo que se empuja %s" % [sides])
	await _shot("8_agua_empujada")
	_canvas.set_process(true)
	_canvas.get_node("UI").visible = true


## Dónde deja ese campo un punto del eje.
func _pushed(field: ForceField, point: Vector2) -> Vector2:
	return point + field.drag * ForceField.falloff(field.position.distance_to(point), field.radius) * field.strength


# --- Equilibrio y exportación -----------------------------------------------------


func _balance() -> BalanceSheet:
	return _canvas.get_node("%BalanceSheet")


## Arrastra la mancha de un instrumento, `up` px hacia arriba.
func _pull(role: int, up: float) -> void:
	await _frames(1)
	var from := _balance().stain_of(role).get_global_rect().get_center()
	_button(from, true)
	for i in range(1, 9):
		_motion(from - Vector2(0.0, up * i / 8.0), 0.5)
	_button(from - Vector2(0.0, up), false)
	await _frames(1)


func _check_balance() -> void:
	var sheet := _balance()
	var screen := Rect2(Vector2.ZERO, SIZE)
	_canvas.clear()
	await _click(_ui("PaperButton"))
	await _click(_ui("BalanceButton"))
	await _seconds(0.5)
	var box: Rect2 = sheet.get_node("Panel").get_global_rect()
	var bar: Rect2 = _ui("Toolbar").get_node("%Sheet").get_global_rect()
	_check(sheet.is_open and _ui("BalanceButton").button_pressed and not _canvas.get_node("%PaperPicker").is_open, "Equilibrio abre su hoja y cierra las demas")
	_check(screen.encloses(box.grow(12.0)) and box.end.y < bar.position.y and screen.encloses(bar.grow(8.0)), "  entera, por encima de la barra, y la barra sigue cabiendo")
	_check(Array(_audio.instrument_levels) == [1.0, 1.0, 1.0, 1.0, 1.0] and sheet.get_node("%EvenButton").disabled, "  todo en su punto natural")

	var strokes: int = _painting().strokes.size()
	await _pull(1, -39.0)
	_check(absf(_audio.instrument_levels[1] - 0.5) < 0.01 and _audio.instrument_levels.count(1.0) == 4, "Arrastrar hacia abajo baja solo ese instrumento")
	await _pull(1, 37.0)
	_check(_audio.instrument_levels[1] == 1.0, "  cerca del anillo se queda en el")
	await _pull(3, -400.0)
	_check(_audio.instrument_levels[3] == 0.0, "  hasta el fondo, calla")
	await _pull(3, 20.0)
	_check(_audio.instrument_levels[3] > 0.2 and _audio.instrument_levels[3] < 0.3, "  y se recupera desde ahi")
	await _pull(2, 300.0)
	_check(is_equal_approx(_audio.instrument_levels[2], 1.35) and _audio.instrument_levels[4] == 1.0, "Hacia arriba hay un tope; arpa y celesta van aparte")
	await _click(sheet.stain_of(2))
	_check(_audio.instrument_levels[2] == 1.0 and _audio.instrument_levels[3] != 1.0, "Un toque devuelve solo esa mancha")
	await _pull(0, -50.0)
	await _click(sheet.get_node("%EvenButton"))
	_check(_audio.instrument_levels.count(1.0) == 5, "Igualar las devuelve todas")
	_check(_painting().strokes.size() == strokes and _painting().drawing == null, "  y nada de esto pinta en el lienzo")

	# Los trazos se apagan con su instrumento.
	await _pull(1, -400.0)
	_hold(1)
	_line(Vector2(200, 150), Vector2(600, 170), 0.6)
	_check(not sheet.is_open, "Pintar cierra la hoja")
	_hold(3)
	_line(Vector2(250, 330), Vector2(700, 300), 0.6)
	await _seconds(0.7)
	var hushed: MusicalStroke = _painting().strokes[-2]
	var lively: MusicalStroke = _painting().strokes[-1]
	_check(hushed.role == 1 and is_equal_approx(hushed._look, MusicalStroke.HUSHED) and lively._look == 1.0, "El trazo de un instrumento callado queda tenue; los demas, no")
	_check(_audio.layers.size() == 2, "  pero su capa sigue viva")
	await _click(_ui("BalanceButton"))
	await _click(sheet.stain_of(1))
	await _seconds(0.7)
	_check(hushed._look == 1.0, "  y vuelve con el")
	await _click(_ui("BalanceButton"))
	_check(not sheet.is_open, "El mismo boton la cierra")


## Con ventana: la hoja en las dos pieles, y que lo callado se vea menos de verdad.
func _check_balance_look() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var sheet := _balance()
	for skin: Array in [[Papers.MIST, "dia"], [Papers.EMBERS, "noche"]]:
		_canvas.clear()
		_canvas._change_paper(skin[0], 0, Vector2.ZERO)
		await _seconds(3.5) # Que acabe la transición del fondo
		var empty := _screen()
		for role in 5:
			_hold(role)
			_line(Vector2(200 + 40 * role, 70 + 80 * role), Vector2(800 + 40 * role, 90 + 80 * role), 0.8)
		await _seconds(3.0)
		var seen := _difference(empty, _screen())
		for role in 5:
			sheet._set_level(role, 0.0)
		var sounding := _audio.levels.duplicate()
		_audio.levels.fill(0.0) # Lo que dice el motor cuando callan
		await _seconds(2.0)
		await _shot("82_callados_" + skin[1])
		var left := _difference(empty, _screen())
		_audio.levels = sounding
		_check(left < 0.6 * seen and left > 0.03 * seen, "  %s: callados se ven menos, sin desaparecer (%.4f de %.4f)" % [skin[1], left, seen])
		sheet.even()
		await _click(_ui("BalanceButton"))
		await _pull(1, -45.0)
		await _pull(3, -400.0)
		await _pull(2, 100.0)
		_audio.export_progress = 0.62
		_canvas._exporting = "x.wav"
		_audio.export_state = 1
		await _seconds(0.6)
		await _shot("80_equilibrio_" + skin[1])
		_audio.export_state = 2
		await _seconds(0.5)
		await _shot("81_guardado_" + skin[1])
		_audio.export_state = 0
		sheet.even()
		await _click(_ui("BalanceButton"))


func _check_export() -> void:
	var sheet := _balance()
	var save: IconButton = sheet.get_node("%SaveButton")
	var hint: Control = _canvas.get_node("%Hint")
	var asked := []
	var answer: Array[Callable] = []
	_canvas.choose_file = func(suggested: String, done: Callable) -> void:
			asked.append(suggested)
			answer.append(done)
	_canvas.clear()
	await _click(_ui("BalanceButton"))
	await _seconds(0.5)
	_check(save.disabled, "Sin nada pintado no se puede guardar")
	await _click(_ui("BalanceButton"))
	_hold(1)
	_line(Vector2(200, 150), Vector2(600, 170), 0.6)
	await _click(_ui("BalanceButton"))
	await _seconds(0.5)
	_check(not save.disabled, "Con un trazo, si")
	await _pull(1, -400.0)
	await _frames(2)
	_check(save.disabled, "  salvo que todo lo pintado este callado")
	await _click(sheet.stain_of(1))
	await _click(_ui("SoundButton"))
	await _frames(2)
	_check(_audio.muted and not save.disabled, "  El altavoz en silencio no lo impide")
	await _click(_ui("SoundButton"))

	await _click(save)
	var pattern := RegEx.create_from_string("^chroma_[a-z0-9_-]+_\\d{4}-\\d{2}-\\d{2}\\.wav$")
	_check(asked.size() == 1 and pattern.search(asked[0]) != null, "Guardar pregunta donde, con un nombre propuesto (%s)" % asked[0])
	_check(_canvas._file_word("Clásica") == "clasica" and _canvas._file_word("Neo-Soul") == "neo-soul" and _canvas._file_word("¡R&B  Ñu!") == "r_b_nu", "  sin acentos ni espacios")
	await _frames(2)
	await _click(save)
	_check(save.disabled and asked.size() == 1, "  una sola vez mientras se elige")
	answer[0].call("")
	await _frames(2)
	_check(_audio.exports.is_empty() and not save.disabled, "Cancelar no guarda nada")

	await _click(save)
	answer[1].call("C:/musica/mi cancion")
	_audio.export_progress = 0.4
	await _frames(2)
	_check(Array(_audio.exports) == ["C:/musica/mi cancion.wav"] and save.disabled, "Al aceptar empieza, y no deja lanzar otra a la vez")
	_check(is_equal_approx(save.progress, 0.4) and is_equal_approx(_ui("BalanceButton").progress, 0.4), "  con el trazo a lapiz a medio cerrar, tambien en la barra")
	_button(Vector2(300, 280), true) # Se sigue pintando mientras tanto
	for x in range(300, 500, 10):
		_motion(Vector2(x, 280), 0.6)
	_audio.export_state = 2
	await _seconds(0.6)
	_check(_painting().drawing != null and not hint.visible, "Mientras se pinta no interrumpe")
	_button(Vector2(500, 280), false)
	await _seconds(0.3)
	_check(hint.visible and hint.get_node("%Name").text == "Música guardada" and hint.get_node("%Text").text == "mi cancion.wav", "  y al levantar el lapiz lo cuenta")
	_check(save.progress < 0.0 and _ui("BalanceButton").progress < 0.0, "  sin rastro del indicador")

	await _click(_ui("BalanceButton"))
	await _seconds(0.5)
	await _click(save)
	answer[2].call("C:/musica/otra.WAV")
	_audio.export_state = 3
	await _seconds(0.3)
	_check(_audio.exports[-1] == "C:/musica/otra.WAV" and hint.get_node("%Name").text == "No se ha podido guardar", "Si falla, tambien lo dice")
	_check(hint.get_global_rect().end.y <= sheet.top(), "  por encima de la hoja abierta")
	await _frames(2)
	_check(not save.disabled, "  y se puede volver a intentar")
	await _click(_ui("BalanceButton"))
	_audio.export_state = 0
	_canvas.clear()


func _ui(unique_name: String) -> Control:
	return _canvas.get_node("%Toolbar").get_node("%" + unique_name)


func _click(control: Control) -> void:
	await _frames(1) # La barra puede tener cambios de tamaño pendientes
	var center := control.get_global_rect().get_center()
	_button(center, true)
	_button(center, false)
	await _frames(1)


func _line(from: Vector2, to: Vector2, pressure: float, steps := 40) -> void:
	_button(from, true)
	for i in range(1, steps + 1):
		_motion(from.lerp(to, float(i) / steps), pressure)
	_button(to, false)


func _tap(pos: Vector2) -> void:
	_button(pos, true)
	_button(pos, false)


func _wave(t: float) -> Vector2:
	return Vector2(160 + 820 * t, 330 + 130 * sin(t * TAU * 1.25))


func _button(pos: Vector2, pressed: bool, index := MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = index
	event.pressed = pressed
	event.position = pos
	event.global_position = pos
	root.push_input(event, true)


func _motion(pos: Vector2, pressure: float, mask := MOUSE_BUTTON_MASK_LEFT, inverted := false) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.global_position = pos
	event.pressure = pressure
	event.pen_inverted = inverted
	event.button_mask = mask
	root.push_input(event, true)


func _key(code: Key, pressed: bool, ctrl := false, shift := false) -> void:
	var event := InputEventKey.new()
	event.shift_pressed = shift
	event.keycode = code
	event.pressed = pressed
	event.ctrl_pressed = ctrl
	root.push_input(event, true)


func _frames(count: int) -> void:
	for i in count:
		await process_frame


func _seconds(duration: float) -> void:
	await create_timer(duration).timeout


func _shot(label: String) -> void:
	if _shots.is_empty() or DisplayServer.get_name() == "headless":
		return
	await _frames(3)
	var image := root.get_texture().get_image()
	if root.use_hdr_2d: # Llega en lineal: sin esto, la captura sale más oscura que la pantalla
		image.convert(Image.FORMAT_RGBAH) # Antes de recortar a 8 bits, o salen bandas falsas
		image.linear_to_srgb()
	image.convert(Image.FORMAT_RGBA8)
	image.save_png(_shots.path_join(label + ".png"))


func _check(ok: bool, label: String) -> void:
	print("[%s] %s" % [" OK " if ok else "FALLO", label])
	if not ok:
		_failures += 1


# --- Rehacer ---------------------------------------------------------------------------


## Lienzo en blanco, sin nada que deshacer ni rehacer ni restos de otros grupos: la semilla de siempre, y el fondo del bioma
## puesto como lo haría la app, para que la cinta lo sepa.
func _start_blank() -> void:
	_canvas._set_land(false)
	_canvas._fold = 1
	_painting().clear(false)
	_painting().clear(true)
	_canvas._show_biome(_brasas(), Vector2.ZERO, true)
	_audio.set_variation_seed(7)
	_canvas.tape.seed_value = 7
	_canvas._playing = true
	_canvas._waiting = false
	_audio.set_playing(true)
	await _seconds(0.4)
	_canvas._show_count()
	_check(_nodes() == 0 and _painting().history.is_empty() and _painting().undone.is_empty(), "En blanco" if _nodes() == 0 else "En blanco (%d %s %s)" % [_nodes(), _painting().history, _painting().undone])


## La obra y lo que tiene pedido el motor. Las capas no tienen orden: aquí van por su sitio en el motor.
func _state() -> Array:
	var pool := _painting().pool
	pool.layers.sort_custom(func(a: AudioLayer, b: AudioLayer) -> bool: return a.id < b.id)
	return bytes_to_var(var_to_bytes([_look_of(_painting(), false), _asked_of_engine()]))


## Los trazos que hay en el árbol, a la vista o no.
func _nodes() -> int:
	return _painting().get_node("Strokes").get_child_count()


func _hidden() -> int:
	return _painting().get_node("Strokes").get_children().filter(func(stroke: MusicalStroke) -> bool: return not stroke.visible).size()


## Deshace todo paso a paso y lo rehace: en cada paso, lo mismo que había al bajar.
func _down_and_up(label: String) -> void:
	var depth := _painting().history.size()
	var states := []
	for i in depth:
		states.append(_state())
		_canvas.undo()
		if i % 3 == 0: # Unas veces da tiempo a que se rehaga la malla y otras no
			await _frames(1)
	_check(_painting().is_blank() and _painting().undone.size() == depth and _audio.layers.is_empty() and _painting().pool.layers.is_empty(),
			"%s: deshecho del todo no queda nada, ni una capa en el motor (%d pasos)" % [label, depth])
	var wrong := 0
	for i in range(depth - 1, -1, -1):
		_canvas.redo()
		if i % 4 == 0:
			await _frames(1)
		var now := _state()
		if now[1] != states[i][1] or not _same_look(states[i][0], now[0]):
			wrong += 1
	_check(wrong == 0 and _painting().undone.is_empty(), "  y rehecho, cada paso es identico, tambien para el motor (%d distintos)" % wrong)


func _check_redo_steps() -> void:
	await _start_blank()
	_audio.beat = 0.0
	await _frames(2)
	await _paint_a_piece()
	await _frames(2)
	_check(_painting().undone.is_empty(), "Lo deshecho antes de seguir pintando ya no se puede rehacer")
	var kinds := {}
	for entry: Object in _painting().history:
		kinds["trazo" if entry is MusicalStroke else "forma" if entry is LandShape else "goma" if entry is Painting.Erasure else "toque" if entry is Painting.Muting else "matiz"] = true
	_check(kinds.size() == 5, "Una pieza con trazos, paisaje, goma, matices y algo apagado")
	await _down_and_up("La pieza")
	var takes: Array = _canvas.tape.takes.duplicate()
	var made := _look_of(_painting(), false)
	while not _painting().history.is_empty():
		_canvas.undo()
	while not _painting().undone.is_empty():
		_canvas.redo()
	_check(_canvas.tape.takes == takes, "La cinta queda igual, toma a toma y en su orden")
	_check(_same_look(made, _replay(_canvas.tape.reel({0: 64.0}))[-1]), "  y volver a verla da el mismo dibujo")

	# Un trazo borrado entero, la papelera de las dos capas y algo encima.
	await _pick(4)
	_line(Vector2(700, 80), Vector2(760, 90), 0.4, 6)
	await _click(_ui("EraseButton"))
	_line(Vector2(690, 80), Vector2(780, 90), 0.99, 10)
	await _click(_ui("EraseButton"))
	_check(_painting().history[-1] is Painting.Erasure and _painting().history[-1].strokes.size() == 1, "Un trazo borrado entero")
	_canvas.wipe()
	_canvas.wipe()
	_line(Vector2(200, 300), Vector2(800, 330), 0.6)
	await _down_and_up("Con la papelera")
	await _seconds(0.5)
	_check(_painting().strokes.size() == 1 and _painting().strokes[0].visible and _painting().strokes[0]._brightness == 1.0 and _hidden() == _nodes() - 1,
			"  y al final solo se ve lo ultimo")


## Lo deshecho espera callado, sin capa.
func _check_redo_sound() -> void:
	await _start_blank()
	var errors := _audio.errors
	await _pick(0)
	_line(Vector2(200, 200), Vector2(700, 220), 0.6)
	var stroke: MusicalStroke = _painting().strokes[0]
	var removed := _audio.removed
	_canvas.undo()
	_check(_audio.layers.is_empty() and _audio.removed == removed + 1 and _painting().pool.layers.is_empty(), "Deshacer un trazo apaga su capa en el motor y libera su sitio")
	var calls := [_audio.added, _audio.touched]
	await _seconds(0.5)
	_check(_audio.errors == errors and _audio.layers.is_empty() and [_audio.added, _audio.touched] == calls, "  mientras espera, nadie habla de ella con el motor")
	_check(not stroke.visible and _nodes() == 1, "  y el trazo solo es un nodo oculto")
	_canvas.redo()
	_check(_painting().strokes == [stroke] and _audio.layers.size() == 1 and _audio.added == calls[0] + 1, "Rehacer lo devuelve con su capa")
	await _seconds(0.5)
	_check(stroke.visible and stroke._brightness == 1.0, "  y vuelve a verse")

	# Dos en la misma capa: se va solo uno.
	_line(Vector2(210, 230), Vector2(690, 250), 0.6)
	var full: float = _audio.layers.values()[0].density
	_canvas.undo()
	_check(_audio.layers.size() == 1 and _audio.layers.values()[0].density < full, "Si compartia capa, sigue el otro, con menos densidad")
	_canvas.redo()
	_check(_audio.layers.size() == 1 and _audio.layers.values()[0].density == full, "  y al rehacerlo vuelve a florecer")

	# Con todo ocupado y luego deshecho, las doce capas quedan libres.
	for role in 5:
		await _pick(role)
		for x: float in [120.0, 560.0, 1000.0]:
			_line(Vector2(x, 60 + 110 * role), Vector2(x + 90, 70 + 110 * role), 0.6, 8)
	var busy := _audio.layers.size()
	while not _painting().history.is_empty():
		_canvas.undo()
	_check(busy == 12 and _audio.layers.is_empty(), "Doce capas deshechas dejan las doce libres")
	for i in 2: # El orden de siempre, tambien tras otra vuelta
		while not _painting().undone.is_empty():
			_canvas.redo()
		_check(_audio.layers.size() == 12 and _painting().strokes.size() == 17, "  y vuelven las doce")
		while i == 0 and not _painting().history.is_empty():
			_canvas.undo()

	# Los colores, los de ahora.
	_canvas.undo()
	stroke = _painting().undone[-1].entry
	var other: SceneLibrary.Biome = _canvas._biomes.values().filter(func(biome: SceneLibrary.Biome) -> bool: return biome != _brasas())[0]
	_canvas._dress(other, Vector2.ZERO)
	_canvas.redo()
	_check(stroke._flame == other.palette[stroke.pigment] and stroke._pigment == other.ink[stroke.pigment], "Rehecho tras cambiar de bioma, lleva los colores nuevos")
	_check(_audio.errors == errors, "  y ninguna orden invalida")


## Cuándo se suelta lo deshecho, y que no quede nada.
func _check_redo_forgets() -> void:
	await _start_blank()
	var land: CanvasBackground.Landscape = _painting().landscape
	var paint := func() -> void:
			await _pick(1)
			_line(Vector2(200, 200), Vector2(700, 220), 0.6)
			_line(Vector2(200, 420), Vector2(700, 440), 0.6)
			_canvas._set_land(true)
			_line(Vector2(300, 320), Vector2(700, 330), 0.6)
			_line(Vector2(300, 520), Vector2(700, 530), 0.6)
			_canvas._set_land(false)
	await paint.call()
	_canvas.undo()
	_canvas.undo()
	_canvas.undo()
	_check(_painting().undone.size() == 3 and _painting().strokes.size() == 1 and land.shapes.is_empty() and land._masks.size() == 2, "Tres pasos deshechos, a la espera")

	_button(Vector2(900, 300), true)
	_motion(Vector2(906, 300), 0.5)
	_button(Vector2(906, 300), false)
	await _click(_ui("EraseButton"))
	_line(Vector2(900, 100), Vector2(1000, 120), 0.4, 10)
	await _click(_ui("EraseButton"))
	await _click(_ui("ModeButton"))
	_line(Vector2(300, 205), Vector2(340, 240), 0.8, 10)
	await _frames(2)
	await _click(_ui("ModeButton"))
	_balance().level_changed.emit(1, 0.7)
	_balance().level_changed.emit(1, 1.0)
	_canvas._change_paper(Papers.GARDEN, 0, Vector2.ZERO)
	await _click(_ui("MirrorButton"))
	_canvas._fold = 1
	_check(_painting().undone.size() == 3, "Ni un roce, ni la goma en vacio, ni empujar, ni niveles, fondo o simetria se lo llevan")

	_button(Vector2(800, 300), true)
	for x in range(810, 900, 10):
		_motion(Vector2(x, 300), 0.6)
	_canvas.redo()
	_check(_painting().undone.size() == 3 and _painting().drawing != null, "Con un trazo a medias, Rehacer no hace nada")
	_canvas.undo()
	_button(Vector2(900, 300), false)
	_check(_painting().undone.size() == 3 and _painting().drawing == null and _painting().strokes.size() == 1, "  y Deshacer retira solo ese, que no cuenta")

	var news := {
		"un trazo": func() -> void: _line(Vector2(800, 100), Vector2(1000, 120), 0.6),
		"una forma": func() -> void:
			_canvas._set_land(true)
			_line(Vector2(800, 100), Vector2(1000, 120), 0.6)
			_canvas._set_land(false),
		"la goma": func() -> void:
			await _click(_ui("EraseButton"))
			_line(Vector2(440, 150), Vector2(440, 270), 0.4, 10)
			await _click(_ui("EraseButton")),
		"un matiz": func() -> void:
			_canvas._set_shades(true)
			_line(Vector2(300, 205), Vector2(500, 210), 0.8, 10)
			_canvas._set_shades(false),
		"la papelera": func() -> void: _canvas.wipe(),
	}
	for what: String in news:
		await _start_blank()
		await paint.call()
		_canvas.undo()
		_canvas.undo()
		_canvas.undo()
		await news[what].call()
		var kept := _painting().strokes.size() + (1 if what == "la papelera" else 0) # Los borrados, que aún puede devolver Deshacer
		await _seconds(0.4)
		_check(_painting().undone.is_empty() and _nodes() == kept and land._masks.size() == land.shapes.size() and _canvas.tape._undone.is_empty(),
				"Con %s se vacia la pila y se liberan sus nodos y mascaras (%d y %d)" % [what, _nodes(), land._masks.size()])
		var state := _state()
		_canvas.redo()
		_check(_state() == state, "  y Rehacer ya no hace nada")

	# Una forma deshecha cuando cambia el tamaño de la ventana.
	await _start_blank()
	_canvas._set_land(true)
	await _click(_ui("Tools").get_child(LandShape.Tool.HILL))
	_line(Vector2(300, 320), Vector2(700, 330), 0.6)
	_canvas.undo()
	await _resize_to(Vector2i(900, 900))
	_canvas.redo()
	await _frames(2)
	var hill := land.shapes[0] if land.shapes.size() == 1 else null
	_check(hill != null and hill.area(_painting().view).end.y >= _painting().view.end.y - 0.01 and _painting().canvas == Vector2(SIZE),
			"Una colina rehecha en otra ventana llega hasta el borde de abajo")
	await _resize_to(SIZE)


func _check_redo_tape() -> void:
	# Un cambio de nivel posterior no puede llevarse el que había antes de un gesto que aún puede volver.
	var tape := _new_tape()
	tape.advance(0.0, 1.0, true)
	tape.set_level(1, 0.5)
	var first := _record(tape, 1.0, 1.0, true)
	tape.set_level(1, 0.6)
	var second := _record(tape, 2.2, 0.5)
	var recorded := tape.takes.duplicate()
	tape.undo(second)
	tape.undo(first)
	tape.set_level(1, 0.7)
	tape.set_level(1, 0.8)
	var after: Tape.Take = tape.takes[-1]
	tape.redo(first)
	tape.redo(second)
	_check(recorded.size() == 4 and tape.takes == recorded + [after], "Una toma rehecha vuelve a su sitio, entre los mismos niveles")
	tape.undo(second)
	tape.redo(first)
	_check(tape.takes == recorded.slice(0, 3) + [after], "  y solo si es la ultima deshecha")
	tape.forget_undone()
	tape.redo(second)
	_check(tape.takes.size() == 4, "  y no se ha soltado")

	# Con otro fondo entre medias: la goma se repite con el que tenía.
	await _start_blank()
	_audio.beat = 0.0
	await _frames(2)
	await _pick(1)
	_line(Vector2(200, 300), Vector2(700, 340), 0.6)
	_audio.beat += 1.0
	await _frames(1)
	await _click(_ui("EraseButton"))
	_line(Vector2(440, 250), Vector2(440, 390), 0.4, 10)
	await _click(_ui("EraseButton"))
	_canvas.undo()
	_audio.beat += 1.0
	await _frames(1)
	_canvas._change_paper(Papers.GARDEN, 0, Vector2(300, 300))
	_canvas.redo()
	_audio.beat += 1.0
	await _frames(1)
	_check(_same_look(_look_of(_painting(), false), _replay(_canvas.tape.reel({0: 64.0}))[-1]), "Rehecho con otro fondo, volver a verla da lo mismo")


func _check_redo_works() -> void:
	await _start_blank()
	_keeper().folder = _works()
	_keeper().turn_over()
	await _pick(0)
	_line(Vector2(200, 200), Vector2(700, 220), 0.6)
	_keeper().flush(true)
	var first := _keeper()._path
	_canvas.wipe()
	_line(Vector2(200, 500), Vector2(700, 520), 0.6)
	_line(Vector2(200, 100), Vector2(700, 120), 0.6)
	_keeper().flush(true)
	var second := _keeper()._path
	for i in 3:
		_canvas.undo()
	_keeper().flush(true)
	_check(_keeper()._path == first and _painting().undone.size() == 3, "Deshecha la papelera, vuelve la primera obra")
	_line_level(0.6)
	_canvas.redo()
	_keeper().flush(true)
	_check(_painting().is_blank() and (WorkFile.read(first) as WorkFile).state.strokes.size() == 1 and is_equal_approx((WorkFile.read(first) as WorkFile).state.levels[0], 0.6),
			"Rehacer la papelera no toca la obra guardada, que conserva lo ultimo que se le hizo")
	_canvas.redo()
	_canvas.redo()
	_keeper().flush(true)
	_check(_files().size() == 2 and _keeper()._path == second and (WorkFile.read(second) as WorkFile).state.strokes.size() == 2, "  y lo de despues sigue en su archivo")

	# Cambiar de obra.
	_canvas.undo()
	_keeper().flush(true)
	_check(_painting().undone.size() == 1 and _canvas.open_work(first) and _painting().undone.is_empty() and _canvas.tape._undone.is_empty(), "Abrir otra obra vacia la pila")
	await _seconds(0.4)
	_check(_nodes() == 1 and _painting().strokes.size() == 1, "  sin dejar nodos ocultos (%d)" % _nodes())
	_line(Vector2(300, 400), Vector2(800, 420), 0.6)
	_canvas.undo()
	_check(_painting().undone.size() == 1 and _canvas._start_anew() and _painting().undone.is_empty(), "Un lienzo nuevo desde la portada, tambien")
	await _seconds(0.4)
	_check(_nodes() == 0 and _painting().is_blank() and _audio.layers.is_empty(), "  y no queda nada")
	_keeper().folder = ""
	_remove_works()
	_balance().even()


## Un cambio en Equilibrio, como si se arrastrara la mancha del cello.
func _line_level(level: float) -> void:
	var levels := _balance().levels.duplicate()
	levels[0] = level
	_balance().levels = levels
	_balance().level_changed.emit(0, level)


func _check_redo_buttons() -> void:
	await _start_blank()
	var button: IconButton = _ui("RedoButton")
	_check(button.disabled and button.icon_kind == IconButton.Icon.REDO, "Sin nada que rehacer, el boton esta apagado")
	await _pick(1)
	_line(Vector2(200, 200), Vector2(700, 220), 0.6)
	_check(button.disabled, "  tambien tras pintar")
	await _click(_ui("UndoButton"))
	_check(not button.disabled and _painting().strokes.is_empty(), "Tras Deshacer se enciende")
	await _shot("80_rehacer")
	await _click(button)
	_check(button.disabled and _painting().strokes.size() == 1 and not _ui("UndoButton").disabled, "  y devuelve el trazo, sin pintar debajo")
	_key(KEY_Z, true, true)
	_check(_painting().strokes.is_empty(), "Ctrl+Z deshace")
	_key(KEY_Z, true, true, true)
	_check(_painting().strokes.size() == 1, "  Ctrl+Mayus+Z rehace")
	_key(KEY_Z, true, true)
	_key(KEY_Y, true, true)
	_check(_painting().strokes.size() == 1 and _painting().undone.is_empty(), "  y Ctrl+Y tambien")
	_key(KEY_Z, true, true)
	_key(KEY_Y, true)
	_check(_painting().strokes.is_empty(), "  pero no la Y sola")
	var bar: Control = _canvas.get_node("%Toolbar")
	var widest := 0.0
	for mode in 3:
		_canvas._set_land(mode == 1)
		if mode == 2:
			_canvas._set_shades(true)
		await _frames(2)
		widest = maxf(widest, bar.size.x)
	_check(widest <= SIZE.x - 24, "La barra cabe en la pantalla en sus tres modos (%.0f px)" % widest)
	_canvas._set_shades(false)
	await _start_blank()


# --- La cinta ------------------------------------------------------------------------


## Un trazo de `length` beats en una cinta suelta, con la música en marcha.
func _record(tape: Tape, clock: float, length := 2.0, blank := false) -> RefCounted:
	var made := RefCounted.new()
	tape.advance(0.0, clock, true)
	tape.begin(Tape.Kind.STROKE, blank, {})
	for i in 5:
		tape.advance(0.0, clock + length * i / 4, true)
		tape.sample(Vector2(i, 0), 0.5)
	tape.close(made)
	return made


func _new_tape() -> Tape:
	var tape := Tape.new()
	tape.advance(0.0, 0.0, true)
	return tape


func _check_tape_pauses() -> void:
	var tape := _new_tape()
	var starts := [1.5, 5.0, 66.25, 70.25, 301.0]
	var kept := [] # Mientras vivan, sus identificadores no se repiten
	for clock: float in starts:
		kept.append(_record(tape, clock, 2.0, clock == 1.5))
	var reel := tape.reel({0: 64.0})
	var longest := 0.0
	var in_time := true
	for i in reel.takes.size():
		in_time = in_time and is_equal_approx(fposmod(reel.takes[i].start, 4.0), fposmod(starts[i], 4.0))
		if i > 0:
			longest = maxf(longest, reel.takes[i].start - reel.takes[i - 1].end)
	_check(reel.takes.size() == 5 and longest <= 4.0001, "Entre dos trazos, como mucho un compas (%.2f beats)" % longest)
	_check(in_time, "  y cada uno entra en su mismo punto del compas")
	_check(is_equal_approx(reel.takes[0].start, 1.5) and is_equal_approx(reel.takes[1].start, 5.0), "Una pausa corta no se toca")
	_check(reel.takes.all(func(take: Tape.Take) -> bool: return is_equal_approx(take.end - take.start, 2.0)), "Cada trazo conserva su paso")
	_check(is_equal_approx(tape.takes[4].start, 301.0), "La cinta sigue como estaba")
	_check(is_equal_approx(reel.beats, 64.0) and reel.beats - reel.takes[-1].end >= 16.0, "Dura una vuelta entera, con cuatro compases de obra terminada")
	for i in 12:
		kept.append(_record(tape, 310.0 + 4.0 * i, 2.0))
	reel = tape.reel({0: 64.0})
	_check(reel.beats == 128.0, "Con mas trazos, otra vuelta (%.0f beats hasta el ultimo)" % reel.takes[-1].end)

	# El lápiz apoyado y quieto diez compases.
	tape = _new_tape()
	tape.begin(Tape.Kind.STROKE, true, {})
	tape.sample(Vector2.ZERO, 0.5)
	tape.advance(0.0, 41.0, true)
	tape.sample(Vector2.ONE, 0.5)
	tape.close(tape)
	_check(is_equal_approx(tape.reel({}).takes[0].end, 1.0), "Un lapiz quieto tambien es un rato muerto")

	# En pausa el tiempo corre al paso de la escena, y al volver se espera a la música.
	tape = _new_tape()
	kept.append(_record(tape, 2.0, 1.0, true))
	tape.bpm = 60.0
	for i in 100:
		tape.advance(0.1, 3.0, false)
	_check(is_equal_approx(tape.beat, 13.0), "En pausa cuenta el tiempo (%.2f)" % tape.beat)
	tape.advance(0.1, 3.0, true)
	tape.advance(0.1, 3.25, true)
	_check(is_equal_approx(fposmod(tape.beat, 4.0), 3.25), "  y al volver encaja en el compas (%.2f)" % tape.beat)


func _check_tape_start() -> void:
	var tape := _new_tape()
	var kept := [_record(tape, 1.0, 1.0, true)]
	tape.set_level(2, 0.5)
	tape.change_paper(3, 1, Vector2.ZERO)
	tape.advance(0.0, 20.0, true)
	var wiped := RefCounted.new()
	tape.begin(Tape.Kind.WIPE, false, {land = false})
	tape.close(wiped)
	kept.append(_record(tape, 30.0, 1.0, true))
	var reel := tape.reel({})
	_check(reel.takes.size() == 1 and is_equal_approx(reel.takes[0].start, 2.0), "Empieza en el ultimo lienzo en blanco, en su punto del compas")
	_check(reel.opening.levels[2] == 0.5 and reel.opening.paper == 3 and reel.opening.tint == 1, "  con los niveles y el fondo de entonces")
	tape.undo(kept[1])
	tape.undo(wiped)
	_check(tape.reel({}).takes.map(func(take: Tape.Take) -> int: return take.kind) == [Tape.Kind.STROKE, Tape.Kind.LEVEL, Tape.Kind.PAPER],
			"Deshacer la papelera recupera el principio de antes")
	tape.forget_drawing()
	_check(tape.is_empty() and tape.takes.size() == 2, "Empezar de cero conserva los niveles y el fondo")


func _check_tape_scenes() -> void:
	var tape := _new_tape()
	var kept := [_record(tape, 1.0, 1.0, true)]
	tape.advance(0.0, 40.5, true)
	tape.ask_scene(1) # Se arrepiente
	tape.advance(0.0, 41.5, true)
	tape.ask_scene(2)
	tape.advance(0.0, 44.0, true)
	tape.enter_scene(2, 90.0)
	kept.append(_record(tape, 63.0, 1.0))
	tape.undo(kept[1])
	kept.append(_record(tape, 83.0, 1.0))
	var reel := tape.reel({0: 64.0, 2: 48.0})
	var kinds := reel.takes.map(func(take: Tape.Take) -> int: return take.kind)
	_check(kinds == [Tape.Kind.STROKE, Tape.Kind.ASK_SCENE, Tape.Kind.ENTER_SCENE, Tape.Kind.STROKE] and reel.takes[1].settings.scene == 2,
			"Una escena que no llego a entrar no se repite; Deshacer no toca la que entro")
	var ask := reel.takes[1].start
	var enter := reel.takes[2].start
	_check(is_zero_approx(fposmod(enter + 0.001, 4.0) - 0.001) and enter - ask < 4.0 and enter <= reel.takes[3].start,
			"  y entra en su compas, antes del trazo que vino despues (%.1f, %.1f, %.1f)" % [ask, enter, reel.takes[3].start])
	_check(is_equal_approx(fposmod(reel.beats - enter, 48.0), 0.0), "Acaba al final de una vuelta de la escena que suena")
	tape = _new_tape()
	tape.ask_scene(3)
	tape.advance(0.0, 1.0, true)
	kept.append(_record(tape, 1.0, 1.0, true))
	tape.advance(0.0, 4.0, true)
	tape.enter_scene(3, 90.0)
	reel = tape.reel({})
	_check(reel.opening.scene == 0 and reel.takes[0].kind == Tape.Kind.ASK_SCENE and is_equal_approx(reel.takes[0].start, 1.0),
			"Una escena pedida antes de pintar, y que entra despues, no se pierde")


## Los gestos de verdad, desde el lápiz y la barra.
func _check_tape_records() -> void:
	var tape: Tape = _canvas.tape
	var count := func(kind: Tape.Kind) -> int: return tape.takes.filter(func(take: Tape.Take) -> bool: return take.kind == kind).size()
	_check(tape.is_empty() and tape.seed_value == 7, "Sin pintar, la cinta esta vacia y conoce la semilla del motor")
	await _pick(1)
	_button(Vector2(300, 300), true)
	_motion(Vector2(308, 300), 0.5)
	_button(Vector2(308, 300), false)
	_check(tape.is_empty(), "Un roce no se graba")
	_line(Vector2(200, 300), Vector2(700, 340), 0.6)
	var take: Tape.Take = tape.takes[-1]
	_check(take.kind == Tape.Kind.STROKE and take.from_blank and take.points.size() == 41 and take.settings.brush == 1 and take.settings.pigment == 6
			and absf(take.pressures[20] - 0.6) < 0.01 and take.sound_at == take.start, "Un trazo guarda su herramienta, su color y todas las muestras del lapiz")

	var balance: BalanceSheet = _canvas.get_node("%BalanceSheet")
	var before: int = count.call(Tape.Kind.LEVEL) # Los de otros grupos
	for i in 60:
		balance.level_changed.emit(1, 1.0 - 0.01 * i)
		if i % 20 == 0:
			balance.level_changed.emit(3, 0.9 - 0.01 * i)
			await _frames(1)
	var levels := tape.takes.filter(func(each: Tape.Take) -> bool: return each.kind == Tape.Kind.LEVEL).slice(before)
	_check(levels.size() == 2 and levels.any(func(each: Tape.Take) -> bool: return each.settings.role == 1 and is_equal_approx(each.settings.level, 0.41)),
			"Arrastrar dos manchas de Equilibrio son dos cambios, los ultimos")

	_line(Vector2(200, 450), Vector2(700, 450), 0.6)
	balance.level_changed.emit(1, 0.8)
	_canvas.undo()
	_check(count.call(Tape.Kind.STROKE) == 1 and count.call(Tape.Kind.LEVEL) == before + 3 and tape.takes[-1].settings.level == 0.8,
			"Deshacer se lleva el ultimo trazo, no el nivel que vino despues")
	balance.level_changed.emit(1, 1.0)
	balance.level_changed.emit(3, 1.0)

	await _click(_ui("EraseButton"))
	_line(Vector2(440, 250), Vector2(440, 390), 0.4, 10)
	_check(count.call(Tape.Kind.ERASE) == 1, "La goma se graba")
	_line(Vector2(900, 550), Vector2(1000, 600), 0.4, 10)
	_check(count.call(Tape.Kind.ERASE) == 1, "  solo si se lleva algo")
	_canvas.undo()
	_check(count.call(Tape.Kind.ERASE) == 0 and count.call(Tape.Kind.STROKE) == 1, "  y Deshacer la retira")
	await _click(_ui("ShadesButton"))
	_line(Vector2(300, 300), Vector2(500, 330), 0.8, 20)
	_check(count.call(Tape.Kind.SHADE) == 1, "Un matiz tambien")
	_canvas.undo()
	_check(count.call(Tape.Kind.SHADE) == 0, "  y se deshace")
	await _click(_ui("ShadesButton"))
	await _click(_ui("ClearButton"))
	_check(count.call(Tape.Kind.WIPE) == 1, "La papelera")
	_canvas.undo()
	_check(count.call(Tape.Kind.WIPE) == 0 and _painting().strokes.size() == 1, "  y se deshace")
	_canvas.clear()
	_check(tape.is_empty(), "Al empezar de cero, la cinta tambien")


## Pinta un poco de todo, moviendo la música a la vez.
func _paint_a_piece() -> void:
	var draw := func(from: Vector2, to: Vector2, pressure: float) -> void:
		_button(from, true)
		for i in range(1, 31):
			_motion(from.lerp(to, i / 30.0) + Vector2(0, 24 * sin(i * 0.4)), pressure * (0.6 + 0.4 * sin(i * 0.2)))
			if i % 3 == 0:
				_audio.beat += 0.1
				await _frames(1)
		_button(to, false)
		_audio.beat += 1.0
		await _frames(1)
	_canvas._nibs = [Brushes.Nib.THICK, Brushes.Nib.NORMAL, Brushes.Nib.FINE, Brushes.Nib.NORMAL] as Array[Brushes.Nib] # La goma corta el grueso
	await _pick(0)
	await draw.call(Vector2(150, 540), Vector2(900, 560), 0.8)
	await _pick(3)
	await draw.call(Vector2(200, 160), Vector2(500, 200), 0.6)
	await draw.call(Vector2(240, 190), Vector2(480, 240), 0.5) # Se une al anterior
	await draw.call(Vector2(900, 100), Vector2(1000, 300), 0.5)
	_canvas.undo()
	_audio.beat += 50.0 # A pensar
	await _frames(1)
	_canvas._fold = 4
	await _pick(1)
	await draw.call(Vector2(650, 200), Vector2(850, 280), 0.7)
	_canvas._fold = 1
	_canvas._touches[Brushes.DROPS] = Brushes.Touch.PLUCK # Un barrido, que la goma corta después, y un toque
	await _pick(4)
	await draw.call(Vector2(420, 560), Vector2(620, 420), 0.7)
	_button(Vector2(980, 420), true)
	_audio.beat += 0.1
	await _frames(1)
	_button(Vector2(980, 420), false)
	_canvas._touches[Brushes.DROPS] = Brushes.Touch.LOOP
	_canvas._touches[Brushes.WATERCOLOR] = Brushes.Touch.BOW # Un arco de viola, que la goma también corta
	await _pick(1)
	await draw.call(Vector2(440, 590), Vector2(760, 500), 0.6)
	_canvas._touches[Brushes.WATERCOLOR] = Brushes.Touch.LOOP
	_canvas._touches[Brushes.PENCIL] = Brushes.Touch.BOW # Y un soplo, que corta la primera
	await _pick(3)
	await draw.call(Vector2(240, 350), Vector2(420, 330), 0.7)
	_canvas._touches[Brushes.PENCIL] = Brushes.Touch.LOOP
	_canvas._set_land(true)
	await draw.call(Vector2(100, 400), Vector2(1000, 420), 0.7)
	_canvas._tool = LandShape.Tool.GRAPHITE
	_canvas._graphite_nib = Brushes.Nib.THICK
	_canvas._fold = 2
	await draw.call(Vector2(150, 330), Vector2(500, 360), 0.7)
	_canvas._fold = 1
	_canvas._tool = LandShape.Tool.HILL # Por detrás de lo anterior
	await draw.call(Vector2(60, 470), Vector2(1050, 440), 0.6)
	_canvas._tool = LandShape.Tool.GRAPHITE
	_canvas._graphite_nib = Brushes.Nib.NORMAL
	await draw.call(Vector2(700, 90), Vector2(860, 60), 0.4)
	await _click(_ui("EraseButton"))
	await draw.call(Vector2(300, 280), Vector2(330, 400), 0.4)
	await _click(_ui("EraseButton"))
	_canvas._tool = LandShape.Tool.BLOT
	_canvas._set_land(false)
	_canvas._set_shades(true)
	await draw.call(Vector2(200, 170), Vector2(420, 200), 0.8)
	_canvas._set_shades(false)
	await _click(_ui("EraseButton"))
	await draw.call(Vector2(500, 480), Vector2(500, 600), 0.5)
	await _click(_ui("EraseButton"))
	await _click(_ui("ModeButton"))
	await draw.call(Vector2(400, 540), Vector2(460, 500), 0.8)
	for i: int in [1, 3, 3]: # Apaga las dos del arpa, y la viola, que vuelve a encenderse
		_tap(_painting().strokes[i].points[12])
		_audio.beat += 0.5
		await _frames(1)
	await _click(_ui("ModeButton"))
	_canvas.get_node("%BalanceSheet").level_changed.emit(2, 0.5)
	_canvas._change_paper(Papers.GARDEN, 0, Vector2(300, 300))
	_canvas._nibs.fill(Brushes.Nib.NORMAL)
	_canvas._show_brush()


## Todo lo que define cómo ha quedado una obra y qué está pidiendo al motor.
func _look_of(painting: Painting, moving: bool) -> Array:
	var look := [painting.background.paper, painting.history.size()]
	for stroke in painting.strokes:
		look.append([stroke.points, stroke.pressures, stroke.gone, stroke.shades, stroke.grain, stroke.copies, stroke.role, stroke.pigment, stroke.layer_id, stroke.mask(), stroke.nib, stroke.medium, stroke.bow, stroke.muted])
	if painting.drawing != null:
		look.append([painting.drawing.points, painting.drawing.pressures])
	for shape in painting.landscape.shapes:
		look.append([shape.tool, shape.color, shape.points, shape.seed_value, shape.pressures, shape.copies])
		if shape is GraphiteLine:
			look[-1].append_array([shape.nib, shape.gone, shape._vertices, shape._ends])
	for layer in painting.pool.layers:
		look.append([layer.id, layer.role, layer.shape() if layer.gesture != null else [], layer.mask(), layer.strokes.size()])
		if moving:
			look.append([layer.pan, layer.modulation.expression, layer.modulation.opening, layer.modulation.sends, layer.activity()])
	if moving:
		look.append_array([painting.field.strength, painting.field.position, painting.background.wave, painting.background.hour, painting._seconds,
				painting.stroke_material.get_shader_parameter("beat_pulse")])
	return bytes_to_var(var_to_bytes(look)) # Una copia: si no, seguiría cambiando con la obra


## La repite en una obra aparte, con su propio puente, a paso fijo. Devuelve cómo estaba a mitad y al final.
var _replayed_cues := [] # Lo que ha pedido la última repetición sobre los tramos (FakeAudioBridge.cue_orders)


func _replay(reel: Reel) -> Array:
	var stage := SubViewport.new()
	stage.size = SIZE
	stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var painting: Painting = load("res://scenes/painting.tscn").instantiate()
	var bridge := FakeAudioBridge.new()
	bridge.scenes = _audio.scenes
	bridge.playing = true
	stage.add_child(bridge)
	painting.audio = bridge
	root.add_child(stage)
	stage.add_child(painting)
	painting.home = _brasas()
	painting.background._clock = 100.0
	reel.open(painting)
	var looks := []
	var steps := ceili(reel.beats * 15.0) # A 120 BPM y 30 fotogramas por segundo
	for step in steps + 1:
		bridge.beat = step / 15.0
		bridge.section = int(fposmod(bridge.beat, 64.0) >= 32.0)
		bridge.levels.fill(0.1 * fposmod(bridge.beat, 1.0))
		reel.play_to(painting, bridge.beat)
		painting.advance(1.0 / 30.0)
		painting.show_sound(1.0 / 30.0)
		if step % 40 == 7:
			looks.append(_look_of(painting, true))
	looks.append(_look_of(painting, false))
	_replayed_cues = bridge.cue_orders
	_check(bridge.errors == 0 and reel.is_over(), "La repeticion llega al final sin ordenes invalidas")
	stage.free()
	return looks


## Dice también en qué se diferencian.
func _same_look(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		print("       distinto: %d partes / %d" % [a.size(), b.size()])
		return false
	for i in a.size():
		if a[i] == b[i]:
			continue
		if a[i] is not Array:
			print("       distinto: parte %d: %s  /  %s" % [i, a[i], b[i]])
		for part in a[i].size() if a[i] is Array else 0:
			if a[i][part] != b[i][part]:
				print("       distinto: parte %d, dato %d: %s  /  %s" % [i, part, a[i][part], b[i][part]])
		return false
	return true


func _check_tape_replays() -> void:
	_audio.beat = 0.0
	await _frames(2)
	await _paint_a_piece()
	var before := _look_of(_painting(), false)
	var reel: Reel = _canvas.tape.reel({0: 64.0})
	var first := _replay(reel)
	var again := _replay(_canvas.tape.reel({0: 64.0}))
	var made := _look_of(_painting(), false)
	var same := _same_look(made, first[-1])
	_check(same and made.size() > 8, "Repetida en una obra vacia queda el mismo dibujo, con las mismas capas (%d partes)" % made.size())
	_check(first == again, "Dos repeticiones a paso fijo son identicas en todo momento, tambien los fundidos y la luz (%d momentos)" % first.size())
	_check(before == made, "  y el lienzo no se entera")
	_check(first[0].size() < first[3].size() and first[3].size() < first[-3].size(), "Se dibuja poco a poco")
	_painting().background.show_paper(_brasas().paper, 0, Vector2.ZERO, true)
	_canvas.clear()
	_canvas.clear()
	_audio.beat = 0.0


## Cada criatura, con su dibujo en el centro del botón y sin salirse de la barra.
func _check_centred(bar: Toolbar) -> void:
	var worst := 0.0
	var button: Control = _ui("ScenesButton")
	for biome: SceneLibrary.Biome in _canvas._biomes.values():
		var card := Toolbar.SceneCard.new()
		card.setup(biome, null)
		card.set_zoom(Toolbar.CREATURE_ZOOM)
		card.is_active = true
		card.position = 0.5 * (button.size - card.size)
		button.add_child(card)
		for i in 60:
			card.animate(1.0 / 60.0, -1.0, 0.0)
		var creature := card._creature
		var sheet := creature._sheet.get_image()
		if sheet != null and not sheet.is_empty():
			if sheet.is_compressed():
				sheet.decompress()
			var frame := sheet.get_region(Rect2i(Vector2i(4, 1) * 384, Vector2i(384, 384)))
			for y in 384: # La sombra no cuenta
				for x in 384:
					if frame.get_pixel(x, y).a < 0.75:
						frame.set_pixel(x, y, Color.TRANSPARENT)
			var used := Rect2(frame.get_used_rect())
			var middle := card.position + creature.position + (used.get_center() / 384.0 - Vector2(0.5, 0.5)) * 3.0 * creature.unit
			worst = maxf(worst, (middle - 0.5 * button.size).length())
		card.free()
	_check(worst < 4.0, "  Todas las criaturas quedan centradas en su boton (%.1f px)" % worst)


# --- Volver a ver ----------------------------------------------------------------------


func _replayer() -> Replay:
	return _canvas.get_node("Replay")


func _timeline() -> TimelineStrip:
	return _canvas.get_node("%TimelineStrip")


func _near_color(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) < 0.02


## Lleva el lápiz, ya apoyado en la tira, a un momento de la pieza, y espera a que el dibujo llegue.
func _drag_to(seconds: float) -> void:
	var track: Control = _timeline().get_node("%Track")
	_motion(track.global_position + Vector2(_timeline().x_at(seconds), 30.0), 0.5)
	await _frames(1)
	for i in 200:
		await _frames(1)
		if _replayer().has_arrived:
			return


func _check_replay() -> void:
	# Los grupos anteriores dejan cosas que deshacer, y el último empuje aún puede estar apagándose.
	_painting().clear(false)
	_painting().clear(true)
	_painting().show_paper(_brasas().paper, 0, Vector2.ZERO, true) # Por la obra, que lo graba: de noche los matices se miden distinto
	while _painting().field.strength > 0.0:
		await _frames(1)
	var button: IconButton = _ui("ReplayButton")
	await _frames(2)
	_check(button.disabled, "Sin nada pintado, 'Volver a ver' esta apagado")
	_audio.beat = 0.0
	await _paint_a_piece()
	await _frames(2)
	_check(not button.disabled, "  y con un trazo se enciende")
	var bar: Rect2 = _canvas.get_node("%Toolbar").get_global_rect()
	_check(bar.position.x >= 0.0 and bar.end.x <= SIZE.x, "La barra sigue cabiendo a lo ancho (%.0f de %d px)" % [bar.size.x, SIZE.x])
	var takes: int = _canvas.tape.takes.size()
	var orders := [_audio.added, _audio.removed, _audio.touched, _audio.beat, _audio.playing]

	await _click(button)
	var replay := _replayer()
	var strip := _timeline()
	var asleep := _look_of(_painting(), true)
	_check(replay.is_open and strip.visible and not _canvas.get_node("%Toolbar").visible, "La tira ocupa el sitio de la barra")
	_check(_audio.replaying, "  y el motor en vivo calla desde el primer momento")
	var frames := 0
	while not replay.is_ready and frames < 600:
		await _frames(1)
		frames += 1
	_check(replay.is_ready and replay.playing and _audio.replay_playing and replay._score.errors == 0, "Escrita la partitura, empieza a sonar (%d fotogramas)" % frames)
	var reel: Reel = _canvas.tape.reel({0: 64.0})
	var inked := reel.takes.filter(func(take: Tape.Take) -> bool: return not take.is_setting())
	_check(replay.dabs.size() == inked.size() and is_equal_approx(replay.duration, 0.5 * reel.beats + 4.0), "Una mancha por gesto (%d), y dura la pieza y su cola (%.1f s)" % [replay.dabs.size(), replay.duration])
	var dab := replay.dabs[1] # El segundo trazo, a lápiz y arriba
	var biome := _painting().dressed()
	_check(_near_color(strip.color_of(dab), (biome.palette if strip.night > 0.5 else biome.ink)[_painting().strokes[1].pigment]) and absf(dab.heights[0] - 160.0 / SIZE.y) < 0.02 and dab.mark == 3
			and replay.dabs[0].heights[0] > 0.8, "  de su color y a la altura en que se pinto")
	_check(replay.turns.size() == 1 and absf(replay.turns[0] - 16.0) < 0.05, "  y la tira sabe donde empieza la B (%s)" % [replay.turns])
	await _seconds(0.5)
	_check(not _painting().visible and replay._view.modulate.a == 1.0, "El lienzo vivo duerme debajo")
	_check(replay.time > 0.3 and absf(replay._deaf.beat - 2.0 * replay.time) < 1e-6, "El sonido lleva el reloj del dibujo")
	var hint: Control = _canvas.get_node("%Hint")
	var plain := true
	for control: Control in strip._hints:
		_hover(control)
		await _seconds(0.7)
		var box := hint.get_global_rect()
		plain = plain and hint.visible and Rect2(Vector2.ZERO, SIZE).encloses(box) and box.end.y < strip.get_global_rect().position.y
		plain = plain and hint.get_node("%Name").text == strip.hint_of(control)[0] and strip.hint_of(control)[1].length() < 80
	_check(plain and strip._hints.size() == 5, "Cada boton de la tira, y la tira, se explican")
	await _shot("rep_1_tira")

	# Recorrerla con el lápiz: primero hacia delante y luego a saltos.
	var track: Control = strip.get_node("%Track")
	_button(track.global_position + Vector2(strip.x_at(0.0), 30.0), true)
	var moments := [0.3, 1.0, 2.2, 3.1, 4.4, 5.6, 7.0, 8.3, 9.5, 11.0, 13.0, 20.0]
	var looks := {}
	for moment: float in moments:
		await _drag_to(moment)
		looks[moment] = _look_of(replay.painting, false)
	var fuller := 0
	for i in range(1, moments.size()):
		fuller += int(looks[moments[i]].size() > looks[moments[i - 1]].size())
	_check(replay.is_dragging() and fuller >= 4 and looks[20.0].size() == _look_of(_painting(), false).size(), "Arrastrar el lapiz recorre la pieza, que se pinta poco a poco")
	var wrong := []
	for moment: float in [8.3, 1.0, 20.0, 0.3, 11.0, 5.6, 5.6, 4.4, 3.1, 13.0, 2.2, 9.5, 7.0]:
		await _drag_to(moment)
		if not _same_look(_look_of(replay.painting, false), looks[moment]):
			wrong.append(moment)
	_check(wrong.is_empty(), "Adelante y atras, cada momento es siempre el mismo dibujo %s" % [wrong])
	_audio.seeks.clear()
	for i in 40:
		_motion(track.global_position + Vector2(strip.x_at(4.0 + 0.05 * i), 30.0), 0.5)
		await _frames(1)
	_check(not _audio.seeks.is_empty() and _audio.replay_playing and absf(replay.time - 5.95) < 0.1, "  y el sonido lo sigue a saltos (%d en 40 fotogramas)" % _audio.seeks.size())
	await _seconds(0.3)
	_check(not _audio.replay_playing, "Con el lapiz quieto, calla")
	await _drag_to(6.0)
	_button(track.global_position + Vector2(strip.x_at(6.0), 30.0), false)
	await _frames(2)
	_check(not replay.is_dragging() and _audio.replay_playing and absf(replay.time - 6.0) < 0.3, "Al soltar sigue desde ahi")
	await _click(strip.get_node("%PlayButton"))
	_check(not replay.playing and not _audio.replay_playing, "La pausa la deja en ese momento")
	await _click(strip.get_node("%SoundButton"))
	_check(_audio.muted, "El altavoz sigue mandando")
	await _click(strip.get_node("%SoundButton"))
	_audio.replay_time = replay.duration
	await _click(strip.get_node("%PlayButton"))
	await _frames(2)
	_check(replay.playing and replay.time < 0.5, "Desde el final, vuelve a empezar")
	_audio.replay_time = replay.duration
	await _frames(3)
	_check(not replay.playing, "Al acabar se queda en el dibujo terminado")

	# Nada de lo que se haga aquí toca el lienzo.
	_line(Vector2(200, 300), Vector2(600, 300), 0.6)
	_key(KEY_Z, true, true)
	_key(KEY_ESCAPE, true)
	_check(_painting().visible and _look_of(_painting(), true) == asleep, "Al volver, el dibujo esta exactamente como estaba")
	await _frames(2)
	_check(not replay.is_open and not strip.visible and _canvas.get_node("%Toolbar").visible and not _audio.replaying, "Escape vuelve al lienzo")
	_check([_audio.added, _audio.removed, _audio.touched, _audio.beat, _audio.playing] == orders and _canvas.tape.takes.size() == takes,
			"  sin una sola orden al motor en vivo ni una toma de mas")
	await _seconds(0.4)
	_check(replay.painting == null and replay.get_child_count() <= 3, "La repeticion no deja nada detras (%d)" % replay.get_child_count())
	await _click(button)
	await _frames(2)
	await _click(strip.get_node("%BackButton"))
	_check(not replay.is_open, "Cerrarla sin esperar a que este escrita tampoco deja nada a medias")
	await _seconds(0.4)


func _check_film() -> void:
	var replay := _replayer()
	var strip := _timeline()
	var film_button: IconButton = strip.get_node("%FilmButton")
	var hint: Control = _canvas.get_node("%Hint")
	var asked := []
	var answer: Array[Callable] = []
	_canvas.choose_file = func(suggested: String, done: Callable) -> void:
			asked.append(suggested)
			answer.append(done)
	var wide := Replay.Film.size_of(SIZE)
	var tall := Replay.Film.size_of(Vector2i(777, 1333))
	_check(wide == Vector2i(1920, 1080) and tall.y == 1920 and tall.x % 2 == 0 and absf(tall.x / 1920.0 - 777.0 / 1333.0) < 0.001, "El video lleva la proporcion del lienzo, 1920 px de largo y medidas pares (%s, %s)" % [wide, tall])
	var shot := {frames = 0, sizes = {}}
	replay.film.read_frame = func(texture: ViewportTexture, done: Callable) -> void:
			shot.frames += 1
			shot.sizes[Vector2i(texture.get_size())] = true
			if shot.has("held"):
				shot.held.append(done)
				return
			done.call(shot.blank)
	shot.blank = PackedByteArray()
	shot.blank.resize(4 * wide.x * wide.y)

	var open := func() -> void:
		await _click(_ui("ReplayButton"))
		while not replay.is_ready:
			await _frames(1)
	await open.call()
	await _click(film_button)
	var pattern := RegEx.create_from_string("^chroma_[a-z0-9_-]+_\\d{4}-\\d{2}-\\d{2}\\.mp4$")
	_check(asked.size() == 1 and pattern.search(asked[0]) != null, "Guardar video pregunta donde (%s)" % [asked])
	await _click(film_button)
	_check(asked.size() == 1 and film_button.disabled, "  una sola vez")
	answer[0].call("")
	await _frames(2)
	_check(_audio.video.is_empty() and not film_button.disabled, "  y se puede cancelar")
	await _click(film_button)
	answer[1].call("C:/videos/mi pieza")
	await _seconds(0.3)
	_check(_audio.video.path == "C:/videos/mi pieza.mp4" and _audio.video.size == wide and is_equal_approx(_audio.video.duration, replay.duration), "Al aceptar empieza, con lo que dura la pieza")
	_check(film_button.disabled and film_button.progress > 0.0 and film_button.progress < 1.0, "  el boton ensena lo que lleva y no deja lanzar otro (%.2f)" % film_button.progress)
	_audio.set_muted(true)
	var painting: Painting = replay.film._painting
	_check(painting != replay.painting and painting.get_viewport().size == wide and painting.get_viewport().get_visible_rect().size == Vector2(SIZE)
			and painting.background.night_stage.canvas_cull_mask == 2, "  en una obra aparte, sin barra ni cursor")
	var last := []
	while replay.film.is_running:
		last = _look_of(painting, false)
		await _frames(1)
	_audio.set_muted(false)
	_check(_audio.video_state == 2 and _audio.video_frames == ceili(replay.duration * 30.0) and shot.frames == _audio.video_frames and shot.sizes.keys() == [wide],
			"Un fotograma cada 1/30 s, sin perder ninguno (%d)" % _audio.video_frames)
	_check(_same_look(last, _look_of(_painting(), false)), "  y acaba con el dibujo del lienzo")
	await _seconds(0.3)
	_check(hint.visible and hint.get_node("%Name").text == "Vídeo guardado" and hint.get_node("%Text").text == "mi pieza.mp4" and film_button.progress < 0.0, "  y lo cuenta")

	# Cerrar la tira a medias.
	shot.held = []
	await _click(film_button)
	answer[2].call("C:/videos/otra.mp4")
	await _seconds(0.3)
	_check(replay.film.is_running and shot.held.size() == Replay.Film.IN_FLIGHT, "Si la grafica tarda, no se le piden mas de %d a la vez" % shot.held.size())
	await _click(strip.get_node("%BackButton"))
	_check(_audio.video_cancels == 1 and not replay.film.is_running, "Volver al lienzo cancela el video")
	for done: Callable in shot.held:
		done.call(shot.blank)
	await _frames(3)
	_check(_audio.video_state == 0, "  y lo que llegue tarde no cuenta")
	shot.erase("held")

	# Sin Media Foundation, y con un disco lleno.
	_audio.video_able = false
	await open.call()
	await _frames(2)
	_check(film_button.disabled and "Media Foundation" in strip.hint_of(film_button)[1] and replay.playing, "Sin codificador, solo se apaga el video, y dice por que")
	_audio.video_able = true
	await _frames(2)
	await _click(film_button)
	answer[3].call("C:/videos/otra.mp4")
	await _seconds(0.2)
	_audio.video_state = 3
	await _seconds(0.3)
	_check(not replay.film.is_running and hint.get_node("%Name").text == "No se ha podido guardar el vídeo" and not film_button.disabled, "Si falla, lo dice y se puede volver a intentar")
	_audio.video_state = 0
	_key(KEY_ESCAPE, true)
	await _seconds(0.4)
	_painting().background.show_paper(_brasas().paper, 0, Vector2.ZERO, true)
	_canvas.clear()
	_canvas.clear()
	_audio.beat = 0.0
	replay.film.read_frame = replay.film._read_from_gpu


# --- Obras guardadas --------------------------------------------------------------------


func _works() -> String:
	return OS.get_user_data_dir().path_join("obras_de_prueba_%d" % OS.get_process_id())


func _keeper() -> WorkKeeper:
	return _canvas._keeper


func _files() -> PackedStringArray:
	return DirAccess.get_files_at(_works()) if DirAccess.dir_exists_absolute(_works()) else PackedStringArray()


func _remove_works() -> void:
	for file in _files():
		DirAccess.remove_absolute(_works().path_join(file))
	DirAccess.remove_absolute(_works())


## Sin el historial, que no se guarda.
func _final_look() -> Array:
	var look := _look_of(_painting(), false)
	look[1] = 0
	return look


## Lo que el motor tiene pedido de cada capa que no depende del momento.
func _asked_of_engine() -> Dictionary:
	var asked := {}
	for id: int in _audio.layers:
		var layer: FakeAudioBridge.Layer = _audio.layers[id]
		asked[id] = [layer.pattern, layer.register_shift, layer.cycle, layer.tone, layer.voicing, layer.mirror_voice, layer.density, layer.held, layer.mask, layer.muted]
	if not _audio.bows.is_empty(): # El sitio que ocupe cada uno da igual
		var bows := _audio.bows.values().map(func(bow: Array) -> String: return str(bow))
		bows.sort()
		asked["arcos"] = bows
	return asked


func _check_autosave() -> void:
	_audio.beat = 0.0
	_keeper().folder = _works()
	var asked := [0]
	var real := _keeper().take_cover
	_keeper().take_cover = func(done: Callable) -> void:
			asked[0] += 1
			var pixels := PackedByteArray()
			pixels.resize(4 * 1280 * 720)
			pixels.fill(200)
			done.call(pixels)
	var results := []
	var note := func(path: String, ok: bool) -> void: results.append([path, ok])
	_keeper().saved.connect(note)
	await _seconds(2.0)
	_check(_files().is_empty(), "Un lienzo vacio no se guarda")

	await _pick(0)
	_button(Vector2(200, 200), true)
	for x in range(200, 600, 10):
		_motion(Vector2(x, 220), 0.6)
	await _seconds(2.0)
	_check(_files().is_empty(), "Con el lapiz apoyado, tampoco")
	_button(Vector2(600, 220), false)
	await _seconds(1.0)
	_check(_files().is_empty(), "Al levantarlo espera un poco")
	_line(Vector2(200, 400), Vector2(600, 420), 0.6)
	await _seconds(1.0)
	_check(_files().is_empty(), "  y si se sigue pintando, mas")
	await _seconds(1.2)
	_check(_files().size() == 1 and _files()[0].get_extension() == WorkFile.EXTENSION and results.size() == 1 and results[0][1], "Despues se guarda solo, en un archivo y sin temporales (%s)" % [_files()])
	await _seconds(2.5)
	_check(results.size() == 1 and asked[0] == 1, "  una vez: si nada cambia, no vuelve a escribir")
	var cover := WorkFile.read(_works().path_join(_files()[0]), true) as WorkFile
	var image := Image.new()
	_check(cover != null and image.load_webp_from_buffer(cover.view) == OK and image.get_size() == Vector2i(640, 360) and cover.takes.is_empty()
			and cover.head.strokes == 2 and cover.head.biome == "brasas" and cover.head.seed == 7, "Trae su miniatura y su cabecera, sin leer lo demas (%d bytes)" % cover.view.size())

	# Si el sistema se lleva la app, no hay segundo y medio que esperar.
	for notice: Array in [[Node.NOTIFICATION_APPLICATION_PAUSED, "Al pasar a segundo plano"], [Node.NOTIFICATION_WM_CLOSE_REQUEST, "Al cerrar"]]:
		_line(Vector2(200, 500), Vector2(700, 480), 0.6)
		_canvas.notification(notice[0])
		var kept := WorkFile.read(_works().path_join(_files()[0])) as WorkFile
		_check(kept != null and kept.state.strokes.size() == _painting().strokes.size() and kept.view == cover.view, "%s se guarda en el acto, con la miniatura que hubiera" % notice[1])
	_button(Vector2(300, 550), true)
	_motion(Vector2(500, 560), 0.6)
	_canvas.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_check(not _painting().is_drawing(), "Al perder el foco se suelta el lapiz")
	await _seconds(0.5)
	var after := WorkFile.read(_works().path_join(_files()[0])) as WorkFile
	_check(after.state.strokes.size() == 5 and after.takes.size() == _canvas.tape.finished_takes().size(), "  y el trazo a medias se guarda terminado")
	_check(asked[0] >= 2, "Lo guardado con prisa recibe luego su miniatura")

	# Un disco que falla.
	var path := _works().path_join(_files()[0])
	var bytes := FileAccess.get_file_as_bytes(path)
	_check(not SafeFile.write(path.path_join("obra.chroma-obra"), bytes) and _files().size() == 1, "Si no se puede escribir, lo dice y no deja restos")
	var good := _keeper()._path
	results.clear()
	_keeper()._path = path.path_join("obra.chroma-obra") # Dentro de un archivo no cabe una carpeta
	_line(Vector2(700, 100), Vector2(1000, 120), 0.6)
	await _seconds(2.2)
	_check(results.size() == 1 and not results[0][1] and FileAccess.get_file_as_bytes(path) == bytes, "  la obra anterior sigue intacta")
	_keeper()._path = good
	await _seconds(3.5)
	_check(results.size() == 2 and results[1] == [path, true], "  y lo vuelve a intentar")
	_keeper().saved.disconnect(note)
	_keeper().folder = ""
	_keeper().take_cover = real
	_canvas.clear()
	_remove_works()


func _check_open_work() -> void:
	_keeper().folder = _works()
	_audio.beat = 0.0
	await _frames(2)
	await _paint_a_piece()
	await _frames(2)
	var made := _final_look()
	var asked := _asked_of_engine()
	var levels := _balance().levels.duplicate()
	levels[2] = 0.5 # _paint_a_piece lo pide sin mover la mancha
	_balance().levels = levels
	_keeper().flush(true)
	var path := _works().path_join(_files()[0])

	# Otra obra encima, con otro fondo y otros niveles.
	var full := FileAccess.get_file_as_bytes(path)
	_canvas.wipe()
	await _seconds(2.2)
	_canvas.wipe()
	_check(_painting().is_blank() and FileAccess.get_file_as_bytes(path) == full, "Vaciar musica y paisaje, en dos toques, no toca la obra guardada")
	_balance().even()
	_audio.variation_seed = 11
	_canvas._change_paper(Papers.NIGHT, 0, Vector2.ZERO)
	_line(Vector2(300, 300), Vector2(800, 330), 0.6)
	var began := Time.get_ticks_usec()
	var opened: bool = _canvas.open_work(path)
	var lasted := (Time.get_ticks_usec() - began) * 0.001
	_check(opened, "Una obra guardada se abre (%.0f ms)" % lasted)
	_check(_painting().strokes.map(func(stroke: MusicalStroke) -> int: return stroke.nib) == [Brushes.Nib.THICK, Brushes.Nib.FINE, Brushes.Nib.FINE, Brushes.Nib.NORMAL, Brushes.Nib.NORMAL, Brushes.Nib.NORMAL, Brushes.Nib.FINE], "  con la punta de cada trazo")
	_check(_same_look(made, _final_look()), "  igual, dato a dato: trazos, cortes, matices, copias, paisaje y capas (%d partes)" % made.size())
	_check(_asked_of_engine() == asked, "  y el motor recibe las mismas capas (%d)" % asked.size())
	_check(not _audio.playing and _canvas._waiting and _audio.variation_seed == 7 and _canvas.tape.seed_value == 7, "  en silencio, con su semilla")
	_check(is_equal_approx(_audio.instrument_levels[2], 0.5) and is_equal_approx(_balance().levels[2], 0.5) and _audio.instrument_levels[0] == 1.0, "  y sus niveles")
	_check(_painting().background.paper == Papers.GARDEN and _painting().history.is_empty(), "  en su fondo, sin nada que deshacer")
	for i in 30:
		await _frames(1)
	var drawn := _painting().strokes.all(func(stroke: MusicalStroke) -> bool:
			return stroke._drop_mesh.get_surface_count() == 1 if stroke.is_plucked else stroke._mesh.get_surface_count() == 1 and stroke._ink_mesh.get_surface_count() == 1)
	_check(drawn and not _painting().is_appearing(), "Sus trazos se dibujan")
	await _seconds(2.2)
	_check(_files().size() == 2 and _keeper()._kept == _canvas.tape.changes, "Abrir no es un cambio: no se vuelve a guardar")

	# Se sigue pintando encima.
	var strokes := _painting().strokes.size()
	await _pick(3)
	_line(Vector2(230, 170), Vector2(480, 210), 0.5) # Junto a los de antes
	_check(_audio.playing and _painting().strokes.size() == strokes + 1 and _audio.layers.size() == asked.size() - int(asked.has("arcos")), "El primer trazo pone la musica en marcha y se une a la capa que ya habia")
	_canvas.undo()
	_check(_painting().strokes.size() == strokes and _asked_of_engine() == asked, "  y se deshace, solo el")
	_canvas.undo()
	_check(_painting().strokes.size() == strokes, "  lo de antes de abrirla no se deshace")
	await _click(_ui("EraseButton"))
	_line(Vector2(300, 480), Vector2(300, 620), 0.5, 20)
	await _click(_ui("EraseButton"))
	_line(Vector2(700, 420), Vector2(1000, 430), 0.6)
	await _frames(3)
	var further := _final_look()
	var replayed: Array = _replay(_canvas.tape.reel({0: 64.0}))[-1]
	replayed[1] = 0
	_check(_same_look(further, replayed), "Volver a verla repite las dos sesiones, y queda la misma obra")
	_keeper().flush(true)
	_check(_files().size() == 2 and _canvas.open_work(path) and _same_look(further, _final_look()), "Guardar y abrir otra vez no la cambia, y sigue en su archivo")

	# Una escena que aquí no está: viaja con la obra, sin decir de dónde salió.
	var file := WorkFile.read(path) as WorkFile
	var text := "chroma-scene 1\nmode AMinor\nbpm 84\nchord 4 2 2 2 5 9"
	file.scenes = [{text = text, biome = "jazz"}]
	file.state.biome = "jazz"
	file.takes = file.takes.filter(func(data: Dictionary) -> bool: return not data.settings.has("scene"))
	var foreign := _works().path_join("de otro sitio.chroma-obra")
	SafeFile.write(foreign, file.to_bytes())
	var before := _audio.scenes.size()
	_check(_canvas.open_work(foreign) and _audio.scenes.size() == before + 1 and _audio.active_scene == before, "Una escena que no esta en la carpeta viaja con su obra")
	_check(_painting().dressed().title == "Jazz" and _canvas._biomes[before] == _painting().dressed(), "  y se viste de su bioma")
	_check(_canvas.open_work(foreign) and _audio.scenes.size() == before + 1, "  la segunda vez ya es conocida")
	var kept := Work.capture(_painting(), _canvas.tape, _audio, _canvas._biomes, _canvas._scene, _balance().levels)
	_check(kept.scenes.size() == 1 and kept.scenes[0].text == text and "name" not in str(kept.scenes) and "Prog" not in str(kept.scenes), "  y se guarda sin el nombre del pack")
	var imported := -1
	for id: int in _canvas._biomes:
		if id >= 5 and id < before and imported < 0:
			imported = id
	_check("Prog" in _audio.scenes[imported].name and "Prog" not in _audio.get_scene_text(imported), "  tampoco el de una importada")
	_canvas.clear()
	_canvas.clear()
	_balance().even()
	_audio.set_scene(0)
	_canvas._playing = true
	_canvas._waiting = false
	_audio.set_playing(true)
	_audio.beat = 4.0
	await _seconds(2.0)
	_keeper().folder = ""
	_remove_works()


## Cada lienzo en blanco es un archivo.
func _check_pages() -> void:
	_keeper().folder = _works()
	_keeper()._path = ""
	_keeper()._owner = null
	await _pick(0)
	_line(Vector2(200, 200), Vector2(700, 220), 0.6)
	_canvas.wipe() # Sin tiempo a que se guarde sola
	_keeper().flush(true)
	_check(_files().size() == 1 and (WorkFile.read(_keeper()._path) as WorkFile).state.strokes.size() == 1, "La papelera no se lleva la obra guardada")
	var first := _keeper()._path
	_line(Vector2(200, 500), Vector2(700, 520), 0.6)
	_line(Vector2(200, 100), Vector2(700, 120), 0.6)
	_keeper().flush(true)
	var second := _keeper()._path
	_check(_files().size() == 2 and second != first and (WorkFile.read(first) as WorkFile).state.strokes.size() == 1 and (WorkFile.read(second) as WorkFile).takes.filter(func(data: Dictionary) -> bool: return data.has("points")).size() == 2,
			"Lo que se pinta despues es otra obra, sin restos de la anterior")
	_canvas.undo()
	_canvas.undo()
	_line(Vector2(300, 300), Vector2(800, 320), 0.6)
	_keeper().flush(true)
	_check(_files().size() == 2 and _keeper()._path == second, "Deshecha entera, la que la sustituye ocupa su archivo")
	_canvas.undo()
	_canvas.undo()
	_line(Vector2(300, 300), Vector2(800, 320), 0.6)
	_keeper().flush(true)
	_check(_files().size() == 2 and _keeper()._path == first and (WorkFile.read(first) as WorkFile).state.strokes.size() == 2, "Deshacer la papelera vuelve a la primera")
	_keeper().folder = ""
	_canvas.clear()
	_remove_works()


func _check_broken_works() -> void:
	DirAccess.make_dir_recursive_absolute(_works())
	var file := WorkFile.new()
	file.head = {strokes = 0}
	file.view = PackedByteArray([1, 2, 3])
	file.state = {strokes = []}
	for i in 40:
		file.takes.append({kind = i, points = PackedVector2Array([Vector2(i, i)])})
	var bytes := file.to_bytes()
	var path := _works().path_join("obra.chroma-obra")
	var opens := func(content: PackedByteArray, only_cover := false) -> bool:
			SafeFile.write(path, content)
			return WorkFile.read(path, only_cover) != null
	_check(opens.call(bytes) and (WorkFile.read(path) as WorkFile).takes == file.takes, "Lo que se escribe se lee igual")
	var fooled := 0
	for size in range(0, bytes.size(), 7):
		fooled += int(opens.call(bytes.slice(0, size)))
	_check(fooled == 0, "Una obra cortada por cualquier sitio no se abre")
	for at in range(0, bytes.size(), 5):
		var bad := bytes.duplicate()
		bad[at] ^= 0x10
		fooled += int(opens.call(bad))
	_check(fooled == 0, "  ni con un bit cambiado (%d sitios)" % (bytes.size() / 5))
	_check(not opens.call(PackedByteArray()) and not opens.call("no soy una obra".to_utf8_buffer()) and WorkFile.read(path + "x") == null, "  ni lo que no es una obra")
	SafeFile.write(path, bytes.slice(0, 200))
	var look := _final_look()
	var calls := _audio.added
	_check(not _canvas.open_work(path) and _final_look() == look and _audio.added == calls, "Intentarlo no toca el lienzo")
	var extra := bytes.slice(0, 8 + 0)
	var rest := bytes.slice(8)
	var head_size := rest.decode_u64(4) + WorkFile.HEADER
	extra.append_array(rest.slice(0, head_size))
	WorkFile._append(extra, "NEWS", PackedByteArray([9, 9]))
	extra.append_array(rest.slice(head_size))
	_check(opens.call(extra) and (WorkFile.read(path) as WorkFile).takes == file.takes, "Un bloque desconocido se salta")
	var newer := _with_format(bytes, WorkFile.FORMAT + 1)
	_check(opens.call(newer, true) and (WorkFile.read(path, true) as WorkFile).is_newer() and not opens.call(newer), "De una version posterior se ve la portada, pero no se abre")
	_remove_works()


## El mismo archivo, con otro número de formato en la cabecera.
func _with_format(bytes: PackedByteArray, format: int) -> PackedByteArray:
	var head_size := bytes.decode_u64(8 + 4) + WorkFile.HEADER
	var text := bytes.slice(8 + WorkFile.HEADER, 8 + head_size).get_string_from_utf8()
	var changed := text.replace('"format":%d' % WorkFile.PLAIN, '"format":%d' % format)
	_check(changed != text, "Un archivo de formato %d" % format)
	var other := bytes.slice(0, 8)
	WorkFile._append(other, "HEAD", changed.to_utf8_buffer())
	other.append_array(bytes.slice(8 + head_size))
	return other


## Una obra de formato 1, de antes de que hubiera puntas: se abre y se repite con la normal.
func _check_old_work() -> void:
	await _start_blank()
	_keeper().folder = _works()
	_keeper().turn_over()
	await _pick(0)
	_line(Vector2(200, 200), Vector2(700, 220), 0.6)
	await _pick(1)
	_line(Vector2(200, 420), Vector2(700, 400), 0.8)
	await _frames(2)
	var made := _final_look()
	_keeper().flush(true)
	var path := _works().path_join(_files()[0])
	var file := WorkFile.read(path) as WorkFile
	_check(file.head.format == 2 and file.state.strokes.all(func(data: Dictionary) -> bool: return data.has("nib")), "Las obras de ahora son de formato 2, con la punta de cada trazo")
	for data: Dictionary in file.state.strokes:
		data.erase("nib")
	for data: Dictionary in file.takes:
		data.settings.erase("nib")
	var old := _works().path_join("de antes.chroma-obra")
	SafeFile.write(old, _with_format(file.to_bytes(), 1))
	_canvas.wipe()
	_check(_canvas.open_work(old) and _same_look(made, _final_look()), "Una de formato 1 se abre igual, con la punta normal")
	var replayed: Array = _replay(_canvas.tape.reel({0: 64.0}))[-1]
	replayed[1] = 0
	_check(_same_look(made, replayed), "  y su cinta la repite")
	_canvas.undo()
	_line(Vector2(300, 520), Vector2(800, 520), 0.6)
	_keeper().flush(true)
	var again := WorkFile.read(old) as WorkFile
	_check(again.head.format == 2 and again.state.strokes.size() == 3 and _canvas.open_work(old) and _painting().strokes.size() == 3, "  y al seguir pintando pasa a formato 2")
	_keeper().folder = ""
	_remove_works()
	await _start_blank()


## Con ventana: la miniatura es lo que se ve en el lienzo, sin la barra, el cursor ni las guías.
func _check_cover() -> void:
	for paper: int in [Papers.HILLS, Papers.REEF]:
		var title := "noche" if Papers.at(paper).night else "papel"
		await _paint_a_piece()
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.5)
		_canvas._playing = false # Quieta, para compararla
		_audio.set_playing(false)
		await _seconds(1.5)
		var got := []
		var began := Time.get_ticks_usec()
		_keeper()._cover.ask(_painting(), func(pixels: PackedByteArray) -> void: got.append(pixels))
		var lasted := (Time.get_ticks_usec() - began) * 0.001
		for i in 20:
			await _frames(1)
		var cover := Image.new()
		var view := WorkCover.compress(got[0], Vector2(SIZE)) if got.size() == 1 else PackedByteArray()
		var opens := not view.is_empty() and cover.load_webp_from_buffer(view) == OK
		_check(opens, "Miniatura (%s): llega sola, %.1f ms de pedirla, %.0f KB" % [title, lasted, view.size() / 1024.0])
		if not opens:
			continue
		var screen := root.get_texture().get_image()
		if root.use_hdr_2d:
			screen.convert(Image.FORMAT_RGBAH)
			screen.linear_to_srgb()
		screen.convert(Image.FORMAT_RGB8)
		screen.resize(cover.get_width(), cover.get_height(), Image.INTERPOLATE_LANCZOS)
		cover.convert(Image.FORMAT_RGB8)
		var worst := 0.0
		for y in range(0, int(cover.get_height() * 0.8), 8): # Más abajo está la barra
			for x in range(0, cover.get_width() - 7, 8):
				var d := Vector3.ZERO # De la media de la casilla
				for i in 64:
					var a := screen.get_pixel(x + i % 8, y + i / 8)
					var b := cover.get_pixel(x + i % 8, y + i / 8)
					d += Vector3(a.r - b.r, a.g - b.g, a.b - b.b) / 64.0
				worst = maxf(worst, d.abs()[d.abs().max_axis_index()])
		_check(worst < 0.07, "  y es lo que se ve en el lienzo (la mayor diferencia, %.3f)" % worst)
		if not _shots.is_empty():
			cover.save_png(_shots.path_join("miniatura_%s.png" % title))
			await _shot("miniatura_%s_lienzo" % title)
		_canvas._playing = true
		_audio.set_playing(true)
		_canvas.clear()
		_canvas._set_land(true)
		_canvas.clear()
		_canvas._set_land(false)


# --- El cuaderno ------------------------------------------------------------------------


func _check_days() -> void:
	var now := int(Time.get_unix_time_from_datetime_string("2026-12-26T00:30:00"))
	var names := []
	for date: String in ["2026-12-26T00:01:00", "2026-12-25T23:59:00", "2026-12-24T12:00:00", "2026-12-20T09:00:00", "2026-12-19T23:00:00", "2025-12-26T10:00:00", "2026-12-27T10:00:00"]:
		names.append(Notebook.day_name(int(Time.get_unix_time_from_datetime_string(date)), now))
	_check(names == ["hoy", "ayer", "jueves", "domingo", "19 dic", "26 dic 2025", "hoy"], "Cada obra dice su dia (%s)" % ", ".join(names))


## Nunca la papelera del usuario: se sustituye.
func _check_throwing_away() -> void:
	DirAccess.make_dir_recursive_absolute(_works())
	var path := _works().path_join("una.chroma-obra")
	var asked := []
	var write := func() -> void: FileAccess.open(path, FileAccess.WRITE).store_string("x")
	write.call()
	Notebook.throw_away(path, true, func(where: String) -> Error:
			asked.append(where)
			return DirAccess.remove_absolute(where) as Error)
	_check(asked == [path] and not FileAccess.file_exists(path), "Con papelera, lo arrancado va a la papelera")
	write.call()
	Notebook.throw_away(path, true, func(_where: String) -> Error: return FAILED)
	_check(FileAccess.file_exists(path), "  y si falla no se borra: vuelve a salir en el cuaderno")
	asked.clear()
	Notebook.throw_away(path, false, func(where: String) -> Error:
			asked.append(where)
			return OK)
	_check(asked.is_empty() and not FileAccess.file_exists(path), "Sin papelera (Android, iOS) se borra, sin mas")
	_remove_works()


func _book() -> Notebook:
	return _ui("Notebook")


func _on_picture(i: int) -> Vector2:
	return _book()._book.transform * _book()._pictures[i].home


func _on_page(at: Vector2) -> Vector2:
	return _book()._book.transform * at


func _open_book() -> void:
	await _click(_ui("Welcome")._book)
	await _seconds(0.8)


## Un trazo sin pasar por el lápiz, con la portada delante.
func _line_on_canvas(from: Vector2, to: Vector2) -> void:
	_painting().begin_stroke(0, 0, Brushes.Nib.NORMAL, 1, from, 0.6)
	for i in range(1, 21):
		_painting().extend_to(from.lerp(to, i / 20.0), 0.6)
	_painting().finish_drawing()


func _check_notebook() -> void:
	var usual := _canvas
	var usual_audio := _audio
	root.remove_child(usual)
	var names := []
	for genre: String in SceneLibrary.GENRES:
		names.append("%s - Major Prog 1" % genre)
	var folder := _make_scenes_folder(names)
	_works_for_app = _works()
	await _open_app(folder, true)
	var welcome: Welcome = _ui("Welcome")
	_check(welcome.is_waiting() and welcome._book.visible and _book()._entries.is_empty() and _book().front() != null, "La primera vez, el cuaderno solo tiene la obra que trae la app")

	# Se elige bioma, se pinta y se vuelve enseguida: la obra ya está en la tapa.
	_tap(_seen(welcome, welcome._actors[5]))
	await _seconds(2.0)
	_line(Vector2(200, 200), Vector2(800, 260), 0.6)
	_line(Vector2(300, 400), Vector2(700, 380), 0.6)
	_canvas._on_cover_chosen()
	await _seconds(0.5)
	_check(welcome._book.visible and _files().size() == 1, "Al volver a la portada, lo pintado ya esta en el cuaderno")
	var made := _final_look()
	var thrown := []
	var hide := func(path: String) -> void:
			thrown.append(path)
			DirAccess.remove_absolute(path)
	_book().discard = hide
	var first := _works().path_join(_files()[0])

	# Tocar una criatura empieza otra obra, aunque sea la misma, y la de antes se queda como estaba.
	var bytes := FileAccess.get_file_as_bytes(first)
	_tap(_seen(welcome, welcome._actors[5]))
	await _seconds(2.0)
	_check(_painting().is_blank() and _files().size() == 1, "Al empezar otra, el lienzo esta en blanco y no se guarda nada")
	_line(Vector2(300, 300), Vector2(900, 330), 0.6)
	_canvas._on_cover_chosen()
	await _seconds(0.5)
	_check(_files().size() == 2 and (WorkFile.read(first) as WorkFile).state.strokes.size() == 2, "  pintar en el hace otro archivo, y el primero conserva lo suyo")
	var second := _keeper()._path
	var other: WorkFile = WorkFile.read(second)
	_check(second != first and other.state.strokes.size() == 1 and other.scenes.size() == 1 and other.takes.filter(func(data: Dictionary) -> bool: return data.has("points")).size() == 1,
			"  sin nada de la anterior dentro, tampoco su escena")
	_check(not bytes.is_empty() and other.head.seed != (WorkFile.read(first) as WorkFile).head.seed, "  ni su semilla")

	# Si no se puede guardar, no se vacía.
	_keeper()._path = first.path_join("obra.chroma-obra") # Dentro de un archivo no cabe una carpeta
	_line_on_canvas(Vector2(300, 500), Vector2(900, 530))
	_tap(_seen(welcome, welcome._actors[3]))
	await _seconds(2.0)
	_check(_painting().strokes.size() == 2 and _painting().dressed().title == "Folk", "Con el disco lleno, el dibujo no se pierde: sigue, en el bioma elegido")
	_keeper()._finish_writing(true) # Un intento a medias aún iría a la ruta mala
	_keeper()._path = second
	_canvas._on_cover_chosen()
	await _seconds(0.5)
	_check((WorkFile.read(second) as WorkFile).state.strokes.size() == 2, "  y se guarda en cuanto se puede")
	_check(_canvas.open_work(first) and _same_look(made, _final_look()), "La primera se abre igual que se dejo")
	DirAccess.remove_absolute(second)

	# Muchas más, de otros días y biomas.
	var file: WorkFile = WorkFile.read(first)
	var keys := ["pop", "neo-soul", "folk", "techno", "clásica", "jazz", "ambient", "gospel"]
	for i in range(22, -1, -1): # De la más antigua a la última: el orden es el de escritura
		var image := Image.create_empty(640, 360, false, Image.FORMAT_RGB8)
		image.fill(Color.from_hsv(i / 23.0, 0.5, 0.9))
		file.view = image.save_webp_to_buffer(true, 0.8)
		file.head.biome = keys[i % 8]
		file.head.saved = int(Time.get_unix_time_from_system()) - 86400 * i
		SafeFile.write(_works().path_join("%04d.chroma-obra" % (3000 - i)), file.to_bytes())
	FileAccess.open(_works().path_join("3000 rota.chroma-obra"), FileAccess.WRITE).store_string("CHROBRA\nrota")
	_canvas._on_cover_chosen()
	await _frames(2)
	_check(_book().front() != null and welcome._book_view.texture == _book().front(), "La tapa del boton es la ultima obra")
	await _seconds(0.5)
	await _shot("70_portada_cuaderno")
	await _open_book()
	var book := _book()
	_check(book.is_open and book._pictures.size() == 9 and book._entries.size() == 10, "Se abre con nueve obras, y solo se ha leido una mas")
	_check(book._pictures[0].box.size == Notebook.LARGE and book._pictures[0].entry.path.get_file() == "3000.chroma-obra", "  la ultima, en grande; la dañada no sale")
	_check(book._pictures.all(func(p: Notebook.Picture) -> bool: return p.entry.texture != null and p.creature != null), "  cada una con su miniatura y su criatura")
	var area := Rect2(Vector2.ZERO, Vector2(SIZE))
	_check(area.encloses(Rect2(_on_page(Vector2.ZERO), _on_page(Notebook.BOOK) - _on_page(Vector2.ZERO))), "  y el libro entero cabe")
	_motion(_on_picture(4), 0.0, 0)
	await _seconds(0.4)
	_check(book._pictures[4].creature.awake > 0.9 and book._pictures[3].creature.awake < 0.1, "Al acercar el lapiz se despierta la suya")
	await _shot("71_cuaderno")

	# Pasar páginas.
	_line(_on_page(Vector2(800, 300)), _on_page(Vector2(500, 310)), 0.6)
	await _seconds(0.3)
	_check(book._page == 1 and book._pictures.size() == 12, "Arrastrar la hoja pasa la pagina")
	_tap(_on_page(Vector2(985, 565)))
	await _seconds(0.3)
	_check(book._page == 2 and book._pictures.size() == 3 and book.has_next(), "  y la esquina tambien")
	await _shot("72_ultima_hoja_propia")
	_tap(_on_page(Vector2(985, 565)))
	await _seconds(0.3)
	_check(book._page == 3 and book._pictures.size() == 1 and book._pictures[0].entry.is_classic and not book.has_next(), "  detras de todas, la que trae la app")
	await _shot("77_hoja_protegida")
	_line(_on_page(Vector2(800, 300)), _on_page(Vector2(500, 310)), 0.6)
	_line(_on_page(Vector2(300, 300)), _on_page(Vector2(600, 310)), 0.6)
	_line(_on_page(Vector2(300, 300)), _on_page(Vector2(600, 310)), 0.6)
	_tap(_on_page(Vector2(15, 565)))
	await _seconds(0.3)
	_check(book._page == 0 and _painting().strokes.size() == 2, "  y hacia atras; nada de esto pinta")

	# Arrancar y volver a pegar.
	var hold := func(i: int) -> void:
			_button(_on_picture(i), true)
			_motion(_on_picture(i) + Vector2(4, 3), 0.5) # El lápiz tiembla
			await _seconds(0.7)
			_button(_on_picture(i) + Vector2(4, 3), false)
			await _seconds(0.25)
	await hold.call(1)
	_check(book._lifted == book._pictures[1] and book._tear.visible and book.is_open, "Mantener el lapiz la despega")
	await _shot("73_despegada")
	_tap(_on_picture(5))
	await _frames(2)
	_check(book._lifted == null and not book._tear.visible and book._flight == Notebook.Flight.NONE, "  un toque fuera la deja como estaba, sin abrir otra")
	for i: int in [1, 2]:
		await hold.call(i)
		await _click(book._tear)
		await _seconds(0.5)
	_check(not book._pictures[1].visible and not book._pictures[2].visible and book._reglue.visible and thrown.is_empty(), "Arrancar la quita de la hoja, pero aun no la borra")
	await _shot("74_arrancadas")
	await _click(book._reglue)
	await _seconds(0.5)
	_check(book._pictures[1].entry.torn and not book._pictures[2].entry.torn and book._pictures[2].visible and book._reglue.visible, "  y se vuelve a pegar, primero la ultima")
	var gone: String = book._pictures[1].entry.path
	_tap(Vector2(8, 300))
	await _seconds(0.8)
	_check(not book.is_open and not book.visible and thrown == [gone] and not FileAccess.file_exists(gone), "Tocar fuera cierra el cuaderno, y entonces se borra solo esa")
	_check(welcome.is_waiting(), "  y se sigue en la portada")
	await _open_book()
	_key(KEY_ESCAPE, true)
	_check(not book.is_open, "Escape tambien lo cierra")
	await _seconds(0.8)

	# Una que no se puede abrir: vuelve a su sitio y el lienzo no se entera.
	var bad := _works().path_join("3000.chroma-obra")
	var good_bytes := FileAccess.get_file_as_bytes(bad)
	await _open_book()
	SafeFile.write(bad, good_bytes.slice(0, good_bytes.size() - 40))
	_tap(_on_picture(0))
	await _seconds(1.2)
	_check(book.is_open and book._flight == Notebook.Flight.NONE and book._pictures[0].visible and welcome.visible and _same_look(made, _final_look()), "Una obra que no se puede abrir vuelve a su hoja, y el lienzo sigue igual")
	SafeFile.write(bad, good_bytes)

	# Y una que sí.
	_tap(_on_picture(0))
	await _seconds(0.25)
	await _shot("75_creciendo")
	await _seconds(0.25)
	_check(not welcome.visible and _ui("Toolbar").visible and not book.is_open, "Tocar una obra la extiende hasta ser el lienzo, con su barra")
	await _seconds(0.9)
	_check(not book.visible and book.mouse_filter == Control.MOUSE_FILTER_IGNORE and not _audio.playing and _same_look(made, _final_look()), "  y ahi esta, igual que se dejo y en silencio")
	await _shot("76_abierta")
	_check(_ui("Toolbar")._creature.fade == 1.0 and _keeper()._path == bad, "  con su criatura en el boton")
	_line(Vector2(300, 100), Vector2(900, 120), 0.6)
	_check(_painting().strokes.size() == 3 and _audio.playing, "  lista para seguir pintando")
	await _seconds(2.2)
	_check((WorkFile.read(bad) as WorkFile).state.strokes.size() == 3 and _files().size() == 24, "  y se guarda sola en su sitio")

	# En una pantalla 4:3 también cabe.
	_canvas._on_cover_chosen()
	await _frames(2)
	var before := book.size
	book.set_anchors_preset(Control.PRESET_TOP_LEFT)
	book.size = Vector2(1024, 768)
	await _open_book()
	_check(Rect2(0, 0, 1024, 768).encloses(Rect2(_on_page(Vector2.ZERO), _on_page(Notebook.BOOK) - _on_page(Vector2.ZERO))), "En 4:3 el libro tambien cabe")
	book.size = before
	book.set_anchors_preset(Control.PRESET_FULL_RECT)
	book.close()
	_check(_audio.errors == 0, "Ninguna orden invalida al puente desde el cuaderno")
	_canvas.free()
	_works_for_app = ""
	_remove_scenes_folder()
	_remove_works()
	root.add_child(usual)
	_canvas = usual
	_audio = usual_audio
	await _frames(2)


## «La gran ola», en la última hoja: se abre pintándose sola, no se arranca, y pintar encima hace otra obra.
func _check_classics() -> void:
	var usual := _canvas
	var usual_audio := _audio
	root.remove_child(usual)
	_works_for_app = _works()
	await _open_app(_make_scenes_folder(["Ambient - Major Prog 1", "Jazz - Major Prog 1"]), true)
	var path := Notebook.CLASSICS.path_join("gran_ola.chroma-obra")
	var bytes := FileAccess.get_file_as_bytes(path)
	var file: WorkFile = WorkFile.read(path)
	_check(file != null and not file.view.is_empty() and file.head.drawing == Work.DRAWING_VERSION and file.scenes.size() == 1
			and file.scenes[0].text.count("\nnote ") == 213, "La gran ola viene con la app, con su miniatura, de esta version del dibujo y solo con Chopin")
	var book := _book()
	var thrown := []
	book.discard = func(where: String) -> void: thrown.append(where)
	await _open_book()
	_check(book._page == 0 and book._pictures.size() == 1 and book._pictures[0].entry.is_classic and not book.has_next(), "Sin obras propias, el cuaderno se abre por su hoja")
	await _shot("78_solo_la_ola")
	_button(_on_picture(0), true)
	await _seconds(0.7)
	_button(_on_picture(0), false)
	await _seconds(0.6)
	_check(book._lifted == null and not book._tear.visible and book.is_open and book._flight == Notebook.Flight.NONE, "Mantener el lapiz no la despega, ni la abre")
	book.close()
	await _seconds(0.6)
	_check(thrown.is_empty() and FileAccess.get_file_as_bytes(path) == bytes, "  ni la borra")

	# Se abre terminada y, al momento, empieza a pintarse.
	var replay: Replay = _canvas.get_node("Replay")
	await _open_book()
	_tap(_on_picture(0))
	await _seconds(1.1)
	_check(not _ui("Welcome").visible and _painting().strokes.size() == file.state.strokes.size() and not replay.is_open, "Al tocarla se ve terminada")
	await _wait_until(func() -> bool: return replay.is_open and replay.is_ready, 12.0)
	_check(replay.is_open and replay.is_ready and replay.playing and _ui("TimelineStrip").visible and not replay.has_diverged, "  y enseguida se pinta sola, y es la misma obra")
	await _seconds(0.5)
	await _shot("79_pintandose")
	_key(KEY_ESCAPE, true)
	await _seconds(0.6)
	_check(not replay.is_open and _painting().strokes.size() == file.state.strokes.size() and _canvas._waiting and not _audio.playing, "Al cerrarla queda el cuadro terminado, en silencio")
	await _seconds(2.0)
	_check(not replay.is_open, "  y no vuelve a empezar")

	# Mirarla, cambiarle el fondo o empujarla no hace una copia. Pintar encima, sí.
	_canvas._change_paper(Papers.NIGHT, 0, Vector2.ZERO)
	_canvas.tape.push(Vector2(300, 300), 0.5, 100.0)
	_canvas.tape.end_push()
	await _seconds(2.4)
	_keeper().flush(true)
	_check(_files().is_empty(), "Cambiarle el fondo o empujarla no guarda nada")
	await _pick(1)
	_line(Vector2(700, 120), Vector2(1000, 150), 0.6)
	await _seconds(2.4)
	_keeper().flush(true)
	_check(_files().size() == 1 and FileAccess.get_file_as_bytes(path) == bytes, "Pintar encima guarda una copia, y la suya no cambia")
	var made := _final_look()
	var copy := _works().path_join(_files()[0])
	var kept: WorkFile = WorkFile.read(copy)
	_check(kept.state.strokes.size() == file.state.strokes.size() + 1 and not kept.head.has("author") and kept.head.born >= file.head.born, "  con lo de las dos, y como una obra propia")
	_line(Vector2(700, 60), Vector2(1000, 70), 0.6)
	_keeper().flush(true)
	_canvas.undo()
	_keeper().flush(true)
	_check(_files().size() == 1 and (WorkFile.read(copy) as WorkFile).state.strokes.size() == file.state.strokes.size() + 1, "  que sigue en el mismo archivo")
	await _pick(2)
	_line(Vector2(300, 60), Vector2(500, 70), 0.6)
	_keeper().flush(true)
	var drops := func(of: WorkFile) -> int: return of.state.strokes.filter(func(data: Dictionary) -> bool: return data.has("free")).size()
	_check(Array(_audio.freed) == [2] and drops.call(WorkFile.read(copy)) == 1 and drops.call(file) == 0, "Con sus gotas, el arpa deja de esperar a sus tramos, solo en la copia")
	_canvas.undo()
	_check(_audio.freed.is_empty(), "  y al deshacerlas, vuelve a ellos")
	_keeper().flush(true)
	_canvas._on_cover_chosen()
	await _frames(2)
	_check(book._entries.size() == 1 and book._entries[0].path == copy, "En el cuaderno esta delante, con su dia")
	_check(_canvas.open_work(path) and _painting().strokes.size() == file.state.strokes.size() and _canvas.open_work(copy) and _same_look(made, _final_look()), "  y las dos se vuelven a abrir, cada una como es")

	# Con prisa: apoyar el lápiz antes de que empiece la deja en el lienzo.
	_canvas._on_cover_chosen()
	await _open_book()
	_tap(_on_page(Vector2(985, 565)))
	await _seconds(0.3)
	_tap(_on_picture(0))
	await _wait_until(func() -> bool: return not book.visible, 4.0)
	_line(Vector2(700, 90), Vector2(1000, 100), 0.6)
	await _seconds(1.6)
	_check(not replay.is_open and _audio.playing and _painting().strokes.size() == file.state.strokes.size() + 1, "Si se pinta antes de que empiece, se queda en el lienzo")
	_check(_audio.errors == 0, "Ninguna orden invalida al puente desde la hoja protegida")
	_canvas.free()
	_works_for_app = ""
	_remove_scenes_folder()
	_remove_works()
	root.add_child(usual)
	_canvas = usual
	_audio = usual_audio
	await _frames(2)


func _wait_until(ready_now: Callable, limit: float) -> void:
	var began := Time.get_ticks_msec()
	while not ready_now.call() and Time.get_ticks_msec() - began < 1000.0 * limit:
		await process_frame


var _works_for_app := "" # La de _open_app; vacía, no se guarda nada


# --- Piezas escritas (Slice 17b) --------------------------------------------------------------


## Las capas que hay de un papel.
func _layers_playing(role: int) -> Array:
	return _painting().pool.layers.filter(func(layer: AudioLayer) -> bool: return layer.role == role)


func _tape_reel() -> Reel:
	var beats := {}
	var pieces := {}
	for scene: Dictionary in _audio.get_scenes():
		beats[scene.id] = scene.beats
		if scene.has("written"):
			pieces[scene.id] = scene
	return _canvas.tape.reel(beats, pieces)


## El preludio, en marcha y con el lienzo en blanco. Devuelve su id.
func _start_piece() -> int:
	await _start_blank()
	var piece: Dictionary = _audio.load_scene(FileAccess.get_file_as_string("res://pieces/chopin_op28_4.chroma-piece"))
	_canvas._biomes[piece.id] = SceneLibrary.wearing("ambient", _canvas._biomes.values())
	_audio.set_scene(piece.id)
	_audio.beat = 4.0 * ceilf(_audio.beat / 4.0) + 4.0
	await _frames(2)
	_check(_canvas._scene == piece.id and Array(_painting().pool.written) == [0, 1, 3], "La pieza entra, con tres papeles escritos")
	return piece.id


func _check_piece_layers() -> void:
	var far: Array[Vector2] = [Vector2(120, 150), Vector2(900, 170), Vector2(520, 330), Vector2(120, 560), Vector2(900, 560)]
	await _start_piece()
	for role: int in [0, 1, 3]:
		await _pick(role)
		for from in far:
			_line(from, from + Vector2(130, 12), 0.6, 15)
			await _frames(1)
	_check([0, 1, 3].all(func(role: int) -> bool: return _layers_playing(role).size() == 1 and _layers_playing(role)[0].strokes.size() == 5),
			"Con partitura, cada papel escrito tiene una sola capa, aunque sus trazos esten lejos")
	await _pick(2)
	for from in far:
		_line(from + Vector2(0, 30), from + Vector2(100, 40), 0.6, 15)
		await _frames(1)
	_check(_layers_playing(2).size() == 3, "  y el arpa, que improvisa, se reparte como siempre")

	# El violista pierde su ancla, después todo, y lo recupera.
	var before := _state()
	await _click(_ui("EraseButton"))
	_line(Vector2(110, 156), Vector2(270, 162), 0.99, 30)
	await _frames(1)
	_check(_layers_playing(1).size() == 1 and _layers_playing(1)[0].strokes.size() == 4, "Sin su primer trazo sigue siendo la misma capa")
	var cut := _state()
	await _click(_ui("EraseButton"))
	await _pick(1)
	_line(Vector2(640, 90), Vector2(760, 100), 0.6, 15)
	_check(_layers_playing(1).size() == 1 and _layers_playing(1)[0].strokes.size() == 5, "  y lo nuevo se le une")
	var added := _state()
	_canvas.undo()
	_check(_same_look(cut, _state()), "  Deshacer quita solo lo nuevo")
	_canvas.undo()
	_check(_same_look(before, _state()), "  y otra vez, devuelve lo borrado")
	_canvas.redo()
	_canvas.redo()
	_check(_same_look(added, _state()), "  Rehacer lo deja como estaba")
	_canvas.wipe()
	await _frames(1)
	_line(Vector2(900, 90), Vector2(1010, 100), 0.6, 15)
	_line(Vector2(100, 500), Vector2(210, 510), 0.6, 15)
	_check(_layers_playing(1).size() == 1 and _painting().pool.layers.size() == 1, "Tras la papelera, otra vez una sola")
	for i in 3:
		_canvas.undo()
	_check(_same_look(added, _state()), "  y al deshacerla vuelven todas, una por papel")

	# Al salir de la pieza, el reparto de siempre.
	_audio.set_scene(0)
	_audio.beat += 4.0
	await _frames(2)
	_canvas.clear()
	await _pick(1)
	for from in far.slice(0, 3):
		_line(from, from + Vector2(130, 12), 0.6, 15)
		await _frames(1)
	_check(_layers_playing(1).size() == 3, "Sin partitura, el reparto de siempre")
	_canvas.clear()


## Guardada y vuelta a abrir. En la carpeta de los tests.
func _check_piece_work() -> void:
	var id: int = await _start_piece()
	_keeper().folder = _works()
	for role: int in [1, 3, 0]:
		await _pick(role)
		_line(Vector2(150, 160), Vector2(400, 190), 0.6)
		await _frames(1)
		_line(Vector2(800, 420), Vector2(1000, 400), 0.6)
		_audio.beat += 1.0
		await _frames(1)
	var made := _final_look()
	var asked := _asked_of_engine()
	_keeper().flush(true)
	var path := _works().path_join(_files()[0])
	var text: String = _audio.get_scene_text(id)
	await _start_blank()
	_audio.set_scene(0)
	_audio.beat += 4.0
	await _frames(2)
	_audio.texts.erase(id) # Como en otra app, que no la conoce
	var ambient: SceneLibrary.Biome = SceneLibrary.wearing("ambient", _canvas._biomes.values())
	var offered := ambient.scenes.duplicate()
	_check(_canvas.open_work(path), "Una obra con partitura se guarda y se abre")
	var again: int = _canvas._scene
	_check(again != id and _audio.get_scene_text(again) == text and text.count("\nnote ") == 213 and text.count("\nplay ") == 4,
			"  con sus 213 notas y sus tramos")
	_check(_same_look(made, _final_look()) and _asked_of_engine() == asked and asked.size() == 3, "  y una capa por papel")
	_check(ambient.scenes == offered and _painting().dressed().key == "ambient", "  vestida de su bioma, que no la ofrece en la tira")
	_check(not _audio.playing and fposmod(_audio.beat, 4.0) == 3.0 and _canvas.tape.opening == 3.0, "El reloj espera parado en la primera nota")
	await _pick(1)
	_line(Vector2(560, 90), Vector2(700, 100), 0.6)
	await _frames(1)
	_check(_audio.playing and _layers_playing(1).size() == 1 and _layers_playing(1)[0].strokes.size() == 3, "Lo que se pinta despues se une a su capa")
	var further := _final_look()
	var replayed: Array = _replay(_tape_reel())[-1]
	replayed[1] = 0
	_check(_same_look(further, replayed), "Volver a verla da la misma obra, con las mismas capas")
	_keeper().folder = ""
	_remove_works()
	_canvas.clear()
	_audio.set_scene(0)
	_audio.beat += 4.0
	_canvas._playing = true
	_canvas._waiting = false
	_audio.set_playing(true)
	await _frames(2)


## Los tramos (`play`) callan al arpa y a la celesta. Lo que se pinta a mano con una de ellas la suelta, mientras quede algo.
func _check_piece_cues() -> void:
	var id: int = await _start_piece()
	var painting := _painting()
	await _wait_until(func() -> bool: return painting.background.wave >= 1.0 and painting.background.paper == painting.dressed().paper, 5.0)
	_audio.cue_orders.clear()
	var freed := func() -> Array:
			var roles := Array(_audio.freed)
			roles.sort()
			return roles
	_check(Array(_canvas._cued) == [2, 4], "La pieza dice que arpa y celesta tienen tramos")
	painting.begin_stroke(Brushes.DROPS, PICKS[2][1], Brushes.Nib.NORMAL, 1, Vector2(300, 200), 0.5, 0.3)
	painting.sound_drawing()
	painting.extend_to(Vector2(400, 210), 0.5)
	painting.finish_drawing()
	_check(painting.strokes.size() == 1 and not painting.strokes[0].is_free and _audio.cue_orders.is_empty(), "Lo que trae la obra respeta sus tramos")
	await _pick(1)
	_line(Vector2(700, 500), Vector2(900, 510), 0.6)
	_check(freed.call() == [], "  y pintar con otro instrumento no los toca")

	# Al apoyar el lápiz, y antes de que nazca su capa.
	await _pick(2)
	_button(Vector2(900, 100), true)
	_motion(Vector2(908, 101), 0.6)
	_check(freed.call() == [2] and _audio.cue_orders == [[2, false, 2]] and _audio.layers.size() == 3, "Con el lapiz aun apoyado, el arpa ya no espera, y la celesta si")
	_button(Vector2(908, 101), false)
	_check(freed.call() == [] and painting.strokes.size() == 2, "  y un roce descartado la devuelve a sus tramos")
	_canvas._sound_on_touch = false
	_button(Vector2(300, 215), true)
	for x in range(310, 420, 10):
		_motion(Vector2(x, 215), 0.6)
	_check(freed.call() == [], "Sin «Al tocar», espera a que se termine el trazo")
	_button(Vector2(420, 215), false)
	_canvas._sound_on_touch = true
	_check(freed.call() == [2] and _layers_playing(2).size() == 1, "  y al unirse a una capa callada, la suelta entera")
	_canvas.undo()
	_check(freed.call() == [], "Deshacer la devuelve a sus tramos")
	_canvas.redo()
	_check(freed.call() == [2], "  y Rehacer la suelta")
	_canvas.undo()

	# Con simetría es un solo trazo; con la goma, un trazo con huecos.
	_canvas._fold = 4
	_line(Vector2(260, 90), Vector2(500, 95), 0.6)
	_canvas._fold = 1
	var stroke: MusicalStroke = painting.strokes[-1]
	_check(painting.strokes.size() == 3 and stroke.copies.size() == 4 and stroke.is_free and freed.call() == [2], "Con simetria, todas sus copias son el mismo trazo libre")
	await _click(_ui("EraseButton"))
	var far := func(at: Vector2) -> Vector2: return stroke.copies[1] * at
	_line(far.call(Vector2(380, 70)), far.call(Vector2(380, 115)), 0.5, 10) # Desde una copia
	await _frames(1)
	var left := stroke.gone.count(0)
	_check(painting.strokes[-1] == stroke and stroke.gone.has(1) and left > 0 and stroke.gone[0] == 0 and stroke.gone[-1] == 0 and freed.call() == [2],
			"Partido en dos por la goma, desde una copia, los dos trozos siguen libres")
	_line(Vector2(245, 91), Vector2(350, 92), 0.99, 20)
	await _frames(1)
	_check(stroke in painting.strokes and stroke.gone.count(0) < left and freed.call() == [2], "  y con un solo trozo, tambien")
	_line(Vector2(515, 95), Vector2(340, 92), 0.99, 30)
	await _frames(1)
	_check(stroke not in painting.strokes and painting.strokes.size() == 2 and freed.call() == [], "Sin ninguno vivo, vuelven los tramos")
	_canvas.undo()
	_check(freed.call() == [2], "  y al recuperar el ultimo, se van")
	_canvas.undo()
	_canvas.undo()
	_check(not stroke.gone.has(1) and freed.call() == [2], "  igual que con el trazo entero")
	await _click(_ui("EraseButton"))

	_audio.beat += 1.0
	await _frames(1)
	await _pick(4)
	_line(Vector2(850, 300), Vector2(1000, 310), 0.6)
	await _frames(1)
	_check(freed.call() == [2, 4], "La celesta se suelta con lo suyo")
	_canvas.wipe()
	_check(freed.call() == [], "La papelera los devuelve a los dos")
	_canvas.undo()
	_check(freed.call() == [2, 4], "  y deshacerla, los suelta")

	# Repetida, guardada y vuelta a abrir.
	_state() # Deja las capas en orden: la papelera las devuelve al revés
	var made := _final_look()
	var replayed: Array = _replay(_tape_reel())[-1]
	replayed[1] = 0
	_check(_same_look(made, replayed) and _replayed_cues.map(func(order: Array) -> Array: return order.slice(0, 2)) == [[2, false], [4, false]],
			"Volver a verla los suelta a los dos, cada uno con su trazo %s" % [_replayed_cues])
	_keeper().folder = _works()
	_canvas.tape.changes += 1
	_keeper().flush(true)
	var path := _works().path_join(_files()[0])
	var file: WorkFile = WorkFile.read(path)
	_check(file.head.format == 2 and file.state.strokes.map(func(data: Dictionary) -> bool: return data.get("free", false)) == [false, false, true, true],
			"En el archivo solo van marcados los suyos, con el formato de siempre")
	await _start_blank()
	_check(freed.call() == [], "Un lienzo en blanco no suelta a nadie")
	_check(_canvas.open_work(path) and freed.call() == [2, 4] and _canvas._scene == id, "Al abrirla, siguen sueltos")
	_check(_audio.cue_orders.slice(-2).all(func(order: Array) -> bool: return order[2] == 0), "  desde antes de que haya capas")
	replayed = _replay(_tape_reel())[-1]
	replayed[1] = 0
	_check(_same_look(made, replayed) and _replayed_cues.size() == 2, "  y su cinta tambien lo recuerda")
	_keeper().folder = ""
	_remove_works()
	_canvas.clear()
	_check(freed.call() == [] and _audio.errors == 0, "Ninguna orden de mas, ni repetida")

	_audio.set_scene(0)
	_audio.beat += 4.0
	_canvas._playing = true
	_canvas._waiting = false
	_audio.set_playing(true)
	await _frames(2)
	await _pick(2)
	_line(Vector2(300, 200), Vector2(420, 210), 0.6)
	_check(painting.strokes.size() == 1 and not painting.strokes[0].is_free and freed.call() == [], "En una escena sin tramos, nada de esto")
	_canvas.clear()


## La repetición empieza en la primera nota, y lo que se quita son compases enteros.
func _check_piece_tape() -> void:
	var tape := Tape.new()
	tape.opening = 3.0
	tape.enter_scene(7, 48.0)
	tape.advance(3.3, 3.0, false) # Pensando antes de empezar: el reloj, parado en la primera nota
	var made := RefCounted.new()
	tape.begin(Tape.Kind.STROKE, true, {brush = 1, pigment = 6, nib = 1, fold = 1, grain = 0.0, center = Vector2.ZERO})
	tape.advance(0.0, 3.0, true)
	for i in 5:
		tape.sample(Vector2(10 * i, 0), 0.5)
		tape.advance(0.1, 3.0 + 0.2 * (i + 1), true)
	tape.close(made)
	var reel := tape.reel({7: 104.0}, {7: {written = PackedInt32Array([1]), opening = 3.0}})
	_check(is_equal_approx(reel.takes[0].start, 3.0) and is_equal_approx(reel.takes[0].end, 4.0) and reel.beats == 104.0,
			"La repeticion empieza en la primera nota (%.2f a %.2f, %.0f beats)" % [reel.takes[0].start, reel.takes[0].end, reel.beats])
	_check(is_equal_approx(tape.reel({7: 104.0}).takes[0].start, 3.0), "  y el trazo cae en el punto del compas en el que se hizo")


# --- «La gran ola» (great_wave.gd) ---------------------------------------------------------------


func _wave_piece() -> Dictionary:
	return _audio.load_scene(FileAccess.get_file_as_string(GreatWave.PIECE))


## Lo que tiene que cumplir la tabla de docs/HISTORY.md, sin pintar nada.
func _check_wave_gestures() -> void:
	var notes: Array = _audio.get_scene_notes(_wave_piece().id)
	var data := func(from: Array) -> Array:
			return GreatWave.painter(from).gestures.map(
					func(gesture: ScorePainter.Gesture) -> Array: return [gesture.times, gesture.points, gesture.pressures, gesture.grain])
	var made: Array = data.call(notes)
	_check(notes.size() == 213 and made == data.call(notes), "Las mismas notas dan los mismos gestos (%d)" % made.size())
	var others := notes.map(func(note: Dictionary) -> Dictionary: return note.merged({midi = 140 - note.midi}, true) if note.role == 3 else note)
	var changed := range(made.size()).filter(func(i: int) -> bool: return data.call(others)[i][1] != made[i][1])
	var gestures := GreatWave.painter(notes).gestures
	_check(not changed.is_empty() and changed.all(func(i: int) -> bool: return gestures[i].guide.brush == Brushes.PENCIL),
			"  y otra melodia, otros trazos de lapiz, y solo de lapiz (%d)" % changed.size())

	var alone := true
	var inside := true
	var steady := true
	var sheet := Rect2(Vector2.ZERO, GreatWave.CANVAS)
	for i in gestures.size():
		var gesture := gestures[i]
		alone = alone and gesture.to > gesture.from and (i == 0 or gesture.from > gestures[i - 1].to)
		inside = inside and Array(gesture.points).all(func(point: Vector2) -> bool: return sheet.has_point(point))
		steady = steady and Array(gesture.pressures).all(func(pressure: float) -> bool: return pressure > 0.0 and pressure < 1.0)
	_check(alone, "Un solo lapiz: ningun gesto empieza antes de que acabe el anterior")
	_check(inside and steady, "  ni se sale del lienzo, ni aprieta de mas")
	_check(gestures[0].from == 3.0 and gestures[-1].to <= GreatWave.LAST_BEAT, "Del beat 3 al %.1f, como muy tarde el 88" % gestures[-1].to)

	var by_role: Array[Array] = [[], [], [], [], []]
	for gesture in gestures:
		if gesture.guide.brush >= 0:
			by_role[Brushes.role_of(gesture.guide.brush, gesture.guide.color)].append(gesture)
	_check([0, 1, 3].all(func(role: int) -> bool: return by_role[role][0].to <= 4.0), "Clarinete, viola y cello estan ya en la anacrusa")
	var within := func(role: int, times: Array) -> bool:
			return by_role[role].size() > 0 and by_role[role].all(func(gesture: ScorePainter.Gesture) -> bool:
					return times.any(func(span: Array) -> bool: return gesture.from >= span[0] and gesture.to <= span[1]))
	_check(within.call(2, [[28.0, 39.0], [65.0, 91.0]]) and within.call(4, [[66.0, 71.5], [76.0, 81.0]]), "Arpa y celesta se pintan solo mientras suenan")
	var shapes := gestures.filter(func(gesture: ScorePainter.Gesture) -> bool: return gesture.guide.brush < 0).size()
	_check(gestures.size() - shapes <= Painting.MAX_STROKES and shapes <= 64, "Caben: %d trazos y %d formas" % [gestures.size() - shapes, shapes])


## Pintada entera, y repetida desde su cinta.
func _check_wave_painted() -> void:
	var piece := _wave_piece()
	var paintings: Array[Painting] = []
	var tape := Tape.new()
	var reel: Reel
	for turn in 2:
		var score: FakeAudioBridge = _audio.new_score()
		root.add_child(score)
		var painting := Replay.new_painting(score, MusicalStroke.Pace.BLIND, SceneLibrary.wearing(GreatWave.BIOME, []), GreatWave.CANVAS, GreatWave.CANVAS)
		root.add_child(painting.get_parent())
		await _frames(1)
		paintings.append(painting)
		if turn == 0:
			GreatWave.prepare(painting, tape, piece)
			var painter := GreatWave.painter(_audio.get_scene_notes(piece.id))
			while not painter.paint_to(painting, score.beat) and score.beat < piece.beats:
				painting.advance(1.0 / 60.0)
				score.advance(1.0 / 60.0)
			reel = tape.reel({piece.id: piece.beats}, {piece.id: piece})
		else:
			reel.open(painting)
			while score.beat < reel.beats:
				reel.play_to(painting, score.beat)
				painting.advance(1.0 / 30.0)
				score.advance(1.0 / 30.0)
		_check(score.errors == 0, "Pintada sin ordenes invalidas" if turn == 0 else "  y repetida, tampoco")
	var roles := paintings[0].pool.layers.map(func(layer: AudioLayer) -> int: return layer.role)
	roles.sort()
	_check(roles == [0, 1, 2, 3, 4], "Una sola capa por instrumento")
	_check(paintings[0].pool.layers.all(func(layer: AudioLayer) -> bool: return not layer.gesture.held or layer.role < 2), "  y ni arpa ni celesta en nota pedal")
	_check(reel.beats == piece.beats and is_equal_approx(reel.takes[0].start, 3.0), "La repeticion dura una vuelta de la pieza y empieza en la primera nota")
	var shipped: WorkFile = WorkFile.read(Notebook.CLASSICS.path_join("gran_ola.chroma-obra"))
	var inks := func(takes: Array) -> Array: return takes.filter(func(take: Tape.Take) -> bool: return take.has_ink()).map(func(take: Tape.Take) -> Array: return [take.points, take.pressures])
	_check(inks.call(Work.takes_of(shipped, [piece.id], {piece.id: SceneLibrary.wearing(GreatWave.BIOME, [])})) == inks.call(tape.takes),
			"La que trae la app es esta misma: si no, hay que rehacerla (great_wave_make.gd --install)")
	const FUJI_AND_MIST := [LandShape.Tool.HILL, LandShape.Tool.SKY]
	var painted := tape.takes.filter(func(take: Tape.Take) -> bool: return take.kind == Tape.Kind.SHAPE).map(func(take: Tape.Take) -> int: return take.settings.tool)
	var kept: Array = shipped.state.shapes.map(func(shape: Dictionary) -> int: return shape.tool)
	_check(kept == painted and _land_tools(paintings[0]) == painted and _land_tools(paintings[1]) == painted and kept.rfind(FUJI_AND_MIST[1]) > kept.find(FUJI_AND_MIST[0]),
			"  con cada forma encima de las anteriores: la bruma, sobre el Fuji (%s)" % [kept])
	_check(not (shipped.takes + tape.takes).any(func(take: Variant) -> bool: return take.settings.has("sorted")), "  porque ninguna toma lleva la marca de las nuevas")
	var levels := paintings[1].levels
	_check(is_equal_approx(levels[4], GreatWave.LATER[-1][2]) and levels[4] < GreatWave.LEVELS[4] and levels[2] == GreatWave.LEVELS[2], "La celesta baja en su segunda entrada, tambien repetida")
	var looks := paintings.map(func(painting: Painting) -> Array: return _look_of(painting, false))
	_check(_same_look(looks[0], looks[1]) and looks[0].size() > 70, "  y da la misma obra, dato a dato (%d partes)" % looks[0].size())
	for painting in paintings:
		painting.audio.queue_free()
		painting.get_parent().queue_free()
	await _frames(1)


# --- Ventanas de otro tamaño ------------------------------------------------------------


const WINDOWS := {"mayor": Vector2i(1500, 850), "menor": Vector2i(640, 360), "4:3": Vector2i(800, 600), "ultrapanoramica": Vector2i(1500, 640)}


func _resize_to(size: Vector2i) -> void:
	if DisplayServer.get_name() == "headless":
		root.content_scale_size = size
	else:
		root.size = size
	await _frames(3)


## Un trazo dado en unidades de la obra, desde la ventana que haya.
func _line_in_work(from: Vector2, to: Vector2, pressure: float, steps := 40) -> void:
	_line(_painting().to_window(from), _painting().to_window(to), pressure, steps)


## Lo mismo, punto a punto, salvo el redondeo de ir y volver de la ventana.
func _same_points(a: PackedVector2Array, b: PackedVector2Array, slack := 0.05) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if a[i].distance_to(b[i]) > slack:
			return false
	return true


func _check_window_fit() -> void:
	await _start_blank()
	var painting := _painting()
	_check(root.canvas_transform == Transform2D.IDENTITY and painting.zoom == 1.0 and painting.view == Rect2(Vector2.ZERO, SIZE)
			and painting.canvas == Vector2(SIZE), "En la ventana en la que nace, la obra no se escala ni se mueve")
	for title: String in WINDOWS:
		await _resize_to(WINDOWS[title])
		_check(painting.canvas == Vector2(WINDOWS[title]) and root.canvas_transform == Transform2D.IDENTITY, "Con el lienzo vacio, la obra mide lo que la ventana (%s)" % title)
	await _resize_to(SIZE)
	await _paint_a_piece()
	var look := _final_look()
	var asked := str(_asked_of_engine())
	_check(painting.room == Vector2.ZERO, "Sin margenes a la vista no se guarda ninguno")
	for title: String in WINDOWS:
		var window: Vector2i = WINDOWS[title]
		await _resize_to(window)
		var zoom := minf(window.x / float(SIZE.x), window.y / float(SIZE.y))
		var shown := Rect2(painting.to_window(Vector2.ZERO), painting.canvas * painting.zoom)
		_check(painting.canvas == Vector2(SIZE) and is_equal_approx(painting.zoom, zoom) and Rect2(Vector2.ZERO, window).grow(0.1).encloses(shown)
				and shown.get_center().distance_to(0.5 * window) <= 1.0, "Pintada, se encaja entera y centrada (%s: x %.3f)" % [title, painting.zoom])
		var over := root.canvas_transform * painting.view
		_check(over.position.length() < 0.01 and over.size.distance_to(window) < 0.01 and painting.view.grow(0.01).encloses(Rect2(Vector2.ZERO, SIZE)),
				"  y se ve lo que cabe en la ventana, con los margenes (%s)" % painting.view)
		var background := painting.background
		_check(background._day.size == Vector2(window) and background.night_sheet.get_rect().is_equal_approx(painting.view)
				and background.night_stage.canvas_transform == root.canvas_transform and background.landscape._stages[0].size == window, "  el fondo la llena")
		_check(_canvas.get_node("%Toolbar").get_global_transform_with_canvas().get_scale() == Vector2.ONE, "  y la barra no escala")
	_check(_same_look(look, _final_look()) and str(_asked_of_engine()) == asked, "Cambiar de ventana no toca ni el dibujo ni lo que suena")
	await _resize_to(SIZE)
	_check(root.canvas_transform == Transform2D.IDENTITY and painting.view == Rect2(Vector2.ZERO, SIZE), "Y de vuelta a la suya, ni escala ni se mueve")

	# Con algo que deshacer o rehacer, la obra sigue siendo la misma.
	await _start_blank()
	_line(Vector2(300, 200), Vector2(600, 260), 0.6)
	_canvas.undo()
	await _resize_to(WINDOWS["4:3"])
	_check(painting.canvas == Vector2(SIZE), "Vacia, pero con algo que rehacer, conserva su tamano")
	_canvas.redo()
	_canvas.wipe()
	await _frames(2)
	_check(painting.canvas == Vector2(SIZE), "  y tambien tras la papelera")
	_painting().clear(false)
	_check(painting.canvas == Vector2(WINDOWS["4:3"]) and painting.zoom == 1.0, "  sin nada que pueda volver, toma el de la ventana")
	await _resize_to(SIZE)


func _check_window_pen() -> void:
	var painting := _painting()
	var paths: Array[PackedVector2Array] = []
	var cuts: Array[PackedByteArray] = []
	var lands: Array[PackedVector2Array] = []
	var pushes: Array[Vector2] = []
	for title: String in ["la suya"] + WINDOWS.keys():
		await _resize_to(SIZE)
		await _start_blank()
		await _pick(3)
		_line(Vector2(60, 60), Vector2(120, 60), 0.5) # Fija el tamaño
		if WINDOWS.has(title):
			await _resize_to(WINDOWS[title])
		_line_in_work(Vector2(300, 200), Vector2(800, 300), 0.6)
		paths.append(painting.strokes[-1].points)
		_canvas._set_mode(_canvas.Mode.ERASE)
		var at := painting.to_window(Vector2(550, 250))
		_button(at, true)
		_motion(at + Vector2(1, 0), 0.5)
		await _frames(2)
		var cursor: Node2D = _canvas._eraser_cursor
		if WINDOWS.has(title) and title == "menor":
			_check(cursor.get_global_transform_with_canvas().origin.distance_to(at + Vector2(1, 0)) < 0.5
					and absf(cursor.radius * cursor.get_global_transform_with_canvas().get_scale().x - cursor.radius * painting.zoom) < 0.01, "El cursor de la goma esta bajo el lapiz y crece o encoge con la obra")
		_button(at + Vector2(1, 0), false)
		cuts.append(painting.strokes[-1].gone)
		_canvas._set_mode(_canvas.Mode.DEFORM)
		while painting.field.strength > 0.0:
			await _frames(1)
		var from := painting.to_window(Vector2(760, 285))
		_button(from, true)
		for i in 6:
			_motion(from + Vector2(0, 4 * i) * painting.zoom, 0.8)
			await _frames(1)
		pushes.append(painting.field.position)
		_button(from, false)
		_canvas._set_mode(_canvas.Mode.PAINT)
		_canvas._set_land(true)
		_canvas._tool = LandShape.Tool.HILL
		_line_in_work(Vector2(200, 400), Vector2(700, 380), 0.6)
		lands.append(painting.landscape.shapes[-1].points)
		_canvas._tool = LandShape.Tool.BLOT
		_canvas._set_land(false)
	var titles := ["la suya"] + WINDOWS.keys()
	for i in range(1, titles.size()):
		_check(_same_points(paths[0], paths[i]) and _same_points(lands[0], lands[i]), "El mismo gesto deja el mismo trazo y la misma forma (%s)" % titles[i])
		_check(cuts[0].count(1) > 0 and absi(cuts[0].count(1) - cuts[i].count(1)) <= 1, "  la goma se lleva lo mismo (%d y %d puntos)" % [cuts[0].count(1), cuts[i].count(1)])
		_check(pushes[0].distance_to(pushes[i]) < 1.0, "  y el empuje cae en el mismo sitio")

	# La ventana cambia a mitad de un trazo.
	await _resize_to(SIZE)
	await _start_blank()
	_button(Vector2(300, 200), true)
	for i in range(1, 11):
		_motion(Vector2(300 + 20 * i, 200), 0.6)
	await _resize_to(WINDOWS["4:3"])
	for i in range(11, 21):
		_motion(painting.to_window(Vector2(300 + 20 * i, 200)), 0.6)
	_button(painting.to_window(Vector2(700, 200)), false)
	var straight := painting.strokes.size() == 1
	for point in painting.strokes[0].points if straight else PackedVector2Array():
		straight = straight and absf(point.y - 200.0) < 0.1 and point.x >= 299.9 and point.x < 700.1
	_check(straight and painting.canvas == Vector2(SIZE), "Redimensionar a mitad de un trazo no lo rompe")
	await _resize_to(SIZE)


func _check_window_margins() -> void:
	var painting := _painting()
	for title: String in ["ultrapanoramica", "4:3"]:
		var axis := 0 if title == "ultrapanoramica" else 1
		await _resize_to(SIZE)
		await _start_blank()
		await _pick(3)
		_line(Vector2(500, 300), Vector2(560, 300), 0.5)
		await _resize_to(WINDOWS[title])
		var view := painting.view
		var zoom := painting.zoom
		var edge := view.position + Vector2(12, 12)
		_line_in_work(edge, edge + (Vector2(20, 300) if axis == 0 else Vector2(300, 20)), 0.6)
		await _frames(2)
		var stroke := painting.strokes[-1]
		_check(stroke.points[0].distance_to(edge) < 0.1 and stroke.points[0][axis] < 0.0, "Se pinta tambien en los margenes, sin recortar (%s: %s)" % [title, stroke.points[0].round()])
		var layer: FakeAudioBridge.Layer = _audio.layers[stroke.layer_id]
		_check(stroke.pan >= -1.0 and stroke.pan <= 1.0 and absi(layer.register_shift) <= 7 and layer.cycle in [0.0, 1.0, 2.0, 4.0, 8.0] and _audio.errors == 0,
				"  y al motor no le llega nada fuera de sus limites (paneo %.2f, registro %d, motivo %.0f)" % [stroke.pan, layer.register_shift, layer.cycle])
		_check(stroke.room[axis] > 0.0 and stroke.room[1 - axis] == 0.0 and painting.room == stroke.room and painting.zoom == zoom and painting.view == view,
				"  guarda cuanto se sale (%s) y la vista no se mueve" % stroke.room)
		var asked := str(_asked_of_engine())
		await _resize_to(SIZE)
		var whole := Rect2(Vector2.ZERO, SIZE).grow_individual(painting.room.x, painting.room.y, painting.room.x, painting.room.y)
		_check(painting.zoom < 1.0 and painting.view.grow(0.01).encloses(whole) and painting.view.has_point(stroke.points[0])
				and painting.view.get_center().distance_to(0.5 * SIZE) < 0.01, "En la suya se encoge un poco para que entre, y sigue centrada (x %.3f)" % painting.zoom)
		_canvas.undo()
		await _frames(2)
		_check(painting.room == Vector2.ZERO and root.canvas_transform == Transform2D.IDENTITY, "  sin ese trazo, el margen desaparece")
		_canvas.redo()
		await _frames(2)
		_check(painting.room == stroke.room and painting.zoom < 1.0 and str(_asked_of_engine()) == asked, "  y vuelve con el")
		painting.erasure = null
		painting.erase_stroke(stroke)
		painting.erasure = null
		painting._erased_something()
		await _frames(2)
		_check(painting.room == Vector2.ZERO and painting.zoom == 1.0, "  borrado entero, tambien se va")

	# Lo que no se vio no cuenta: ni lo que se sale de la ventana ni las copias que caen fuera.
	await _resize_to(SIZE)
	await _start_blank()
	await _pick(3)
	_button(Vector2(60, 300), true)
	for i in range(1, 11):
		_motion(Vector2(60 - 20 * i, 300), 0.6)
	_button(Vector2(-140, 300), false)
	_check(painting.strokes[-1].points[-1].x < -100.0 and painting.strokes[-1].room == Vector2.ZERO, "Un trazo que se sale de la ventana no pide margen")
	_canvas._fold = 8
	_line(Vector2(100, 200), Vector2(180, 300), 0.6)
	_check(painting.strokes[-1].copies.size() == 8 and painting.strokes[-1].room == Vector2.ZERO, "  ni las copias a 8x que no se veian")
	await _resize_to(WINDOWS["4:3"])
	var margin := -painting.view.position.y
	_line_in_work(Vector2(200, 250), Vector2(260, 300), 0.6)
	var star := painting.strokes[-1]
	var worst := 0.0
	for copy in star.copies:
		for point in star.points:
			var at := copy * point
			if painting.view.has_point(at):
				worst = maxf(worst, maxf(-at.y, at.y - SIZE.y))
	_check(worst > 0.0 and star.room.y >= worst and star.room.y <= margin + 0.001 and star.room.x == 0.0, "  y si se ven, si (%.0f de %.0f px)" % [star.room.y, margin])
	_check(star.mirror_center == 0.5 * Vector2(SIZE) and star.copies == Mirror.copies(8, 0.5 * Vector2(SIZE)), "La simetria es la del centro de la obra")
	await _frames(2)
	var guides: Node2D = _canvas._guides
	_check(guides.canvas == Vector2(SIZE) and guides.view == painting.view, "  y sus guias llegan hasta los margenes")
	_canvas._fold = 1
	await _resize_to(SIZE)


func _check_window_hills() -> void:
	var painting := _painting()
	var land := painting.landscape
	for fold: int in [1, 4, 8]:
		await _resize_to(SIZE)
		await _start_blank()
		_canvas._set_land(true)
		_canvas._tool = LandShape.Tool.HILL
		_canvas._fold = fold
		_line(Vector2(5, 420), Vector2(1147, 400), 0.6)
		_line(Vector2(300, 480), Vector2(800, 460), 0.6)
		var side := land.shapes[0]
		var alone := land.shapes[1]
		var before := var_to_str([side._bodies, alone._bodies])
		var area := side.area(painting.view)
		_check(Rect2(Vector2.ZERO, SIZE).encloses(area), "Colinas a %dx: en su ventana no ocupan mas que ella" % fold)
		var inside := 0
		for x in range(1, SIZE.x, 36):
			for y in range(1, SIZE.y, 36):
				for part in side._skirt + alone._skirt:
					inside += int(Geometry2D.is_point_in_polygon(Vector2(x, y), part))
		_check(inside == 0, "  lo que se anade queda siempre fuera de la obra")
		for title: String in WINDOWS:
			await _resize_to(WINDOWS[title])
			var view := painting.view
			var reaches := true
			for i in 21: # Por todo el borde de abajo, y por los lados hasta la altura a la que se dibujó
				reaches = reaches and side.touches(Vector2(lerpf(view.position.x + 1.0, view.end.x - 1.0, i / 20.0), view.end.y - 1.0), 0.0)
				var y := lerpf(425.0, view.end.y - 1.0, i / 20.0)
				reaches = reaches and side.touches(Vector2(view.position.x + 1.0, y), 0.0) and side.touches(Vector2(view.end.x - 1.0, y), 0.0)
			reaches = reaches and alone.touches(Vector2(550, view.end.y - 1.0), 0.0)
			_check(reaches and view.grow(2.0).encloses(side.area(view)) and side.area(view).end.y >= view.end.y - 0.01, "  llegan al borde de la ventana (%s: %s de %s)" % [title, side.area(view), view])
		_check(var_to_str([side._bodies, alone._bodies]) == before, "  y su contorno no cambia")
		_check(side.room == Vector2.ZERO and alone.room == Vector2.ZERO, "  ni piden margen por ello")
	# Pintada ya desde un margen.
	_canvas._fold = 1
	await _resize_to(SIZE)
	await _start_blank()
	_canvas._set_land(true)
	_canvas._tool = LandShape.Tool.HILL
	_line(Vector2(400, 500), Vector2(600, 500), 0.6)
	await _resize_to(WINDOWS["ultrapanoramica"])
	var left := painting.view.position.x
	_line_in_work(Vector2(left + 20, 300), Vector2(500, 420), 0.6, 60)
	var hill := land.shapes[-1]
	var full := true
	for i in 30:
		var x := lerpf(left + 2.0, 480.0, i / 29.0)
		full = full and hill.touches(Vector2(x, maxf(300.0, lerpf(300.0, 420.0, (x - left - 20.0) / (480.0 - left))) + 14.0), 0.0) and hill.touches(Vector2(x, 640.0), 0.0)
	_check(hill.points[0].x < -20.0 and hill.room.x > 0.0 and full, "Una colina que nace en un margen esta llena por debajo (%s)" % hill.room)
	_canvas._set_land(false)
	_canvas._tool = LandShape.Tool.BLOT
	await _resize_to(SIZE)


func _check_window_works() -> void:
	var painting := _painting()
	_canvas.works_folder = _works()
	_keeper().folder = _works()
	var take_cover: Callable = _keeper().take_cover
	_keeper().take_cover = func(done: Callable) -> void: done.call(PackedByteArray())
	await _start_blank()
	await _paint_a_piece()
	var asked := str(_asked_of_engine())
	_keeper().flush(true)
	var look := _final_look()
	var path := _works().path_join(_files()[-1]) if not _files().is_empty() else ""
	var data: WorkFile = WorkFile.read(path)
	_check(Work.canvas_of(data.head) == Vector2(SIZE) and not data.head.has("room") and data.state.strokes.all(func(stroke: Dictionary) -> bool: return not stroke.has("room"))
			and data.state.shapes.all(func(shape: Dictionary) -> bool: return not shape.has("room")), "Sin nada en los margenes, el archivo es como antes")
	for title: String in WINDOWS:
		await _resize_to(WINDOWS[title])
		_check(_canvas.open_work(path) and painting.canvas == Vector2(SIZE) and _same_look(look, _final_look()) and str(_asked_of_engine()) == asked,
				"Guardada en una ventana y abierta en otra, es la misma obra (%s)" % title)
		_check(is_equal_approx(painting.zoom, minf(WINDOWS[title].x / float(SIZE.x), WINDOWS[title].y / float(SIZE.y))), "  encajada en ella")
		var landing := Notebook.landing(data.head, Vector2(WINDOWS[title]))
		_check(landing.distance_to(painting.canvas * painting.zoom) < 0.5, "  y su miniatura aterriza justo encima")

	# Con algo en los margenes, y vuelta a guardar.
	await _resize_to(WINDOWS["ultrapanoramica"])
	await _pick(3)
	_line_in_work(painting.view.position + Vector2(15, 40), painting.view.position + Vector2(40, 260), 0.6)
	await _frames(2)
	var room := painting.room
	look = _final_look()
	asked = str(_asked_of_engine())
	_keeper().flush(true)
	data = WorkFile.read(path)
	_check(room.x > 0.0 and Work.canvas_of(data.head) == Vector2(SIZE) and Work.room_of(data.head) == room, "Retocada en otra ventana, guarda su tamano y el margen (%s)" % room)
	await _resize_to(SIZE)
	_check(_canvas.open_work(path) and painting.room == room and _same_look(look, _final_look()) and str(_asked_of_engine()) == asked and painting.view.has_point(painting.strokes[-1].points[0]),
			"  y al abrirla no se recorta nada (x %.3f)" % painting.zoom)
	var shown := WorkCover.framed(painting.canvas, room)
	_check(is_equal_approx(shown.x / shown.y, SIZE.x / float(SIZE.y)) and shown.x >= SIZE.x + 2.0 * room.x - 0.01
			and Notebook.landing(data.head, SIZE).distance_to(shown * painting.zoom) < 0.5, "  la miniatura tiene la forma de la obra, con los margenes dentro")
	_canvas._start_anew()
	_check(painting.canvas == Vector2(SIZE) and painting.room == Vector2.ZERO and painting.zoom == 1.0, "Un lienzo nuevo vuelve a medir lo que la ventana")
	_keeper().take_cover = take_cover
	_keeper().folder = ""
	_canvas.works_folder = ""
	_remove_works()


func _check_window_replay() -> void:
	var painting := _painting()
	var replay := _replayer()
	await _start_blank()
	await _paint_a_piece()
	await _resize_to(WINDOWS["ultrapanoramica"])
	await _pick(3)
	_line_in_work(painting.view.position + Vector2(15, 40), painting.view.position + Vector2(40, 260), 0.6)
	await _frames(2)
	_canvas._change_paper(Papers.GARDEN, 0, painting.to_window(Vector2(300, 100)))
	_check((_canvas.tape.takes[-1].settings.origin as Vector2).distance_to(Vector2(300, 100)) < 0.01, "El origen de un cambio de fondo queda en la cinta en unidades de la obra")
	var look := _final_look()
	_canvas._open_replay()
	while not replay.is_ready:
		await _frames(1)
	replay.begin_drag(replay.duration)
	await _frames(2)
	while not replay.has_arrived:
		await _frames(1)
	var again := _look_of(replay.painting, false)
	again[1] = 0
	_check(not replay.has_diverged and _same_look(look, again), "Volver a ver da la misma obra en otra ventana")
	_check(replay.painting.canvas == painting.canvas and replay.painting.room == painting.room and replay.painting.zoom == painting.zoom and replay.painting.view == painting.view, "  encajada igual que el lienzo")
	await _resize_to(WINDOWS["4:3"])
	_check(replay.painting.get_viewport().size == WINDOWS["4:3"] and is_equal_approx(replay.painting.zoom, painting.zoom) and replay.painting.view.is_equal_approx(painting.view)
			and replay._view.get_global_rect().size == Vector2(WINDOWS["4:3"]), "  y sigue a la ventana si cambia mientras se ve")
	replay.end_drag()
	replay.film.read_frame = func(_texture: ViewportTexture, _done: Callable) -> void: pass
	_check(replay.save_film("C:/videos/margen.mp4"), "El video se empieza a guardar")
	var film: Painting = replay.film._painting
	var whole := Rect2(Vector2.ZERO, SIZE).grow_individual(painting.room.x, painting.room.y, painting.room.x, painting.room.y)
	_check(replay.film.size == Vector2i(1920, 1080) and film.view.grow(0.01).encloses(whole) and film.canvas == painting.canvas and is_equal_approx(film.view.size.aspect(), 16.0 / 9.0),
			"  con las medidas de siempre, y lo de los margenes dentro (%s)" % film.view)
	replay.film.cancel()
	_canvas._close_replay()
	await _seconds(0.5)
	_canvas.undo()
	await _frames(2)
	_canvas._open_replay()
	while not replay.is_ready:
		await _frames(1)
	replay.save_film("C:/videos/entera.mp4")
	film = replay.film._painting
	_check(film.zoom == 1.0 and film.view == Rect2(Vector2.ZERO, SIZE) and replay.film.size == Vector2i(1920, 1080), "Sin nada en los margenes, el video es el de siempre")
	replay.film.cancel()
	_canvas._close_replay()
	await _seconds(0.5)
	await _resize_to(SIZE)


## Las dos imágenes, por casillas: la mayor diferencia de sus medias.
func _apart(a: Image, b: Image, height := 0.8) -> float:
	var worst := 0.0
	for y in range(0, int(a.get_height() * height) - 7, 8):
		for x in range(0, a.get_width() - 7, 8):
			var d := Vector3.ZERO
			for i in 64:
				var p := a.get_pixel(x + i % 8, y + i / 8)
				var q := b.get_pixel(x + i % 8, y + i / 8)
				d += Vector3(p.r - q.r, p.g - q.g, p.b - q.b) / 64.0
			worst = maxf(worst, d.abs()[d.abs().max_axis_index()])
	return worst


## La parte de la ventana que es la obra, a un tamaño fijo.
func _work_seen() -> Image:
	await RenderingServer.frame_post_draw
	var screen := _screen()
	screen.convert(Image.FORMAT_RGBA8)
	var painting := _painting()
	var part := screen.get_region(Rect2i(Rect2(painting.to_window(Vector2.ZERO), painting.canvas * painting.zoom)))
	part.resize(480, 270, Image.INTERPOLATE_LANCZOS)
	return part


## Trazos finos y anchos, de día y de noche: en una ventana de otro tamaño se ve lo mismo, más grande o más pequeño.
func _check_window_look() -> void:
	for paper: int in [Papers.SHEET, Papers.REEF]:
		var title := "noche" if Papers.at(paper).night else "papel"
		await _resize_to(SIZE)
		await _start_blank()
		_canvas.get_node("%Toolbar").visible = false
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.2)
		var row := 0
		for role in 5:
			var pigment: int = [2, 6, 7, 8, 14][role]
			var brush: int = PICKS[role][0]
			for nib: Brushes.Nib in [Brushes.Nib.FINE, Brushes.Nib.NORMAL]:
				_painting().begin_stroke(brush, pigment, nib, 1, Vector2(60, 60 + 48 * row), 0.05, 0.37)
				for i in range(1, 100):
					_painting().extend_to(Vector2(60 + 10 * i, 60 + 48 * row + 14 * sin(i * 0.25)), 0.05 + 0.75 * i / 100.0)
				_painting().finish_drawing()
				row += 1
		_canvas._playing = false
		_audio.set_playing(false)
		await _seconds(2.5)
		var here := await _work_seen()
		await _shot("ventana_%s_suya" % title)
		for window: Vector2i in [Vector2i(1500, 844), Vector2i(864, 486), Vector2i(576, 324), Vector2i(384, 216)]:
			await _resize_to(window)
			await _seconds(0.4)
			var there := await _work_seen()
			var apart := _apart(here, there, 1.0)
			await _shot("ventana_%s_%d" % [title, window.x])
			_check(apart < (0.12 if window.x > 400 else 0.16), "Se ve lo mismo a otro tamano (%s, %d px de ancho: %.3f)" % [title, window.x, apart])
		_canvas._playing = true
		_audio.set_playing(true)
	await _resize_to(SIZE)
	_canvas.get_node("%Toolbar").visible = true


## Con margenes, en cada ventana y de día y de noche: la vista entera y la miniatura.
func _check_window_cover() -> void:
	for paper: int in [Papers.HILLS, Papers.REEF]:
		var night := "noche" if Papers.at(paper).night else "papel"
		for title: String in WINDOWS:
			await _resize_to(SIZE)
			await _start_blank()
			await _paint_a_piece()
			_canvas._change_paper(paper, 0, Vector2.ZERO)
			await _resize_to(WINDOWS[title])
			await _seconds(2.0)
			var view := _painting().view
			_canvas._set_land(true)
			_canvas._tool = LandShape.Tool.HILL
			_line_in_work(Vector2(view.position.x + 4, 470), Vector2(view.end.x - 4, 500), 0.6, 80)
			_canvas._tool = LandShape.Tool.BLOT
			_canvas._set_land(false)
			_canvas._playing = false
			_audio.set_playing(false)
			_line_in_work(view.position + Vector2(10, 10), view.position + Vector2(60, 220), 0.6)
			await _seconds(1.5)
			await _shot("margen_%s_%s" % [night, title.replace(":", "x")])
			var got := []
			_keeper()._cover.ask(_painting(), func(pixels: PackedByteArray) -> void: got.append(pixels))
			for i in 20:
				await _frames(1)
			var cover := Image.new()
			var bytes := WorkCover.compress(got[0], Vector2(SIZE)) if got.size() == 1 else PackedByteArray()
			_check(not bytes.is_empty() and cover.load_webp_from_buffer(bytes) == OK and cover.get_size() == Vector2i(640, 360), "La miniatura conserva la forma de la obra (%s, %s)" % [night, title])
			if not _shots.is_empty() and not bytes.is_empty():
				cover.save_png(_shots.path_join("margen_%s_%s_miniatura.png" % [night, title.replace(":", "x")]))
			var blank := 0 # Sin fondo quedaría en negro, o transparente
			for y in [0, 1, 178, 358, 359]:
				for x in range(0, 640, 8):
					blank += int(cover.get_pixel(x, y).get_luminance() < (0.02 if night == "papel" else 0.0005))
			_check(blank == 0, "  sin huecos en el fondo (%d)" % blank)
			_canvas._playing = true
			_audio.set_playing(true)
	await _resize_to(SIZE)
	await _start_blank() # Sin paisaje ni margenes, para las medidas de la GPU que vienen detras
	await _pick(4)


# --- Trazos de arco ------------------------------------------------------------------------


func _hold_bow(pigment := 0) -> void:
	_canvas._brush = Brushes.CHARCOAL
	_canvas._pigments[Brushes.CHARCOAL] = pigment
	_canvas._touches[0] = Brushes.Touch.BOW
	_canvas._show_brush()


func _hold_loop() -> void:
	_canvas._touches[0] = Brushes.Touch.LOOP
	_canvas._show_brush()


## Un arco que dura de verdad `seconds`, por una recta y con el reloj a 120.
func _rub(from: Vector2, to: Vector2, pressure: float, seconds: float) -> void:
	_button(from, true)
	var began := Time.get_ticks_usec()
	var from_beat := _audio.beat
	var t := 0.0
	while t < 1.0:
		await process_frame
		t = minf((Time.get_ticks_usec() - began) * 1e-6 / seconds, 1.0)
		if _audio.playing:
			_audio.beat = from_beat + 2.0 * seconds * t
		_motion(from.lerp(to, t), pressure)
	_button(to, false)


func _check_bow_button() -> void:
	await _start_blank()
	_hold_loop()
	var paints: PaintBox = _canvas.get_node("%PaintBox")
	var drop: IconButton = _ui("PigmentButton")
	var label: Label = _ui("InstrumentLabel")
	await _pick(0)
	await _click(drop)
	await _seconds(0.4)
	_check(paints.get_node("%Touches").visible and paints._touch == Brushes.Touch.LOOP and not drop.is_strung, "Con el carbon, la caja enseña los dos toques, con el bucle marcado")
	var screen := Rect2(Vector2.ZERO, SIZE)
	_check(range(2).all(func(i: int) -> bool: return screen.encloses(paints.touch_of(i).get_global_rect())) and screen.encloses(paints._panel.get_global_rect())
			and not paints._panel.get_global_rect().intersects(_ui("Sheet").get_global_rect()), "  dentro de la pantalla y sin tapar la barra")
	await _click(paints.touch_of(Brushes.Touch.BOW))
	await _seconds(0.1)
	_check(paints._touch == Brushes.Touch.BOW and drop.is_strung and label.text.ends_with(" · arco"), "Con el arco, un hilo cruza la gota y la barra lo nombra (%s)" % label.text)
	_check(_ui("Swatches").get_child(0).get_meta("title", label.text) == label.text and screen.grow_individual(-8, 0, -8, 0).encloses(_ui("Sheet").get_global_rect()), "  y sigue cabiendo (%.0f px)" % _ui("Sheet").size.x)
	await _shot("arco_caja")
	await _pick(1)
	_check(not drop.is_strung and "arco" not in label.text, "Las demas herramientas no lo llevan")
	_line(Vector2(200, 200), Vector2(700, 220), 0.6)
	_check(not _painting().strokes[0].is_bowed and _audio.bows.is_empty(), "  ni pintan con el")
	await _pick(0)
	_check(drop.is_strung and paints._touch == Brushes.Touch.BOW, "El carbon recuerda el suyo")
	await _click(_ui("LandButton"))
	_check(not drop.is_strung and not paints.get_node("%Touches").visible, "En el paisaje no hay toque")
	await _click(_ui("LandButton"))
	_check(drop.is_strung, "  y al volver, sigue puesto")
	_hold_loop()


func _check_bow_live() -> void:
	await _start_blank()
	_hold_bow(0)
	_audio.section = 1
	_audio.section_beat = 5.25
	var added := _audio.added
	_button(Vector2(300, 162), true)
	_check(_audio.added == added + 1 and _audio.hand.size() == 6 and is_equal_approx(_audio.hand[3], 0.75) and _audio.hand[2] == 1, "Un arco frota la cuerda en el mismo evento de apoyar, a su altura y con su color")
	_check(is_equal_approx(_audio.hand[5], 600.0 / 1152.0 - 1.0), "  y con su paneo")
	_motion(Vector2(303, 324), 0.42)
	_check(Vector3(_audio.hand_path[-1][0], _audio.hand_path[-1][1], _audio.hand_path[-1][2]).is_equal_approx(Vector3(0.5, 0.42, 2.0 * 303.0 / 1152.0 - 1.0)), "Cada muestra del lapiz llega tal cual, sin el suavizado del dibujo")
	_audio.section_beat = 9.0
	await _rub_on(Vector2(303, 324), Vector2(700, 324), 0.42, 0.5)
	_check(_audio.hand.is_empty() and _audio.bows.size() == 1, "Al levantarlo, suelta la cuerda y deja su gesto")
	var bow: Array = _audio.bows.values()[0]
	var points: PackedFloat32Array = bow[4]
	_check(bow[1] == 1 and bow[2] == 5.25 and bow[5] == AudioLayer.WHOLE, "  en la seccion y el beat en los que se apoyo")
	_check(absf(points[-5] - 1.0) < 0.12 and points.size() / 5 in range(14, 20), "  a 30 puntos por segundo, en beats (%d puntos, %.2f beats)" % [points.size() / 5, points[-5]])
	var stroke: MusicalStroke = _painting().strokes[0]
	_check(stroke.bow.points == points and _canvas.tape.takes[-1].settings.bow == stroke.bow, "El trazo, su toma y el motor llevan el mismo gesto")
	var places := range(0, points.size(), 5).map(func(i: int) -> float: return points[i + Bow.PLACE])
	var sorted := places.duplicate()
	sorted.sort()
	_check(places == sorted and absf(places[-1] - (stroke.points.size() - 1)) < 1.5, "  con su sitio en la pincelada (%.1f de %d)" % [places[-1], stroke.points.size() - 1])
	var layer: FakeAudioBridge.Layer = _audio.layers[stroke.layer_id]
	await _frames(2)
	_check(layer.is_bowed and is_equal_approx(layer.cutoff, RoleSound.BOW_CUTOFF) and is_equal_approx(layer.reverb, RoleSound.BOW_REVERB) and is_equal_approx(layer.expression, RoleSound.BOW_EXPRESSION)
			and layer.gestures == 0, "Su capa suena como se aprobo, sin forma ni motivo")

	# En pausa: el beat no se mueve.
	_canvas.toggle_playing()
	_audio.section = 0
	_audio.section_beat = 3.0
	for y: float in [200.0, 300.0, 400.0]:
		await _rub(Vector2(400, y), Vector2(520, y), 0.6, 0.12)
	_check(_audio.bows.size() == 4 and _audio.bows.values().slice(1).all(func(each: Array) -> bool: return each[1] == 0 and each[2] == 3.0), "Los que se pintan en la misma pausa comparten beat: un acorde nota a nota")
	_canvas.toggle_playing()
	_audio.section_beat = -1.0

	# Con «Al tocar» apagado espera a levantarlo.
	var lowered := _audio.lowered
	_canvas._sound_on_touch = false
	await _rub(Vector2(600, 200), Vector2(720, 200), 0.6, 0.1)
	_canvas._sound_on_touch = true
	_check(_audio.lowered == lowered and _audio.bows.size() == 5, "Con «Al tocar» apagado no suena bajo el lapiz, pero deja su gesto")

	# Simetría: cuatro dibujos, una voz en el centro.
	_canvas._fold = 4
	await _rub(Vector2(900, 200), Vector2(1000, 200), 0.6, 0.1)
	_canvas._fold = 1
	await _frames(2)
	var last: Array = _audio.bows.values()[-1]
	_check(_painting().strokes[-1].copies.size() == 4 and _audio.bows.size() == 6 and is_equal_approx(last[4][3], 0.0) and layer.spread == 0.0 and layer.sends == Vector3.ZERO, "Con simetria se dibujan las copias, pero es una sola voz en el centro")
	_check(_audio.layers.size() == 1, "Todos en la misma capa")

	# El primero de todos pone la música en marcha y suena ya.
	_canvas.clear()
	_audio.beat = 0.0
	_canvas._hold_music()
	_button(Vector2(300, 300), true)
	_check(_audio.playing and not _audio.hand.is_empty() and _audio.bows.is_empty(), "El primer trazo pone la musica en marcha y frota sin esperar al reloj")
	_button(Vector2(300, 300), false)
	_check(_audio.layers.is_empty() and _audio.hand.is_empty() and not _audio.playing and _painting().bows.count(null) == 128, "  y si era un roce, todo vuelve a la espera, con su sitio libre")
	_canvas.toggle_playing()
	_hold_loop()


## Sigue con el lápiz ya apoyado.
func _rub_on(from: Vector2, to: Vector2, pressure: float, seconds: float) -> void:
	var began := Time.get_ticks_usec()
	var t := 0.0
	while t < 1.0:
		await process_frame
		t = minf((Time.get_ticks_usec() - began) * 1e-6 / seconds, 1.0)
		_motion(from.lerp(to, t), pressure)
	_button(to, false)


func _check_bow_still() -> void:
	await _start_blank()
	_hold_bow(6)
	_button(Vector2(500, 300), true)
	_motion(Vector2(500, 300), 0.3)
	await _seconds(0.1)
	_button(Vector2(500, 300), false)
	_check(_painting().strokes.is_empty() and _canvas.tape.is_empty() and _audio.layers.is_empty(), "Un toque breve y quieto sigue siendo un roce")

	_button(Vector2(500, 300), true)
	_motion(Vector2(500, 300), 0.3)
	await _seconds(0.5)
	var drawing := _painting().drawing
	_check(drawing != null and drawing._mesh.get_surface_count() == 1 and drawing.points.size() == 1, "Con el lapiz quieto, la mancha ya se ve")
	_motion(Vector2(500, 300), 0.8) # Solo cambia la presión
	await _seconds(0.5)
	_button(Vector2(500, 300), false)
	_check(_painting().strokes.size() == 1 and _audio.bows.size() == 1, "Un toque quieto de un segundo cuenta como trazo")
	if _painting().strokes.is_empty():
		return
	var stroke := _painting().strokes[0]
	var points: PackedFloat32Array = _audio.bows.values()[0][4]
	_check(stroke.points.size() == MusicalStroke.SPOT and absf(stroke.pressures[2] - 0.8) < 0.01 and stroke.center().distance_to(Vector2(500, 300)) < 1.0, "  y deja una mancha corta donde se apoyo, con lo mas que se apreto")
	var early := points[5 * 9 + 2]
	var late := points[5 * 22 + 2]
	_check(points.size() / 5 in range(28, 36) and absf(early - 0.3) < 0.01 and absf(late - 0.8) < 0.01, "  con su presion a cada momento (%d puntos: %.2f y %.2f)" % [points.size() / 5, early, late])
	var take: Tape.Take = _canvas.tape.takes[-1]
	var widest := 0.0
	for i in range(1, take.times.size()):
		widest = maxf(widest, take.times[i] - take.times[i - 1])
	_check(take.times.size() > 20 and widest < 0.25, "La cinta sigue apuntando con el lapiz quieto (%d muestras, %.2f beats entre dos)" % [take.times.size(), widest])
	_check(is_zero_approx(points[Bow.PLACE]) and is_equal_approx(points[-1], MusicalStroke.SPOT - 1), "La mancha entera es del gesto")

	# La goma, por mitades.
	await _click(_ui("EraseButton"))
	_press_at(stroke.points[4], 0.01)
	var mask: int = _audio.bows.values()[0][5] if not _audio.bows.is_empty() else 0
	_check(_painting().strokes.is_empty() and _audio.layers.is_empty() or mask > 0 and mask < AudioLayer.WHOLE, "Borrarla no deja nunca una capa sin nada que tocar")
	await _click(_ui("EraseButton"))

	# Se mueve menos de lo que mide un trazo, pero suena.
	_canvas.clear()
	_button(Vector2(500, 300), true)
	for i in 6:
		_motion(Vector2(500 + 2 * i, 300), 0.5)
		await _seconds(0.08)
	_button(Vector2(510, 300), false)
	_check(_painting().strokes.size() == 1 and _painting().strokes[0].points.size() == MusicalStroke.SPOT, "Apenas moverse da la misma mancha")
	_hold_loop()


func _check_bow_layers() -> void:
	await _start_blank()
	for i in 3: # Las tres del cello, lejos una de otra
		_canvas._brush = Brushes.CHARCOAL
		_hold_loop()
		_line(Vector2(80 + 420 * i, 150), Vector2(160 + 420 * i, 160), 0.6)
	_hold_bow()
	_line(Vector2(300, 300), Vector2(500, 300), 0.6)
	_check(_audio.layers.size() == 4 and _painting().pool.layers.filter(func(layer: AudioLayer) -> bool: return layer.is_bowed).size() == 1, "La capa de los arcos va aparte de las tres del cello")
	_hold_loop()
	_line(Vector2(310, 310), Vector2(500, 330), 0.6)
	_check(not _painting().strokes[-1].is_bowed and not _painting().pool.by_id(_painting().strokes[-1].layer_id).is_bowed, "  y un bucle encima de un arco no se une a ella")
	_canvas.clear()

	# Sin sitio: 8 capas de tres instrumentos y dos por estrenar, que tienen la suya reservada; caben dos más.
	for role: int in [0, 1, 3]:
		_hold(role)
		_hold_loop()
		for x: float in [80.0, 500.0, 920.0]:
			_line(Vector2(x, 80 + 120 * role), Vector2(x + 80, 90 + 120 * role), 0.6)
	var busy := _audio.layers.size()
	_hold_bow()
	_line(Vector2(300, 530), Vector2(500, 530), 0.6)
	var with_bow := _audio.layers.size()
	for role: int in [2, 4]:
		_hold(role)
		_line(Vector2(300, 60), Vector2(400, 60), 0.6)
	_check(busy == 9 and with_bow == 10 and _audio.layers.size() == 12, "El arco cabe sin quitar su ranura al arpa ni a la celesta (%d, %d y %d)" % [busy, with_bow, _audio.layers.size()])
	_canvas.undo()
	_canvas.undo()
	_canvas.undo()
	for x: float in [300.0]:
		_hold(2)
		_line(Vector2(x, 60), Vector2(x + 80, 60), 0.6)
		_line(Vector2(x + 500, 60), Vector2(x + 580, 60), 0.6)
	_check(_audio.layers.size() == 11, "Con once capas y la celesta por estrenar")
	_hold_bow()
	var takes: int = _canvas.tape.takes.size()
	var strokes := _painting().strokes.size()
	_line(Vector2(300, 530), Vector2(500, 530), 0.6)
	_check(_audio.layers.size() == 11 and _painting().strokes.size() == strokes and _canvas.tape.takes.size() == takes and _ui("CountLabel").modulate != Color.WHITE, "  un arco no entra, y parpadea el contador")
	_canvas.clear()

	# Los 128 sitios, tantos como trazos.
	for i in 128:
		_line(Vector2(100 + 5 * i, 100 + 3 * i), Vector2(140 + 5 * i, 100 + 3 * i), 0.6, 6)
	_check(_audio.bows.size() == 128 and _audio.layers.size() == 1, "Caben 128 arcos en una capa")
	_line(Vector2(300, 530), Vector2(500, 530), 0.6)
	_check(_audio.bows.size() == 128 and _painting().strokes.size() == 128, "  y uno mas no entra")
	_canvas.undo()
	_line(Vector2(300, 530), Vector2(500, 530), 0.6)
	_check(_audio.bows.size() == 128, "Deshacer uno deja su sitio")
	_canvas.wipe()
	_check(_audio.layers.is_empty() and _audio.bows.is_empty(), "La papelera se los lleva todos")
	_canvas.undo()
	_check(_audio.bows.size() == 128 and _painting().bows.count(null) == 0, "  y Deshacer los devuelve")
	_canvas.clear()
	_check(_painting().bows.count(null) == 128, "Empezar de cero libera los sitios")

	# En una pieza con partitura y tramos.
	_canvas._cued = PackedInt32Array([0])
	_line(Vector2(300, 530), Vector2(500, 530), 0.6)
	_check(not _painting().strokes[0].is_free and _audio.freed.is_empty(), "Un arco no suelta a su instrumento de los tramos de la pieza")
	_canvas._cued = PackedInt32Array()
	_canvas.clear()
	_hold_loop()


## El mismo gesto, con pantallas de 60, 144 y 240 Hz.
func _check_bow_cadence() -> void:
	var takes := []
	for rate: int in [60, 144, 240]:
		var stage := SubViewport.new()
		stage.size = SIZE
		stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var painting: Painting = load("res://scenes/painting.tscn").instantiate()
		var bridge := FakeAudioBridge.new()
		stage.add_child(bridge)
		painting.audio = bridge
		root.add_child(stage)
		stage.add_child(painting)
		painting.home = _brasas()
		var pen := func(t: float) -> Vector2: return Vector2(200.0 + 300.0 * t, 300.0 + 100.0 * sin(3.0 * t))
		var press := func(t: float) -> float: return 0.5 + 0.4 * sin(5.0 * t)
		painting.begin_stroke(0, 0, Brushes.Nib.NORMAL, 1, pen.call(0.0), press.call(0.0), 0.5, 0.5 * Vector2(SIZE), false, Brushes.Touch.BOW)
		painting.sound_drawing()
		for i in range(1, 2 * rate + 1):
			painting.advance(1.0 / rate)
			painting.extend_to(pen.call(float(i) / rate), press.call(float(i) / rate))
		painting.finish_drawing()
		takes.append(painting.strokes[0].bow.points)
		_check(bridge.errors == 0, "A %d Hz, %d puntos" % [rate, takes[-1].size() / 5])
		stage.free()
	var worst := 0.0
	for take: PackedFloat32Array in takes:
		if take.size() != takes[0].size():
			worst = INF
			break
		for i in take.size():
			if i % 5 != Bow.PLACE: # El sitio va con la cinta, que se suaviza muestra a muestra
				worst = maxf(worst, absf(take[i] - takes[0][i]))
	_check(takes[0].size() == 5 * 61 and worst < 0.01, "El mismo gesto da los mismos puntos con cualquier pantalla (%.4f)" % worst)


func _check_bow_eraser() -> void:
	await _start_blank()
	_hold_bow()
	# La mitad del tiempo en el primer cuarto del recorrido: los tramos van por tiempo.
	_button(Vector2(200, 300), true)
	var began := Time.get_ticks_usec()
	var t := 0.0
	while t < 1.0:
		await process_frame
		t = minf((Time.get_ticks_usec() - began) * 1e-6 / 1.2, 1.0)
		_motion(Vector2(200.0 + 800.0 * (0.5 * t if t < 0.5 else 0.25 + 1.5 * (t - 0.5)), 300.0), 0.6)
	_button(Vector2(1000, 300), false)
	_line(Vector2(200, 500), Vector2(900, 500), 0.6)
	var stroke := _painting().strokes[0]
	var slot := stroke.bow_slot
	var set_before: Array = _audio.bows[slot].duplicate()
	await _click(_ui("EraseButton"))
	_line(Vector2(380, 300), Vector2(150, 300), 0.3, 12)
	await _frames(2)
	var mask: int = _audio.bows[slot][5]
	var silent := 0
	for i in 32:
		silent += int(not mask & (1 << i))
	_check(mask == stroke.mask() and not mask & 1 and mask & (1 << 31) and silent in range(12, 18), "Borrar el principio calla los instantes en los que el lapiz paso por ahi (%d de 32 tramos)" % silent)
	_check(_audio.bows[slot].slice(0, 5) == set_before.slice(0, 5) and _audio.bow_masks > 0 and _audio.layers.values()[0].masks == 0, "  solo con su mascara, sin volver a mandar el gesto")
	_check(_audio.bows.values()[1][5] == AudioLayer.WHOLE, "  y el otro arco sigue entero")
	_canvas.undo()
	_check(_audio.bows[slot][5] == AudioLayer.WHOLE and stroke.mask() == AudioLayer.WHOLE, "Deshacer se lo devuelve")
	_canvas.redo()
	_check(_audio.bows[slot][5] == mask, "  y Rehacer lo vuelve a callar")
	_line(Vector2(1050, 300), Vector2(150, 300), 0.9, 60)
	_check(_painting().strokes.size() == 1 and not _audio.bows.has(slot) and _audio.layers.size() == 1 and _painting().bows[slot] == null, "Borrado entero, su sitio queda libre y la capa sigue con el otro")
	_line(Vector2(950, 500), Vector2(150, 500), 0.9, 60)
	_check(_audio.layers.is_empty() and _audio.bows.is_empty(), "  y con el ultimo se apaga")
	_canvas.undo()
	_canvas.undo()
	_check(_painting().strokes.size() == 2 and _audio.bows.size() == 2, "Deshacer los trae de vuelta, cada uno con su gesto")
	await _click(_ui("EraseButton"))

	# Los matices son de la capa.
	_canvas._set_shades(true)
	_line(Vector2(300, 500), Vector2(800, 500), 0.8, 40)
	_canvas._set_shades(false)
	await _frames(2)
	_check(_audio.layers.values()[0].sends.x > 0.3, "El Agua de un arco moja la capa entera (%.2f)" % _audio.layers.values()[0].sends.x)
	_canvas._show_brush()
	_hold_loop()


## Una pieza con arcos: en marcha, quietos, cortados y borrados.
func _paint_bows() -> void:
	_hold_bow(0)
	await _rub(Vector2(200, 500), Vector2(700, 460), 0.7, 0.5)
	_audio.beat += 2.0
	_hold_bow(11)
	await _rub(Vector2(500, 200), Vector2(503, 200), 0.6, 0.4) # Quieto
	_hold_loop()
	_canvas._pigments[0] = 0
	_line(Vector2(150, 550), Vector2(900, 540), 0.6)
	_hold_bow(5)
	_canvas._fold = 2
	await _rub(Vector2(700, 100), Vector2(900, 150), 0.5, 0.3)
	_canvas._fold = 1
	_audio.beat += 1.5
	await _frames(1)
	await _click(_ui("EraseButton"))
	_line(Vector2(400, 420), Vector2(400, 540), 0.4, 12)
	_line(Vector2(460, 200), Vector2(550, 200), 0.95, 12) # Entero, el quieto
	await _click(_ui("EraseButton"))
	_canvas._set_shades(true)
	_line(Vector2(500, 480), Vector2(680, 465), 0.8, 20)
	_canvas._set_shades(false)
	_hold_bow(2)
	await _rub(Vector2(300, 300), Vector2(600, 260), 0.9, 0.3)
	_audio.beat += 1.0
	await _frames(3)
	_hold_loop()


func _check_bow_history() -> void:
	await _start_blank()
	_audio.beat = 0.0
	await _paint_bows()
	_check(_painting().strokes.size() == 4 and _audio.bows.size() == 3 and _painting().history.size() == 8, "Una pieza con cuatro arcos, uno borrado, y un bucle (%d y %d)" % [_audio.bows.size(), _painting().history.size()])
	await _down_and_up("Los arcos")
	_canvas.wipe()
	await _down_and_up("Con la papelera")


func _check_bow_tape() -> void:
	await _start_blank()
	_audio.beat = 0.0
	await _frames(2)
	await _paint_bows()
	_hold_bow(0) # Uno quieto de más de un compás no es un rato muerto
	_button(Vector2(900, 400), true)
	_motion(Vector2(900, 400), 0.5)
	for i in 60:
		_audio.beat += 0.1
		await _frames(1)
		await _seconds(0.012)
	_button(Vector2(900, 400), false)
	_audio.beat += 40.0 # Este sí
	await _frames(2)
	_line(Vector2(900, 300), Vector2(1000, 300), 0.5)
	_hold_loop()
	var long: Tape.Take = _canvas.tape.takes.filter(func(take: Tape.Take) -> bool: return take.kind == Tape.Kind.STROKE)[-2]
	var made := _look_of(_painting(), false)
	var reel: Reel = _canvas.tape.reel({0: 64.0})
	var again: Tape.Take = reel.takes.filter(func(take: Tape.Take) -> bool: return take.kind == Tape.Kind.STROKE)[-2]
	_check(long.end - long.start > 5.9 and is_equal_approx(again.end - again.start, long.end - long.start), "Un arco quieto de seis beats dura lo mismo en la repeticion (%.2f)" % (again.end - again.start))
	var first := _replay(reel)
	var second := _replay(_canvas.tape.reel({0: 64.0}))
	_check(_same_look(made, first[-1]), "Repetida, la pieza con arcos es la misma, con los mismos gestos")
	_check(first == second, "  y siempre igual, en todo momento")
	_check(again.settings.bow == long.settings.bow, "El gesto no se vuelve a medir")

	# «Volver a ver», con sus dos pasadas a la vez.
	await _click(_ui("ReplayButton"))
	var replay := _replayer()
	await _wait_until(func() -> bool: return replay.is_ready, 12.0)
	_check(replay.is_ready and not replay.has_diverged and replay._score.errors == 0 and replay._score.lowered == 5 and replay._score.bows.size() == 5, "Volver a ver escribe los arcos en su partitura (%d a mano, %d en su beat)" % [replay._score.lowered, replay._score.bows.size()])
	_key(KEY_ESCAPE, true)
	_key(KEY_ESCAPE, false)
	await _wait_until(func() -> bool: return not replay.is_open, 3.0)
	_check(not replay.is_open and _same_look(made, _look_of(_painting(), false)), "  y al salir, el lienzo sigue igual")

	# Empujar.
	await _start_blank()
	_hold_bow()
	_line(Vector2(300, 300), Vector2(800, 300), 0.6)
	_hold_loop()
	var layer: FakeAudioBridge.Layer = _audio.layers.values()[0]
	await _frames(2)
	var rest := [layer.cutoff, layer.reverb]
	await _click(_ui("ModeButton"))
	_button(Vector2(500, 300), true)
	for i in 20:
		_motion(Vector2(500, 300 - 3 * i), 0.8)
		await _seconds(0.015)
	_check(layer.cutoff > rest[0] and layer.reverb > rest[1], "Empujar un arco abre su filtro y su sala (%.2f y %.2f)" % [layer.cutoff - rest[0], layer.reverb - rest[1]])
	_button(Vector2(500, 240), false)
	await _click(_ui("ModeButton"))


func _check_bow_work() -> void:
	await _start_blank()
	_keeper().folder = _works()
	_keeper().turn_over()
	_audio.beat = 0.0
	await _frames(2)
	await _paint_bows()
	var made := _final_look()
	var asked := _asked_of_engine()
	_keeper().flush(true)
	var path := _works().path_join(_files()[0])
	var file := WorkFile.read(path) as WorkFile
	_check(file != null and file.head.format == 3 and file.state.strokes.filter(func(data: Dictionary) -> bool: return data.has("bow")).size() == 3, "Una obra con arcos se guarda en formato 3")
	_canvas.wipe()
	_check(_canvas.open_work(path) and _same_look(made, _final_look()), "Se abre igual, dato a dato")
	_check(_asked_of_engine() == asked, "  y el motor recibe los mismos gestos (%d)" % asked.get("arcos", []).size())
	await _frames(20)
	_check(_painting().strokes.all(func(stroke: MusicalStroke) -> bool: return stroke._mesh.get_surface_count() == 1), "  y se dibujan")
	var replayed: Array = _replay(_canvas.tape.reel({0: 64.0}))[-1]
	replayed[1] = 0
	_check(_same_look(made, replayed), "Su cinta la repite")
	_hold_bow()
	_line(Vector2(300, 100), Vector2(500, 100), 0.6)
	_check(_audio.bows.size() == 4 and _audio.layers.size() == asked.size() - 1, "Un arco nuevo entra en la capa que ya habia")

	# Borrados todos, su cinta aún los lleva; deshechos, ya no.
	await _start_blank()
	_keeper().turn_over()
	_line(Vector2(300, 100), Vector2(500, 100), 0.6)
	_hold_loop()
	_line(Vector2(300, 500), Vector2(700, 500), 0.6)
	await _click(_ui("EraseButton"))
	_line(Vector2(250, 100), Vector2(550, 100), 0.95, 20)
	await _click(_ui("EraseButton"))
	var capture := func() -> int:
			var work: WorkFile = Work.capture(_painting(), _canvas.tape, _audio, _canvas._biomes, _canvas._scene, _balance().levels)
			work.to_bytes()
			return work.head.format
	_check(_painting().strokes.size() == 1 and capture.call() == 3, "Con los arcos borrados sigue en formato 3: su cinta los lleva")
	_canvas.undo()
	_canvas.undo()
	_canvas.undo()
	_line(Vector2(300, 500), Vector2(700, 500), 0.6)
	_check(capture.call() == 2, "  y sin ninguno, en el 2")
	_keeper().folder = ""
	_remove_works()
	await _start_blank()


## Lo que sabe el shader de un arco que vuelve: [aprieta, beats desde que se levantó, se ve, sitio del lápiz en px].
func _passing(stroke: MusicalStroke) -> Array:
	var passing: Variant = stroke._light.get_instance_shader_parameter(&"passing")
	if passing == null:
		return [0.0, 0.0, 0.0, 0.0]
	return [passing.x, passing.y, passing.z, stroke._light.get_instance_shader_parameter(&"trail").x if passing.z > 0.0 else 0.0]


## Lleva la música hasta `beat`, fotograma a fotograma.
func _play_on(beat: float, step := 0.05) -> void:
	while _audio.beat < beat - 1e-4:
		_audio.beat = minf(_audio.beat + step, beat)
		await _frames(1)


## La música casi quieta, sin llegar a pararse.
func _dwell(seconds: float) -> void:
	var until := Time.get_ticks_usec() + int(1e6 * seconds)
	while Time.get_ticks_usec() < until:
		_audio.beat += 1e-6
		await _frames(1)


func _lit_bows() -> Array:
	return _painting().strokes.map(func(stroke: MusicalStroke) -> bool: return _passing(stroke)[0] > 0.05)


## Las cuentas, sin lienzo.
func _check_bow_passes() -> void:
	var points := PackedFloat32Array([0.0, 0.5, 0.2, 0.0, 0.0, 1.0, 0.5, 0.8, 0.0, 10.0, 3.0, 0.5, 0.8, 0.0, 10.0, 4.0, 0.5, 0.0, 0.0, 30.0])
	var bow := {section = 0, beat = 14.0, points = points}
	var place := func(beat: float, whole := 64.0) -> PackedFloat64Array: return PackedFloat64Array([beat, whole, 0.0, 0.5 * whole])
	var starts := func(gesture: Dictionary, piece: PackedFloat64Array, back: float) -> Array: return Array(Bow.since_start(gesture, piece, back))
	_check(starts.call(bow, place.call(15.0), 9.0) == [1.0, 5.0, 9.0] and starts.call(bow, place.call(15.0), INF) == [1.0, 5.0, 9.0, 13.0], "Un arco vuelve en cada compas, desde el principio de la pieza")
	_check(starts.call(bow, place.call(1.0), INF) == [] and starts.call(bow, PackedFloat64Array(), INF) == [], "  y si aun no le ha tocado, nada")
	_check(starts.call(bow, place.call(65.0), 7.0) == [3.0, 7.0], "  tambien al cruzar a la vuelta siguiente")
	var longer := func(beats: float, section := 0) -> Dictionary: return {section = section, beat = 13.0, points = PackedFloat32Array([0.0, 0.5, 0.5, 0.0, 0.0, beats, 0.5, 0.5, 0.0, 10.0])}
	_check([1.0, 4.2, 4.3, 8.2, 9.0, 17.0].map(func(beats: float) -> float: return Bow.cycle(longer.call(beats))) == [4.0, 4.0, 8.0, 8.0, 16.0, 32.0] and [4.2, 16.0].map(func(beats: float) -> float: return Bow.cycle(longer.call(beats), true)) == [16.0, 32.0],
			"Cada 1, 2, 4 u 8 compases, el menor en el que cabe; unas gotas sueltas, 4 como poco")
	_check(starts.call(longer.call(12.0), place.call(15.0, 6.0), INF) == [2.0], "Si no cabe en la pieza, cada varias vueltas")
	_check(starts.call(longer.call(12.0, 1), place.call(106.0, 104.0), 40.0) == [1.0, 9.0, 25.0], "En una de 26 compases, la rejilla empieza otra vez en cada vuelta")
	_check(Bow.pen_at(bow, 0.5).is_equal_approx(Vector2(5.0, 0.5)) and Bow.pen_at(bow, 2.0).is_equal_approx(Vector2(10.0, 0.8)) and Bow.pen_at(bow, 3.5).is_equal_approx(Vector2(20.0, 0.4)), "El lapiz esta donde estuvo, tambien quieto, con su presion")
	_check(Bow.pen_at(bow, -1.0).is_equal_approx(Vector2(0.0, 0.2)) and Bow.pen_at(bow, 9.0).is_equal_approx(Vector2(30.0, 0.0)), "  sin salirse de la pincelada")
	_check(Bow.is_open(bow, 0xFFFF, 1.9) and not Bow.is_open(bow, 0xFFFF, 2.1) and Bow.is_open(bow, 0x80000000, 4.0), "Un tramo borrado calla en su instante")
	var chord: Array[Vector2] = []
	for i in 8:
		chord.append(Vector2(0.0, 4.0))
	_check(Bow.let_go(chord, 6) == PackedInt32Array([0, 1]), "De ocho a la vez, los dos primeros ceden")
	chord[2] = Vector2(0.0, 1.0)
	chord[7] = Vector2(1.5, 4.0)
	_check(Bow.let_go(chord, 6) == PackedInt32Array([0]), "  y uno que ya ha acabado no ocupa sitio")


## Cada arco se recorre solo, cuando suena, por donde fue el lápiz y con su fuerza.
func _check_bow_return() -> void:
	await _start_blank()
	_audio.section = 0
	_audio.section_beat = -1.0
	_audio.beat = 1.0
	_hold_bow(6)
	await _rub(Vector2(200, 200), Vector2(800, 200), 0.8, 0.5) # Beats 1 a 2
	_audio.beat = 1.95
	await _frames(3)
	_check(_lit_bows() == [false] and _passing(_painting().strokes[0])[2] < 0.05, "Recien pintado no se recorre: esa vuelta ya ha sonado")
	_audio.beat = 7.0
	await _rub(Vector2(200, 350), Vector2(800, 350), 0.3, 0.5) # 7 a 8
	_hold_loop()
	_line(Vector2(200, 560), Vector2(800, 560), 0.6)
	var first := _painting().strokes[0]
	var second := _painting().strokes[1]

	_audio.beat = 32.0
	await _dwell(2.0) # Lo recién pintado se apaga
	await _play_on(33.5)
	await _dwell(0.3)
	var bow := first.bow
	var pen := Bow.pen_at(bow, 33.5 - 32.0 - bow.beat)
	var seen := _passing(first)
	_check(_lit_bows() == [true, false, false], "En su beat se enciende el arco que suena, y solo el %s" % [_lit_bows()])
	print("       el gesto dura %.3f beats" % Bow.length(bow))
	_check(absf(seen[3] - 8.0 * pen.x) < 0.5 and seen[3] > 100.0 and seen[3] < 550.0, "  por donde iba el lapiz (%.0f px)" % seen[3])
	_check(seen[0] > 0.7 and seen[2] > 0.95 and first._shown.x > 0.6 and second._shown.x < 0.2, "  con su fuerza, y el otro sigue apagado (%.2f; %.2f y %.2f)" % [seen[0], first._shown.x, second._shown.x])
	await _play_on(34.5)
	await _dwell(0.4)
	_check(_lit_bows() == [false, false, false] and _passing(first)[2] > 0.5, "Al acabar suelta el lapiz, y su rastro tarda un poco en irse")
	await _play_on(35.5)
	seen = _passing(second)
	_check(_lit_bows() == [false, true, false] and _passing(first)[1] > 1.2 and absf(seen[0] - 0.3) < 0.05, "Despues, el otro, con la suya (%.2f)" % seen[0])

	# En pausa se apaga y, al volver, sigue por donde iba.
	_canvas.toggle_playing()
	await _seconds(1.2)
	_check(_passing(second)[2] == 0.0, "En pausa no se recorre nada")
	_canvas.toggle_playing()
	await _play_on(35.6)
	await _dwell(0.2)
	_check(_passing(second)[0] > 0.15 and _passing(second)[3] > seen[3], "  y al dar a Play sigue por donde iba")
	await _seconds(1.0) # El reloj no avanza: la cola
	_check(_passing(second)[2] < 0.01, "Con la pieza acabada tampoco, aunque siga en marcha")

	# En la B, igual.
	_audio.section = 1
	_audio.beat = 97.4
	await _dwell(0.3)
	_check(_lit_bows() == [true, false, false], "En la otra seccion se recorre igual %s" % [_lit_bows()])
	_audio.section = 0

	# Los huecos de la goma.
	await _click(_ui("EraseButton"))
	_line(Vector2(500, 140), Vector2(500, 260), 0.9, 12)
	await _click(_ui("EraseButton"))
	var middle := -1 # De un tramo callado con otro callado a cada lado
	for span in range(1, 31):
		if not first.bow_mask & (7 << (span - 1)):
			middle = span
	var span_beats := Bow.length(first.bow) / 32.0
	_audio.beat = 96.0 + first.bow.beat + 3.5 * span_beats
	await _dwell(0.3)
	var pressed: float = _passing(first)[0]
	_audio.beat = 96.0 + first.bow.beat + (middle + 0.5) * span_beats
	await _dwell(0.6)
	_check(middle > 0 and absf(pressed - Bow.pen_at(first.bow, 3.5 * span_beats).y) < 0.05 and _passing(first)[0] < 0.01 and _passing(first)[2] > 0.95, "En un tramo borrado el lapiz no aprieta (%d: %.2f y %.3f)" % [middle, pressed, _passing(first)[0]])
	_audio.beat = 96.0 + first.bow.beat + 31.0 * span_beats
	await _dwell(0.2)
	_check(_passing(first)[0] > 0.5, "  y detras del hueco, si")

	# Uno que casi llena su compás: al volver a empezar, el final de la vuelta anterior aún se está secando.
	await _start_blank()
	_audio.beat = 0.0
	_hold_bow(6)
	await _rub(Vector2(200, 200), Vector2(1000, 200), 0.7, 1.8) # 0 a 3,6
	_audio.beat = 7.0
	await _play_on(8.2)
	await _dwell(0.2)
	var busy := _painting().strokes[0]
	var before: Vector4 = busy._light.get_instance_shader_parameter(&"trail_before")
	var lifted: float = busy._light.get_instance_shader_parameter(&"passing").w
	seen = _passing(busy)
	_check(seen[0] > 0.6 and seen[2] > 0.95 and seen[3] > 10.0 and seen[3] < 100.0 and before.x > 750.0 and before.w > 300.0 and absf(lifted - (8.2 - 4.0 - Bow.length(busy.bow))) < 0.01,
			"El que casi llena su compas empieza otra vez mientras se seca el final (%.0f px; %.0f px hace %.2f beats)" % [seen[3], before.x, lifted])
	await _play_on(10.5)
	_check(busy._light.get_instance_shader_parameter(&"trail_before") == MusicalStroke.NO_TRAIL and _passing(busy)[2] > 0.95, "  y a mitad de la vuelta solo queda la suya")

	# Un acorde de ocho en pausa: solo suenan seis.
	await _start_blank()
	_canvas.toggle_playing()
	_audio.beat = 4.0
	_hold_bow(6)
	for i in 8:
		await _rub(Vector2(200, 100 + 60 * i), Vector2(700, 100 + 60 * i), 0.7, 0.1)
	_canvas.toggle_playing()
	await _play_on(4.12, 0.02)
	await _frames(6)
	_check(_lit_bows() == [false, false, true, true, true, true, true, true], "Pintado en pausa suena al dar a Play; de ocho a la vez, solo los seis que toca el motor %s" % [_lit_bows()])
	_check(_painting().strokes.slice(2).all(func(stroke: MusicalStroke) -> bool: return is_equal_approx(_passing(stroke)[3], _passing(_painting().strokes[2])[3]) or absf(_passing(stroke)[3] - _passing(_painting().strokes[2])[3]) < 80.0), "  los seis a la par")
	# Lo que cuestan 64, con seis sonando.
	for i in 56:
		_line(Vector2(200, 100 + 8 * i), Vector2(900, 104 + 8 * i), 0.6)
	_audio.beat = 36.05
	await _frames(3)
	var began := Time.get_ticks_usec()
	for i in 200:
		_audio.beat += 0.0001
		_painting()._follow_bows(1.0 / 60.0)
	var cost := (Time.get_ticks_usec() - began) / 200000.0
	print("       64 arcos: %.2f ms de CPU por fotograma" % cost)
	_check(cost < 2.0, "Con 64 arcos apenas cuesta")
	_hold_loop()


## En «Volver a ver» y en el vídeo: a cada momento se ve lo mismo, se llegue como se llegue.
func _check_bow_return_replayed() -> void:
	await _start_blank()
	_audio.beat = 0.0
	await _frames(2)
	_hold_bow(6)
	await _rub(Vector2(200, 200), Vector2(800, 200), 0.8, 0.4)
	_audio.beat = 3.0
	await _rub(Vector2(200, 350), Vector2(800, 350), 0.4, 0.4)
	_hold_loop()
	_audio.beat = 5.0
	await _frames(2)
	var score: Node = _audio.new_score()
	var deaf: Node = ReplayAudio.new()
	root.add_child(deaf)
	var made := Replay.new_painting(deaf, MusicalStroke.Pace.STEPS, _canvas._biomes[0], Vector2i(1152, 648), Vector2i(1152, 648))
	root.add_child(made.get_parent())
	made.frame(Vector2(1152, 648), Vector2.ZERO)
	var reel: Reel = _canvas.tape.reel({0: 64.0})
	reel.open(made)
	made.playing = true
	var step := func(seconds: float) -> Array:
			deaf.move_to(seconds, score, _audio)
			reel.go_to(made, deaf.beat)
			made.advance(1.0 / 30.0)
			return made.strokes.map(func(stroke: MusicalStroke) -> Array: return _passing(stroke))
	var lit_at := {}
	var early := 0.0
	for i in 12 * 30:
		var seen: Array = step.call(i / 30.0)
		lit_at[i] = seen
		if i / 15.0 < 3.9: # Beats: ninguno ha llegado a su segundo compás
			for each: Array in seen:
				early = maxf(early, each[2])
	_check(made.strokes.size() == 2 and early == 0.0, "Al volver a ver, mientras se pinta no se recorre nada (%.2f)" % early)
	var back := 4 * 30 + 9 # Beat 8,6: dos compases después
	_check(lit_at[back][0][0] > 0.7 and lit_at[back][1][0] < 0.02 and lit_at[back][0][3] > 100.0, "  y despues, cada uno en su sitio del compas (%s)" % [lit_at[back][0]])
	for path: Array in [[11.9, "hacia atras"], [0.0, "de un salto"]]:
		step.call(path[0])
		var there: Array = []
		for i in range(back - 12, back + 1):
			there = step.call(i / 30.0)
		_check(there[0][3] == lit_at[back][0][3] and absf(there[0][0] - lit_at[back][0][0]) < 0.02 and absf(there[0][2] - lit_at[back][0][2]) < 0.02, "Yendo %s se ve lo mismo (%s)" % [path[1], there[0]])
	made.get_parent().free()
	deaf.free()
	score.free()


## Con ventana: el hilo de luz y la tinta húmeda. Solo cambia por donde ha pasado el lápiz, y al secarse queda como estaba.
func _check_bow_return_look() -> void:
	for paper: int in [Papers.HILLS, Papers.REEF]:
		var night: bool = Papers.at(paper).night
		var title := "De noche" if night else "En papel"
		await _start_blank()
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.2)
		_canvas.toggle_playing()
		_audio.section = 0
		_audio.section_beat = -1.0
		_audio.beat = 4.0
		_hold_bow(6)
		# Seis a la vez, de más flojo a más fuerte; el último, con una vuelta cerrada.
		for i in 5:
			var y := 90.0 + 85.0 * i
			_audio.beat = 4.0
			_button(Vector2(150, y), true)
			await _rub_on(Vector2(150, y), Vector2(1000, y), 0.12 + 0.2 * i, 0.5)
		_button(Vector2(150, 540), true)
		var began := Time.get_ticks_usec()
		var t := 0.0
		while t < 1.0:
			await process_frame
			t = minf((Time.get_ticks_usec() - began) * 2e-6, 1.0)
			_motion(Vector2(150, 540) + Vector2(850 * t, 0) + 45.0 * Vector2(sin(TAU * 2.0 * t), cos(TAU * 2.0 * t) - 1.0), 0.2 + 0.7 * t)
		_button(Vector2(1000, 540), false)
		await _click(_ui("EraseButton"))
		_line(Vector2(700, 300), Vector2(700, 390), 0.5, 12) # Un hueco en el cuarto
		await _click(_ui("EraseButton"))
		_hold_loop()
		_canvas.toggle_playing()
		_audio.beat = 34.0 # Antes de que les toque
		await _seconds(4.0)
		var rest := _screen()
		await _shot("vuelta_%s_0" % ("noche" if night else "papel"))
		await _play_on(35.9)
		for moment: Array in [[36.25, 1], [36.62, 2], [37.05, 3], [37.7, 4]]:
			await _play_on(moment[0], 0.03)
			await _shot("vuelta_%s_%d" % ["noche" if night else "papel", moment[1]])
			if moment[1] != 2:
				continue
			var now := _screen()
			var strength := []
			for i in 5:
				var y := 90 + 85 * i
				var head: float = _passing(_painting().strokes[i])[3] + 150.0
				strength.append([_change(rest, now, Rect2i(int(head) - 80, y - 5, 50, 11)), _change(rest, now, Rect2i(int(head) + 60, y - 5, 80, 11)),
						_change(rest, now, Rect2i(int(head) - 80, y - 36, 50, 72))])
			print("       %s, detras y delante del lapiz: %s" % [title, strength])
			_check(strength.all(func(pair: Array) -> bool: return pair[0] > 3.0 * pair[1] and pair[0] > 0.02), "%s: cambia por donde acaba de pasar, no por delante" % title)
			# De noche el margen es corto: el fondo se mueve y cada trazo nace con su grano. Con 1,5 fallaba al azar: antes del 19d ya
			# promediaba 1,40 (de 1,26 a 1,65), y después, 1,52 con los mismos granos (con otros, desde 1,24). En papel pasa de 2,9.
			_check(strength[4][2] > (1.2 if night else 1.5) * strength[0][2], "  y mas cuanto mas se apreto (%.2f)" % (strength[4][2] / strength[0][2]))
		# Lo que cuestan los seis, a la vez y a medio recorrer, frente a los mismos en reposo.
		var ballast := SubViewport.new()
		root.add_child(ballast)
		var creep := func() -> void: _audio.beat += 1e-6
		process_frame.connect(creep)
		_audio.beat = 63.7 # Ya secos, y antes del compás siguiente
		await _seconds(4.0)
		var idle := (await _gpu_time(ballast)).x
		_audio.beat = 68.4
		await _seconds(0.3)
		var busy := (await _gpu_time(ballast)).x
		_check(_lit_bows().count(true) >= 5, "  y en la vuelta siguiente se recorren otra vez")
		process_frame.disconnect(creep)
		ballast.queue_free()
		print("       %s, seis arcos: %.2f ms de GPU en reposo y %.2f recorriendose" % [title, idle, busy])
		_audio.beat = 124.0
		await _seconds(4.0)
		var after := _change(rest, _screen(), Rect2i(150, 235, 500, 235))
		_check(_painting().strokes.all(func(stroke: MusicalStroke) -> bool: return _passing(stroke)[2] == 0.0) and (night or after < 0.012), "  y despues queda como estaba (%.4f)" % after) # De noche, el fondo se mueve
		# Uno que casi llena su compás: se ven a la vez el principio de una vuelta y el final de la anterior.
		await _start_blank()
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.2)
		_audio.beat = 0.0
		_hold_bow(6)
		await _rub(Vector2(150, 300), Vector2(1000, 300), 0.8, 1.8)
		_hold_loop()
		_audio.playing = false
		_audio.beat = 6.0
		await _seconds(1.5)
		var dry := _screen()
		_audio.beat = 7.0
		await _play_on(8.15 if night else 8.5) # La luz se apaga antes que la tinta
		await _shot("vuelta_%s_dos" % ("noche" if night else "papel"))
		var both := _screen()
		var parts := [_change(dry, both, Rect2i(155, 290, 30, 20)), _change(dry, both, Rect2i(480, 290, 120, 20)), _change(dry, both, Rect2i(930, 290, 60, 20))]
		_check(parts[0] > 3.0 * parts[1] and parts[2] > 1.5 * parts[1], "%s: el principio se enciende mientras el final se apaga, y en medio nada %s" % [title, parts])
		_audio.playing = true
	_canvas._change_paper(_brasas().paper, 0, Vector2.ZERO)
	await _start_blank()


## Lo que cambia de media entre dos capturas, por canal.
func _change(a: Image, b: Image, area: Rect2i) -> float:
	var sum := 0.0
	var count := 0
	for y in range(area.position.y, area.end.y, 2):
		for x in range(area.position.x, area.end.x, 2):
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			sum += absf(p.r - q.r) + absf(p.g - q.g) + absf(p.b - q.b)
			count += 3
	return sum / count


## Con ventana: las cerdas, de noche y en papel. Se ven hebras, la presión las junta y la música no las borra.
func _check_bow_look() -> void:
	await _start_blank()
	for paper: int in [Papers.HILLS, Papers.REEF]:
		var night: bool = Papers.at(paper).night
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.2)
		_canvas._playing = false
		_audio.playing = false
		await _seconds(0.5)
		var before := _screen()
		_hold_bow(6)
		_line(Vector2(150, 150), Vector2(1000, 150), 0.12, 60)
		_line(Vector2(150, 260), Vector2(1000, 260), 0.45, 60)
		_line(Vector2(150, 390), Vector2(1000, 390), 0.95, 60)
		_button(Vector2(150, 520), true)
		for i in range(1, 101): # De nada a todo, con una vuelta cerrada
			var t := i / 100.0
			_motion(Vector2(150, 520) + Vector2(750 * t, 0) + 50.0 * Vector2(sin(TAU * 2.0 * t), cos(TAU * 2.0 * t) - 1.0), t)
		_button(Vector2(900, 520), false)
		_button(Vector2(1060, 520), true)
		_motion(Vector2(1060, 520), 0.8)
		await _seconds(0.6)
		_button(Vector2(1060, 520), false)
		await _seconds(2.5)
		await _shot("arco_noche" if night else "arco_papel")
		var after := _screen()
		var strands := []
		var cover := []
		for y: int in [150, 260, 390]:
			var crossings := 0
			var covered := 0.0
			for x in range(400, 700, 20):
				var profile := PackedFloat32Array()
				for dy in range(-46, 47):
					var a := before.get_pixel(x, y + dy)
					var b := after.get_pixel(x, y + dy)
					profile.append(absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b))
				for i in range(1, profile.size() - 1):
					crossings += int(profile[i] > 0.12 and profile[i] >= profile[i - 1] and profile[i] > profile[i + 1])
					covered += profile[i]
			strands.append(crossings / 15.0)
			cover.append(covered / 15.0)
		_check(strands[0] >= 1.5 and strands[1] > strands[0] and strands[2] > strands[1] and strands[2] > 8.0, "%s: hebras a lo ancho, mas cuanto mas se aprieta (%.1f, %.1f y %.1f)" % ["De noche" if night else "En papel", strands[0], strands[1], strands[2]])
		_check(cover[1] > 1.5 * cover[0] and cover[2] > 1.5 * cover[1], "  y mas juntas (%.1f, %.1f y %.1f)" % cover)
		_canvas._playing = true
		_audio.playing = true
		_canvas.clear()
		await _seconds(0.4)
	_hold_loop()
	_canvas._change_paper(_brasas().paper, 0, Vector2.ZERO)
	await _start_blank()


# --- Seda: el arco de la viola --------------------------------------------------------------


func _hold_silk(pigment := 6) -> void:
	_canvas._brush = Brushes.WATERCOLOR
	_canvas._pigments[Brushes.WATERCOLOR] = pigment
	_canvas._touches[Brushes.WATERCOLOR] = Brushes.Touch.BOW
	_canvas._show_brush()


func _let_silk_go() -> void:
	_canvas._touches[Brushes.WATERCOLOR] = Brushes.Touch.LOOP
	_canvas._show_brush()


func _check_silk_button() -> void:
	await _start_blank()
	_hold_loop()
	_let_silk_go()
	var paints: PaintBox = _canvas.get_node("%PaintBox")
	var drop: IconButton = _ui("PigmentButton")
	var label: Label = _ui("InstrumentLabel")
	await _pick(1)
	await _click(drop)
	await _seconds(0.4)
	_check(paints.get_node("%Touches").visible and range(3).filter(func(i: int) -> bool: return paints.touch_of(i).visible) == [0, 1] and paints._touch == Brushes.Touch.LOOP and not drop.is_strung,
			"Con la acuarela, la caja enseña el bucle y el arco, con el bucle marcado")
	await _click(paints.touch_of(Brushes.Touch.BOW))
	await _seconds(0.1)
	_check(paints._touch == Brushes.Touch.BOW and drop.is_strung and label.text in ["Acuarela · arco", "Spray · arco"], "Con el arco, un hilo cruza la gota y la barra lo nombra (%s)" % label.text)
	_check(Rect2(Vector2.ZERO, SIZE).grow_individual(-8, 0, -8, 0).encloses(_ui("Sheet").get_global_rect()), "  y sigue cabiendo (%.0f px)" % _ui("Sheet").size.x)
	await _shot("seda_caja")
	await _click(drop)
	await _pick(0)
	_check(not drop.is_strung and paints._touch == Brushes.Touch.LOOP, "El carbon sigue en bucle: cada herramienta recuerda el suyo")
	await _pick(1)
	_check(drop.is_strung, "  y la acuarela, el arco")

	# Una capa propia, aparte de sus bucles y de los arcos del cello.
	_button(Vector2(300, 162), true)
	_check(_audio.hand.size() == 6 and is_equal_approx(_audio.hand[3], 0.75), "Frota la cuerda en el mismo evento de apoyar")
	await _rub_on(Vector2(300, 162), Vector2(700, 162), 0.6, 0.4)
	var stroke := _painting().strokes[0]
	var layer: FakeAudioBridge.Layer = _audio.layers[stroke.layer_id]
	await _frames(2)
	_check(stroke.is_bowed and not stroke.is_plucked and stroke.role == 1 and stroke.medium == Brushes.SILK and stroke.bow.points == _audio.bows.values()[0][4], "Es un arco de viola, con su material y su gesto")
	_check(layer.is_bowed and layer.pattern == 1 and is_equal_approx(layer.cutoff, RoleSound.BOW_CUTOFF) and is_equal_approx(layer.reverb, RoleSound.BOW_REVERB) and is_equal_approx(layer.expression, RoleSound.BOW_EXPRESSION), "  en una capa que suena como se aprobo")
	_check(stroke._ink.material == stroke._paints.ink(stroke.medium) and stroke._light.get_instance_shader_parameter(&"bristles") == 3.0, "  y se pinta como seda: en papel, una aguada")
	_hold_bow()
	_line(Vector2(300, 300), Vector2(700, 300), 0.6)
	_hold_loop()
	_let_silk_go()
	_hold(1)
	_line(Vector2(300, 170), Vector2(700, 190), 0.6)
	_check(_audio.layers.size() == 3 and _audio.bows.size() == 2 and _painting().strokes[2].medium == 1 and not _painting().strokes[2].is_bowed, "Los arcos de los dos y un bucle de viola encima son tres capas (%d)" % _audio.layers.size())
	_canvas.clear()


## Cada instrumento tiene su límite: seis cellos y cuatro violas, sin quitarse el sitio.
func _check_silk_room() -> void:
	var chord: Array[Vector2] = []
	for i in 6:
		chord.append(Vector2(0.0, 4.0))
	_check(Bow.let_go(chord, Bow.AT_ONCE[1]) == PackedInt32Array([0, 1]) and Bow.let_go(chord, Bow.AT_ONCE[0]).is_empty(), "De seis violas a la vez ceden las dos primeras; de seis cellos, ninguno")
	await _start_blank()
	_canvas.toggle_playing()
	_audio.section = 0
	_audio.section_beat = -1.0
	_audio.beat = 4.0
	for i in 13: # Siete cellos y seis violas, alternados
		if i % 2:
			_hold_silk()
		else:
			_hold_bow(6)
		await _rub(Vector2(200, 60 + 42 * i), Vector2(700, 60 + 42 * i), 0.7, 0.1)
	_canvas.toggle_playing()
	await _play_on(4.12, 0.02)
	await _frames(6)
	var lit := _lit_bows()
	var of := func(first: int) -> Array: return range(first, 13, 2).map(func(i: int) -> bool: return lit[i])
	_check(of.call(0) == [false, true, true, true, true, true, true], "De siete cellos se recorren seis %s" % [of.call(0)])
	_check(of.call(1) == [false, false, true, true, true, true], "  y de seis violas, cuatro %s" % [of.call(1)])

	# Frotar una más a mano calla a la más antigua de las suyas, y a ningún cello.
	await _start_blank()
	_canvas.toggle_playing()
	_audio.beat = 4.0
	for i in 8:
		if i < 4:
			_hold_silk()
		else:
			_hold_bow(6)
		await _rub(Vector2(200, 60 + 50 * i), Vector2(700, 60 + 50 * i), 0.7, 0.4)
	_canvas.toggle_playing()
	await _play_on(4.12, 0.02)
	await _frames(6)
	_check(not _lit_bows().has(false), "Con cuatro y cuatro suenan todos")
	_hold_silk()
	_button(Vector2(200, 560), true)
	_motion(Vector2(240, 560), 0.7)
	await _dwell(0.4)
	_check(_lit_bows() == [false, true, true, true, true, true, true, true], "  y al frotar otra viola calla la primera, y ningun cello %s" % [_lit_bows()])
	_button(Vector2(260, 560), false)

	# Su onda de noche deja un rastro más largo que el hilo del cello; en papel secan igual.
	var viola := _painting().strokes[1]
	var cello := _painting().strokes[5]
	_audio.beat = 8.0 + 0.6
	await _frames(2)
	var place := func(stroke: MusicalStroke, ago: float) -> float: return MusicalStroke.SPACING * Bow.pen_at(stroke.bow, 0.6 - ago).x
	var tail := func(stroke: MusicalStroke) -> Vector4: return stroke._light.get_instance_shader_parameter(&"trail")
	_check(absf(tail.call(viola).y - place.call(viola, 0.3)) < 0.5 and absf(tail.call(cello).y - place.call(cello, 0.12)) < 0.5, "La onda de la viola va mas despacio que el hilo del cello (%.0f y %.0f px)" % [tail.call(viola).x - tail.call(viola).y, tail.call(cello).x - tail.call(cello).y])
	_hold_loop()
	_let_silk_go()


## Una pieza con arcos de los dos: en marcha, quietos, cortados, borrados, con copias, con matices y apagados.
func _paint_silk() -> void:
	_hold_silk(6)
	await _rub(Vector2(200, 500), Vector2(700, 460), 0.7, 0.5)
	_audio.beat += 2.0
	_hold_silk(11)
	await _rub(Vector2(500, 200), Vector2(503, 200), 0.6, 0.4) # Quieto
	_hold_bow(0)
	await _rub(Vector2(150, 560), Vector2(900, 550), 0.6, 0.3)
	_hold_silk(1)
	_canvas._fold = 2
	await _rub(Vector2(700, 100), Vector2(900, 150), 0.5, 0.3)
	_canvas._fold = 1
	_audio.beat += 1.5
	await _frames(1)
	await _click(_ui("EraseButton"))
	_line(Vector2(400, 420), Vector2(400, 520), 0.4, 12)
	_line(Vector2(460, 200), Vector2(550, 200), 0.95, 12) # Entero, el quieto
	await _click(_ui("EraseButton"))
	_canvas._set_shades(true)
	_line(Vector2(500, 480), Vector2(680, 465), 0.8, 20)
	_canvas._set_shades(false)
	_hold_silk(12)
	await _rub(Vector2(300, 300), Vector2(600, 260), 0.9, 0.3)
	_audio.beat += 1.0
	await _frames(1)
	_tap_stroke(_painting().strokes[-1])
	_audio.beat += 1.0
	await _frames(3)
	_hold_loop()
	_let_silk_go()


## Deshacer, la cinta, «Volver a ver» y el archivo.
func _check_silk_works() -> void:
	await _start_blank()
	_keeper().folder = _works()
	_keeper().turn_over()
	_audio.section_beat = -1.0
	_audio.beat = 0.0
	await _frames(2)
	await _paint_silk()
	var painting := _painting()
	_check(painting.strokes.size() == 4 and _audio.bows.size() == 4 and painting.strokes.filter(func(stroke: MusicalStroke) -> bool: return stroke.medium == Brushes.SILK).size() == 3 and _muted() == [false, false, false, true],
			"Una pieza con cuatro violas, una borrada y otra apagada, y un cello (%d)" % _audio.bows.size())
	_check(painting.strokes[0].gone.has(1) and painting.strokes[0].bow_mask != AudioLayer.WHOLE, "  y la goma calla solo el trozo que se ha llevado")
	await _down_and_up("Las violas")
	var made := _final_look()
	var asked := _asked_of_engine()
	var first := _replay(_canvas.tape.reel({0: 64.0}))
	_check(_same_look(_look_of(painting, false), first[-1]) and first == _replay(_canvas.tape.reel({0: 64.0})), "Repetida, la pieza es la misma, siempre igual")
	_check(_go_back(_canvas.tape.reel({0: 64.0}), _muted()), "  tambien hacia atras")

	_keeper().flush(true)
	var path := _works().path_join(_files()[0])
	var file := WorkFile.read(path) as WorkFile
	_check(file != null and file.head.format == 5 and WorkFile.FORMAT == 5, "Se guarda en formato 5, que una version anterior sabe que no sabe leer")
	_canvas.wipe()
	_check(_canvas.open_work(path) and _same_look(made, _final_look()) and _asked_of_engine() == asked, "Se abre igual, tambien para el motor")
	await _frames(20)
	_check(painting.strokes.all(func(stroke: MusicalStroke) -> bool: return stroke._mesh.get_surface_count() == 1) and painting.strokes[0]._ink.material == painting.strokes[0]._paints.ink(painting.strokes[0].medium), "  y se dibuja")
	await _click(_ui("ReplayButton"))
	var replay := _replayer()
	await _wait_until(func() -> bool: return replay.is_ready, 12.0)
	_check(replay.is_ready and not replay.has_diverged and replay._score.errors == 0 and replay._score.lowered == 5, "Volver a ver las escribe en su partitura (%d a mano)" % replay._score.lowered)
	_key(KEY_ESCAPE, true)
	_key(KEY_ESCAPE, false)
	await _wait_until(func() -> bool: return not replay.is_open, 3.0)

	# El formato: solo sube con una viola, y mientras quede en la cinta.
	var capture := func() -> int:
			var work: WorkFile = Work.capture(painting, _canvas.tape, _audio, _canvas._biomes, _canvas._scene, _balance().levels)
			work.to_bytes()
			return work.head.format
	await _start_blank()
	_keeper().turn_over()
	_hold(1)
	_line(Vector2(300, 560), Vector2(700, 560), 0.6)
	_check(capture.call() == WorkFile.PLAIN, "Un bucle de viola, en el 2")
	_hold_bow()
	_line(Vector2(300, 450), Vector2(700, 450), 0.6)
	_hold_loop()
	_check(capture.call() == WorkFile.BOWED, "  con un arco de cello, en el 3")
	_tap_stroke(painting.strokes[0])
	_check(capture.call() == WorkFile.MUTED, "  con algo apagado, en el 4")
	_hold_silk()
	_line(Vector2(300, 100), Vector2(500, 100), 0.6)
	_let_silk_go()
	_check(capture.call() == WorkFile.FORMAT, "  y con uno de viola, en el 5")
	await _click(_ui("EraseButton"))
	_line(Vector2(250, 100), Vector2(550, 100), 0.95, 20)
	await _click(_ui("EraseButton"))
	_check(painting.strokes.size() == 2 and capture.call() == WorkFile.FORMAT, "Borrado, su cinta aun lo lleva")
	_canvas.undo()
	_canvas.undo()
	_check(painting.strokes.size() == 2 and capture.call() == WorkFile.MUTED, "  y deshecho, ya no")
	_keeper().folder = ""
	_remove_works()
	await _start_blank()


## Con ventana: el velo y sus pliegues, en reposo. La presión lo ensancha y lo carga.
func _check_silk_look() -> void:
	for paper: int in [Papers.HILLS, Papers.REEF]:
		var night: bool = Papers.at(paper).night
		await _start_blank()
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.2)
		_canvas._playing = false
		_audio.playing = false
		await _seconds(0.5)
		var before := _screen()
		_hold_silk(6)
		_line(Vector2(150, 110), Vector2(1000, 110), 0.12, 60)
		_line(Vector2(150, 220), Vector2(1000, 220), 0.45, 60)
		_line(Vector2(150, 350), Vector2(1000, 350), 0.95, 60)
		_button(Vector2(150, 510), true)
		for i in range(1, 101): # De nada a todo, con una vuelta cerrada
			var t := i / 100.0
			_motion(Vector2(150, 510) + Vector2(750 * t, 0) + 50.0 * Vector2(sin(TAU * 2.0 * t), cos(TAU * 2.0 * t) - 1.0), t)
		_button(Vector2(900, 510), false)
		_button(Vector2(1060, 510), true)
		_motion(Vector2(1060, 510), 0.8)
		await _seconds(0.6)
		_button(Vector2(1060, 510), false)
		await _shot("seda_%s_fresca" % ("noche" if night else "papel"))
		await _seconds(6.0)
		await _shot("seda_noche" if night else "seda_papel")
		var after := _screen()
		var folds := []
		var cover := []
		var width := []
		for y: int in [110, 220, 350]:
			var crossings := 0
			var covered := 0.0
			var wide := 0
			for x in range(300, 900, 40):
				var profile := PackedFloat32Array()
				for dy in range(-54, 55): # Promediado a lo largo: el grano del papel no cuenta como veta
					var sum := 0.0
					for dx in range(0, 24, 3):
						var a := before.get_pixel(x + dx, y + dy)
						var b := after.get_pixel(x + dx, y + dy)
						sum += absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)
					profile.append(sum / 8.0)
				var top: float = Array(profile).max()
				var low := 0.0
				var high := 0.0
				var rising := true
				for value in profile: # Picos que destacan de su valle
					if rising:
						high = maxf(high, value)
						if value < high - 0.10 * top:
							crossings += int(high > 0.3 * top)
							rising = false
							low = value
					else:
						low = minf(low, value)
						if value > low + 0.10 * top:
							rising = true
							high = value
					covered += value
					wide += int(value > 0.35 * top)
			folds.append(crossings / 15.0)
			cover.append(covered / 15.0)
			width.append(wide / 15.0)
		var title := "De noche" if night else "En papel"
		_check(folds[1] >= 1.8 and folds[2] >= 2.0 and folds[2] <= 6.0, "%s: pocas vetas, y anchas (%.1f, %.1f y %.1f)" % [title, folds[0], folds[1], folds[2]])
		_check(cover[1] > 1.5 * cover[0] and cover[2] > 1.5 * cover[1] and width[1] > 1.4 * width[0] and width[2] > 1.4 * width[1], "  y la presion lo carga (%.1f, %.1f y %.1f) y lo ensancha (%.0f, %.0f y %.0f px)" % (cover + width))
		# Con los tres matices, uno por trazo, y un hueco de la goma: para mirarlo.
		for kind in 3:
			for x in range(200, 640, 16):
				_painting().strokes[kind].paint_shade(kind, Vector2(x, [110, 220, 350][kind]), 40.0, 0.8, not night)
		await _click(_ui("EraseButton"))
		_line(Vector2(800, 160), Vector2(800, 400), 0.4, 20)
		await _click(_ui("EraseButton"))
		await _seconds(0.5)
		await _shot("seda_%s_matices" % ("noche" if night else "papel"))
		_canvas._playing = true
		_audio.playing = true
	_let_silk_go()


## Con ventana: la onda de luz y la aguada que se rehumedece. Va a todo lo ancho y, al secarse, el papel queda idéntico.
func _check_silk_return_look() -> void:
	for paper: int in [Papers.SHEET, Papers.REEF]: # En blanco: ahí no se mueve nada más
		var night: bool = Papers.at(paper).night
		var title := "De noche" if night else "En papel"
		var name := "noche" if night else "papel"
		await _start_blank()
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.2)
		_canvas.toggle_playing()
		_audio.section = 0
		_audio.section_beat = -1.0
		_hold_silk(6)
		for i in 4: # De más floja a más fuerte
			var y := 90.0 + 100.0 * i
			_audio.beat = 4.0
			_button(Vector2(150, y), true)
			await _rub_on(Vector2(150, y), Vector2(1000, y), 0.2 + 0.25 * i, 0.5)
		_hold_bow(6) # Y un cello, para compararlos
		_audio.beat = 4.0
		await _rub(Vector2(150, 510), Vector2(1000, 510), 0.7, 0.5)
		_hold_loop()
		_let_silk_go()
		_canvas.toggle_playing()
		_audio.beat = 34.0
		await _seconds(3.0)
		var still := _screen()
		_audio.beat = 35.7
		await _dwell(5.0)
		var rest := _screen()
		await _shot("seda_vuelta_%s_0" % name)
		await _play_on(35.9)
		for moment: Array in [[36.25, 1], [36.62, 2], [37.05, 3], [37.7, 4]]:
			await _play_on(moment[0], 0.03)
			await _shot("seda_vuelta_%s_%d" % [name, moment[1]])
			if moment[1] != 2:
				continue
			var now := _screen()
			var strength := []
			for i in 4:
				var y := 90 + 100 * i
				var stroke := _painting().strokes[i]
				var head: int = 150 + int(_passing(stroke)[3])
				var half := int((stroke._light_widths if night else stroke._ink_widths)[stroke.points.size() / 2])
				strength.append([_change(still, now, Rect2i(head - 110, y - half / 2, 60, half)), _change(still, now, Rect2i(head + 90, y - half / 2, 80, half)),
						_change(still, now, Rect2i(head - 110, y - int(0.75 * half), 60, half / 4))])
			print("       %s, detras del lapiz, delante y junto al borde: %s" % [title, strength])
			_check(strength.all(func(each: Array) -> bool: return each[0] > 3.0 * each[1] and each[0] > 0.012), "%s: cambia por donde acaba de pasar, no por delante" % title)
			_check(strength.slice(1).all(func(each: Array) -> bool: return each[2] > 0.3 * each[0]), "  y a todo lo ancho")
		await _play_on(39.7, 0.03) # Ya seco, un compás después: la tinta respira con el beat, y así va a la par
		await _dwell(5.0)
		var after := _change(rest, _screen(), Rect2i(150, 40, 850, 400))
		_check(_painting().strokes.all(func(stroke: MusicalStroke) -> bool: return _passing(stroke)[2] == 0.0) and (night or after < 0.002), "  y despues queda como estaba (%.4f)" % after) # De noche, el fondo se mueve
	_canvas._change_paper(_brasas().paper, 0, Vector2.ZERO)
	await _start_blank()


## Lo que cuestan 128 trazos tocados a mano con una herramienta, frente a los mismos en bucle y a los del cello, con el lastre de
## _measure_mirror(): cortos y a medias y, lo peor, largos y a fondo. Al final, recorriéndose los que pueden sonar a la vez.
func _measure_rubbed(brush: int) -> void:
	var role := Brushes.role_of(brush, 0)
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var ballast := _new_ballast()
	for skin: Array in [[Papers.STARS, "noche"], [Papers.SHEET, "papel"]]:
		for heavy: bool in [false, true]:
			for kind: String in ["en bucle", "de arco, de cello", "a mano"]:
				await _start_blank()
				_painting().background.show_paper(skin[0], 0, Vector2.ZERO, true)
				_canvas.toggle_playing()
				_audio.section = 0
				_audio.section_beat = -1.0
				_audio.beat = 4.0
				_hold_loop()
				_let_silk_go()
				_let_breath_go()
				_hold(role)
				if kind == "a mano":
					_canvas._touches[brush] = Brushes.Touch.BOW
					_canvas._show_brush()
				elif kind != "en bucle":
					_hold_bow(6)
				var length := 880 if heavy else 300
				for i in 128:
					var from := Vector2(80 + (40 if heavy else 330) * (i % 3), 60 + 4 * i)
					if heavy and kind == "a mano" and i >= 128 - Bow.AT_ONCE[role]:
						await _rub(from, from + Vector2(length, length / 15.0), 0.95, 0.4)
					else:
						_line(from, from + Vector2(length, length / 15.0), 0.95 if heavy else 0.5, 10)
				_canvas.toggle_playing()
				var creep := func() -> void: _audio.beat += 1e-6
				process_frame.connect(creep)
				_audio.beat = 15.5 # Nada suena
				await _seconds(1.2)
				var spent := await _gpu_time(ballast, 5)
				print("       %s, %3d trazos%s %s: %5.2f ms de GPU (lastre, %.2f ms)" % [skin[1], _painting().strokes.size(), " largos" if heavy else "", kind, spent.x, spent.y])
				if heavy and kind == "a mano":
					_audio.beat = 20.5
					await _seconds(0.3)
					spent = await _gpu_time(ballast, 5)
					print("       %s, con %d recorriendose: %5.2f ms (lastre, %.2f ms)" % [skin[1], _lit_bows().count(true), spent.x, spent.y])
				process_frame.disconnect(creep)
	ballast.queue_free()
	_hold_loop()
	_let_silk_go()
	_let_breath_go()
	await _start_blank()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)


# --- Soplo: el toque a mano del clarinete ---------------------------------------------------


func _hold_breath(pigment := 8) -> void:
	_canvas._brush = Brushes.PENCIL
	_canvas._pigments[Brushes.PENCIL] = pigment
	_canvas._touches[Brushes.PENCIL] = Brushes.Touch.BOW
	_canvas._show_brush()


func _let_breath_go() -> void:
	_canvas._touches[Brushes.PENCIL] = Brushes.Touch.LOOP
	_canvas._show_brush()


func _check_blow_button() -> void:
	await _start_blank()
	_hold_loop()
	_let_breath_go()
	var paints: PaintBox = _canvas.get_node("%PaintBox")
	var drop: IconButton = _ui("PigmentButton")
	var label: Label = _ui("InstrumentLabel")
	await _pick(3)
	await _click(drop)
	await _seconds(0.4)
	_check(paints.get_node("%Touches").visible and range(3).filter(func(i: int) -> bool: return paints.touch_of(i).visible) == [0, 1] and paints._touch == Brushes.Touch.LOOP and not drop.is_strung,
			"Con el lapiz, la caja enseña el bucle y el soplo, con el bucle marcado")
	await _click(paints.touch_of(Brushes.Touch.BOW))
	await _seconds(0.1)
	_check(paints._touch == Brushes.Touch.BOW and drop.is_strung and label.text == "Lápiz · soplo", "Con el soplo, un hilo cruza la gota y la barra lo nombra (%s)" % label.text)
	_check(Rect2(Vector2.ZERO, SIZE).grow_individual(-8, 0, -8, 0).encloses(_ui("Sheet").get_global_rect()), "  y sigue cabiendo (%.0f px)" % _ui("Sheet").size.x)
	await _shot("soplo_caja")
	await _click(drop)
	await _pick(0)
	_check(not drop.is_strung and paints._touch == Brushes.Touch.LOOP and "soplo" not in label.text, "El carbon sigue en bucle: cada herramienta recuerda el suyo")
	await _pick(3)
	_check(drop.is_strung, "  y el lapiz, el soplo")

	# Una capa propia, aparte de sus bucles y de los arcos.
	_button(Vector2(300, 162), true)
	_check(_audio.hand.size() == 6 and is_equal_approx(_audio.hand[3], 0.75), "Suena en el mismo evento de apoyar")
	await _rub_on(Vector2(300, 162), Vector2(700, 162), 0.6, 0.4)
	var stroke := _painting().strokes[0]
	var layer: FakeAudioBridge.Layer = _audio.layers[stroke.layer_id]
	await _frames(2)
	_check(stroke.is_bowed and not stroke.is_plucked and stroke.role == 3 and stroke.medium == Brushes.BREATH and stroke.bow.points == _audio.bows.values()[0][4], "Es un soplo de clarinete, con su material y su gesto")
	_check(layer.is_bowed and layer.pattern == 3 and is_equal_approx(layer.cutoff, RoleSound.BOW_CUTOFF) and is_equal_approx(layer.reverb, RoleSound.BOW_REVERB) and is_equal_approx(layer.expression, RoleSound.BOW_EXPRESSION), "  en una capa que suena como se aprobo")
	_check(stroke._ink.material == stroke._paints.ink(stroke.medium) and stroke._light.get_instance_shader_parameter(&"bristles") == 4.0, "  y se pinta como soplo: en papel tapa, no es una aguada")
	_let_breath_go()
	_hold(3)
	_line(Vector2(300, 170), Vector2(700, 190), 0.6)
	_check(_audio.layers.size() == 2 and _audio.bows.size() == 1 and _painting().strokes[1].medium == Brushes.MEDIUM[Brushes.PENCIL] and not _painting().strokes[1].is_bowed, "Un bucle de clarinete encima es otra capa (%d)" % _audio.layers.size())
	_canvas.clear()


## Las puntas son redondas, una nota corta no es más ancha que larga, y la goma y los matices tocan lo que se ve, no la cinta.
func _check_blow_shape() -> void:
	await _start_blank()
	_hold_breath()
	_line(Vector2(200, 200), Vector2(900, 200), 0.95, 40)
	_line(Vector2(200, 400), Vector2(240, 400), 0.95, 8)
	await _frames(2)
	var painting := _painting()
	var long := painting.strokes[0]
	var short := painting.strokes[1]
	var middle := long.points.size() / 2
	_check(long._wholes[0] == 0.0 and long._wholes[-1] == 0.0 and long._wholes[middle] == 1.0, "La cinta se cierra en las dos puntas y en medio esta entera")
	_check(long._ink_widths[middle] > 30.0 and long._light_widths[middle] > 38.0, "La cinta deja sitio al vaho (%.0f y %.0f px)" % [long._ink_widths[middle], long._light_widths[middle]])
	var widest := maxf(Array(short._ink_widths).max(), Array(short._light_widths).max())
	_check(2.0 * widest <= 1.05 * (short.points.size() - 1) * MusicalStroke.SPACING + 10.0 and widest < 26.0, "Una nota corta no es mas ancha que larga (%.0f px de alto y %.0f de largo)" % [2.0 * widest, (short.points.size() - 1) * MusicalStroke.SPACING])
	var told: PackedFloat32Array = long._ink_custom
	var at: int = 8 * long._sections[middle]
	_check(absf(fmod(told[at + 1], 2.0) - long._loads[middle]) < 0.001 and is_equal_approx(floorf(0.5 * told[at + 1]), MusicalStroke.WHOLE_STEPS) and absf(told[1]) < 2.0, "  y el shader sabe lo entera que esta en cada sitio")
	_check(is_equal_approx(absf(long._uvs[2 * middle].y), 2.0) and is_equal_approx(absf(long._uvs[0].y), 1.0), "  tambien de noche")

	# Lo que se ve calla a unos pocos px de la línea: ni la goma ni el dedo tienen que alcanzarla antes.
	for in_ink: bool in [false, true]:
		var seen := long.half_width_at(middle, in_ink)
		_check(seen > 8.0 and seen < 18.0, "En reposo se ve hasta %.0f px de la linea" % seen)
		_check(long.gap_to(Vector2(550, 200 + 0.6 * seen), 12.0, in_ink) <= 0.0 and long.gap_to(Vector2(550, 228), 6.0, in_ink) == INF, "  y se toca ahi, no en el vaho que aun no ha salido")
	_check(not long.cut(Vector2(550, 230), 12.0, true) and long.cut(Vector2(550, 210), 12.0, true), "La goma, igual")
	await _frames(2)
	var hole := long.gone.find(1)
	_check(hole > 0 and long._wholes[hole - 1] == 0.0 and long._wholes[hole - 6] == 1.0, "  y junto a un corte la cinta tambien se cierra redonda")
	_check(not long.paint_shade(0, Vector2(300, 246), 20.0, 0.8, true) and long.paint_shade(0, Vector2(300, 215), 20.0, 0.8, true), "Los matices, tambien")
	_let_breath_go()


## Dos a la vez, sin quitarles el sitio a los arcos. El que lleva la mano no cede nunca.
func _check_blow_room() -> void:
	var chord: Array[Vector2] = [Vector2(0.0, 4.0), Vector2(1.0, 4.0), Vector2(2.0, 4.0), Vector2(3.0, 4.0)]
	_check(Bow.let_go(chord, Bow.AT_ONCE[3]) == PackedInt32Array([0, 1]), "De cuatro soplos ceden los dos primeros")
	_check(Bow.let_go(chord, Bow.AT_ONCE[3], PackedInt32Array([0])) == PackedInt32Array([1, 2]), "  pero no el que lleva la mano, como en el motor")
	await _start_blank()
	_canvas.toggle_playing()
	_audio.section = 0
	_audio.section_beat = -1.0
	_audio.beat = 4.0
	for i in 8: # Cuatro cellos y cuatro clarinetes, alternados
		if i % 2:
			_hold_breath()
		else:
			_hold_bow(6)
		await _rub(Vector2(200, 60 + 60 * i), Vector2(700, 60 + 60 * i), 0.7, 0.4)
	_canvas.toggle_playing()
	await _play_on(8.12, 0.02)
	await _frames(6)
	var lit := _lit_bows()
	_check(lit == [true, false, true, false, true, true, true, true], "De cuatro soplos se recorren dos, y los cellos, todos %s" % [lit])
	_hold_loop()
	_let_breath_go()


func _breath_shown(stroke: MusicalStroke) -> float:
	return _passing(stroke)[2]


## El vaho sale ya bajo el lápiz, también en pausa, y al levantarlo se apaga detrás. Después vuelve con su vuelta.
func _check_blow_by_hand() -> void:
	await _start_blank()
	_hold_breath()
	_audio.section = 0
	_audio.section_beat = -1.0
	_audio.beat = 4.0
	_button(Vector2(200, 300), true)
	var began := Time.get_ticks_usec()
	var worst := 0.0
	while Time.get_ticks_usec() - began < 500000:
		await process_frame
		var t := (Time.get_ticks_usec() - began) * 2e-6
		_audio.beat = 4.0 + t
		_motion(Vector2(200, 300).lerp(Vector2(700, 300), t), 0.7)
		if t > 0.4:
			worst = maxf(worst, absf(_passing(_painting().drawing)[3] - MusicalStroke.SPACING * _painting().drawing.reach()))
	var drawing := _painting().drawing
	_check(_breath_shown(drawing) > 0.9 and _passing(drawing)[0] > 0.5 and worst < 60.0, "El vaho sale bajo el lapiz (a %.0f px como mucho)" % worst)
	_check(_passing(drawing)[1] == 0.0, "  y mientras se dibuja no se esta apagando")
	var trail: Vector4 = drawing._light.get_instance_shader_parameter(&"trail")
	_check(trail.x > trail.y and trail.y > trail.z and trail.z > trail.w and trail.w < 0.0, "Donde aun no estaba, el rastro se prolonga hacia atras %s" % trail)
	_button(Vector2(700, 300), false)
	var stroke := _painting().strokes[0]
	await _play_on(5.3, 0.02)
	_check(_breath_shown(stroke) > 0.5 and _passing(stroke)[1] > 0.1, "Al levantarlo se apaga detras (%.2f beats)" % _passing(stroke)[1])
	await _dwell(1.6) # Lo de la mano va en segundos de verdad
	await _play_on(7.9, 0.02)
	_check(_breath_shown(stroke) == 0.0, "  hasta que no queda nada")
	await _play_on(8.5, 0.02)
	_check(_passing(stroke)[0] > 0.5 and _breath_shown(stroke) > 0.9, "Y en el compas siguiente vuelve solo")

	# La que se tocó a mano llenaba su compás: sigue apagándose mientras empieza la siguiente.
	await _start_blank()
	_audio.beat = 4.0
	_button(Vector2(200, 300), true)
	began = Time.get_ticks_usec()
	while Time.get_ticks_usec() - began < 1950000:
		await process_frame
		var t := (Time.get_ticks_usec() - began) * 1e-6
		_audio.beat = 4.0 + 2.0 * t
		_motion(Vector2(200, 300).lerp(Vector2(900, 300), t / 1.95), 0.7)
	_button(Vector2(900, 300), false)
	await _play_on(8.4, 0.02)
	stroke = _painting().strokes[0]
	var before: Vector4 = stroke._light.get_instance_shader_parameter(&"trail_before")
	_check(_passing(stroke)[3] < 200.0 and before.x > 650.0, "Si llena el compas, lo de la mano acaba de apagarse mientras vuelve (%.0f y %.0f px)" % [_passing(stroke)[3], before.x])

	# En pausa el reloj no corre, pero se sopla igual.
	await _start_blank()
	_canvas.toggle_playing()
	_audio.beat = 4.0
	await _seconds(0.2)
	_button(Vector2(200, 300), true)
	began = Time.get_ticks_usec()
	while Time.get_ticks_usec() - began < 400000:
		await process_frame
		_motion(Vector2(200, 300).lerp(Vector2(600, 300), (Time.get_ticks_usec() - began) * 2.5e-6), 0.7)
	_check(_breath_shown(_painting().drawing) > 0.9 and _passing(_painting().drawing)[3] > 300.0, "En pausa tambien sale")
	_button(Vector2(600, 300), false)
	await _seconds(0.3)
	stroke = _painting().strokes[0]
	_check(_breath_shown(stroke) > 0.9 and _passing(stroke)[1] > 0.3, "  y se apaga a su paso, con el reloj parado")
	await _seconds(2.0)
	_check(_breath_shown(stroke) == 0.0, "  del todo")

	# Quieto: la mancha entera, sin un salto al levantarlo.
	_button(Vector2(900, 300), true)
	for i in 40:
		_motion(Vector2(900, 300), 0.8)
		await _seconds(0.015)
	var still := _passing(_painting().drawing)
	_button(Vector2(900, 300), false)
	await _frames(1)
	var left := _passing(_painting().strokes[1])
	_check(still[2] > 0.9 and absf(still[3] - left[3]) < 1.0 and still[3] > 30.0, "Con el lapiz quieto, toda la mancha echa vaho, y al levantarlo no salta (%.0f y %.0f px)" % [still[3], left[3]])

	# Apagado no echa nada, y lo deshecho vuelve sin repetir lo de la mano.
	await _start_blank()
	_audio.beat = 4.0
	await _rub(Vector2(200, 300), Vector2(700, 300), 0.7, 0.4)
	_tap_stroke(_painting().strokes[0])
	await _seconds(0.9)
	_check(_breath_shown(_painting().strokes[0]) == 0.0, "Apagado no echa vaho, tampoco el de la mano")
	_canvas.undo()
	_canvas.undo()
	_canvas.redo()
	await _frames(3)
	_check(_painting().strokes[0].blown_for == INF, "Rehecho, lo de la mano ya paso")
	_let_breath_go()


## Una pieza con soplos: en marcha, quietos, cortados, borrados, con copias, con matices y apagados, y un cello.
func _paint_breath() -> void:
	_hold_breath(8)
	await _rub(Vector2(200, 500), Vector2(700, 460), 0.7, 0.5)
	_audio.beat += 2.0
	_hold_breath(11)
	await _rub(Vector2(500, 200), Vector2(503, 200), 0.6, 0.4) # Quieto
	_hold_bow(0)
	await _rub(Vector2(150, 560), Vector2(900, 550), 0.6, 0.3)
	_hold_breath(1)
	_canvas._fold = 2
	await _rub(Vector2(700, 100), Vector2(900, 150), 0.5, 0.3)
	_canvas._fold = 1
	_audio.beat += 1.5
	await _frames(1)
	await _click(_ui("EraseButton"))
	_line(Vector2(400, 420), Vector2(400, 520), 0.4, 12)
	_line(Vector2(460, 200), Vector2(550, 200), 0.95, 12) # Entero, el quieto
	await _click(_ui("EraseButton"))
	_canvas._set_shades(true)
	_line(Vector2(500, 480), Vector2(680, 465), 0.8, 20)
	_canvas._set_shades(false)
	_hold_breath(12)
	await _rub(Vector2(300, 300), Vector2(600, 260), 0.9, 0.3)
	_audio.beat += 1.0
	await _frames(1)
	_tap_stroke(_painting().strokes[-1])
	_audio.beat += 1.0
	await _frames(3)
	_hold_loop()
	_let_breath_go()


## Deshacer, la cinta, «Volver a ver» y el archivo.
func _check_blow_works() -> void:
	await _start_blank()
	_keeper().folder = _works()
	_keeper().turn_over()
	_audio.section_beat = -1.0
	_audio.beat = 0.0
	await _frames(2)
	await _paint_breath()
	var painting := _painting()
	_check(painting.strokes.size() == 4 and _audio.bows.size() == 4 and painting.strokes.filter(func(stroke: MusicalStroke) -> bool: return stroke.medium == Brushes.BREATH).size() == 3 and _muted() == [false, false, false, true],
			"Una pieza con cuatro soplos, uno borrado y otro apagado, y un cello (%d)" % _audio.bows.size())
	_check(painting.strokes[0].gone.has(1) and painting.strokes[0].bow_mask != AudioLayer.WHOLE, "  y la goma calla solo el trozo que se ha llevado")
	await _down_and_up("Los soplos")
	var made := _final_look()
	var asked := _asked_of_engine()
	var first := _replay(_canvas.tape.reel({0: 64.0}))
	_check(_same_look(_look_of(painting, false), first[-1]) and first == _replay(_canvas.tape.reel({0: 64.0})), "Repetida, la pieza es la misma, siempre igual")
	_check(_go_back(_canvas.tape.reel({0: 64.0}), _muted()), "  tambien hacia atras")

	_keeper().flush(true)
	var path := _works().path_join(_files()[0])
	var file := WorkFile.read(path) as WorkFile
	_check(file != null and file.head.format == 5 and WorkFile.FORMAT == 5, "Se guarda en formato 5")
	_canvas.wipe()
	_check(_canvas.open_work(path) and _same_look(made, _final_look()) and _asked_of_engine() == asked, "Se abre igual, tambien para el motor")
	await _frames(20)
	_check(painting.strokes.all(func(stroke: MusicalStroke) -> bool: return stroke._mesh.get_surface_count() == 1) and painting.strokes[0]._ink.material == painting.strokes[0]._paints.ink(painting.strokes[0].medium), "  y se dibuja")
	_check(painting.strokes[0].blown_for == INF and _breath_shown(painting.strokes[0]) == 0.0, "  sin el vaho de cuando se pinto")
	await _click(_ui("ReplayButton"))
	var replay := _replayer()
	await _wait_until(func() -> bool: return replay.is_ready, 12.0)
	_check(replay.is_ready and not replay.has_diverged and replay._score.errors == 0 and replay._score.lowered == 5, "Volver a ver los escribe en su partitura (%d a mano)" % replay._score.lowered)
	_key(KEY_ESCAPE, true)
	_key(KEY_ESCAPE, false)
	await _wait_until(func() -> bool: return not replay.is_open, 3.0)

	# En la repetición el vaho sale también mientras se pinta, y es el mismo se llegue como se llegue.
	var seen := []
	for back: bool in [false, true]:
		var stage := SubViewport.new()
		stage.size = SIZE
		stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var other: Painting = load("res://scenes/painting.tscn").instantiate()
		var bridge := FakeAudioBridge.new()
		bridge.scenes = _audio.scenes
		bridge.playing = true
		stage.add_child(bridge)
		other.audio = bridge
		other.pace = MusicalStroke.Pace.STEPS
		root.add_child(stage)
		stage.add_child(other)
		other.home = _brasas()
		other.playing = true
		var reel: Reel = _canvas.tape.reel({0: 64.0})
		reel.open(other)
		var until: float = reel.takes[0].start + 0.6
		if back:
			reel.go_to(other, reel.beats)
			other.advance(1.0 / 30.0)
		var beat := until - 0.5
		while beat <= until + 1e-6:
			bridge.beat = beat
			reel.go_to(other, beat)
			other.advance(1.0 / 30.0)
			other.show_sound(1.0 / 30.0)
			beat += 0.05
		var blown := other.drawing if other.drawing != null else other.strokes[0]
		seen.append(blown._light.get_instance_shader_parameter(&"trail"))
		_check(_breath_shown(blown) > 0.8 and _passing(blown)[3] > 100.0, "Al repetirla, el vaho sale bajo el lapiz%s (%.0f px)" % [", tambien volviendo atras" if back else "", _passing(blown)[3]])
		stage.queue_free()
	_check(seen[0].is_equal_approx(seen[1]), "  y es el mismo")

	# El formato: sube con un soplo, y no con un bucle de lápiz.
	var capture := func() -> int:
			var work: WorkFile = Work.capture(painting, _canvas.tape, _audio, _canvas._biomes, _canvas._scene, _balance().levels)
			work.to_bytes()
			return work.head.format
	await _start_blank()
	_keeper().turn_over()
	_hold(3)
	_line(Vector2(300, 560), Vector2(700, 560), 0.6)
	_check(capture.call() == WorkFile.PLAIN, "Un bucle de lapiz, en el 2")
	_hold_breath()
	_line(Vector2(300, 100), Vector2(500, 100), 0.6)
	_let_breath_go()
	_check(capture.call() == WorkFile.FORMAT, "  y con un soplo, en el 5")
	await _click(_ui("EraseButton"))
	_line(Vector2(250, 100), Vector2(550, 100), 0.95, 20)
	await _click(_ui("EraseButton"))
	_check(painting.strokes.size() == 1 and capture.call() == WorkFile.FORMAT, "Borrado, su cinta aun lo lleva")
	_canvas.undo()
	_canvas.undo()
	_check(painting.strokes.size() == 1 and capture.call() == WorkFile.PLAIN, "  y deshecho, ya no")
	_keeper().folder = ""
	_remove_works()
	await _start_blank()


## Con ventana: la línea y su difumino, en reposo. Las cinco notas cortas son redondas.
func _check_blow_look() -> void:
	for paper: int in [Papers.HILLS, Papers.REEF]:
		var night: bool = Papers.at(paper).night
		var name := "noche" if night else "papel"
		await _start_blank()
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.2)
		_canvas._playing = false
		_audio.playing = false
		await _seconds(0.5)
		var before := _screen()
		_hold_breath(6)
		_line(Vector2(150, 100), Vector2(1000, 100), 0.12, 60)
		_line(Vector2(150, 200), Vector2(1000, 200), 0.45, 60)
		_line(Vector2(150, 310), Vector2(1000, 310), 0.95, 60)
		for i in 5: # Staccato, de flojo a fuerte
			_line(Vector2(150 + 130 * i, 430), Vector2(190 + 135 * i, 420), 0.24 + 0.17 * i, 8)
		_button(Vector2(150, 550), true)
		for i in range(1, 101): # De nada a todo, con dos vueltas cerradas
			var t := i / 100.0
			_motion(Vector2(150, 550) + Vector2(750 * t, 0) + 45.0 * Vector2(sin(TAU * 2.0 * t), cos(TAU * 2.0 * t) - 1.0), t)
		_button(Vector2(900, 550), false)
		await _seconds(6.0)
		await _shot("soplo_" + name)
		var after := _screen()
		var title := "De noche" if night else "En papel"
		var peak := []
		var width := []
		for y: int in [100, 200, 310]:
			var tops := 0.0
			var wide := 0.0
			for x in range(300, 900, 40):
				var profile := []
				for dy in range(-54, 55):
					var sum := 0.0
					for dx in range(0, 24, 3):
						var a := before.get_pixel(x + dx, y + dy)
						var b := after.get_pixel(x + dx, y + dy)
						sum += absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)
					profile.append(sum / 8.0)
				var top: float = profile.max()
				tops += top / 15.0
				wide += profile.filter(func(value: float) -> bool: return value > 0.5 * top).size() / 15.0
			peak.append(tops)
			width.append(wide)
		_check(width.max() < 9.0 and width.min() >= 1.0 and peak[0] > 0.25, "%s: una linea fina, que apenas engorda (%.1f, %.1f y %.1f px)" % ([title] + width))
		_check(peak[2] > peak[0], "  y que se carga al apretar (%.2f, %.2f y %.2f)" % peak)
		for kind in 3:
			for x in range(200, 640, 16):
				_painting().strokes[kind].paint_shade(kind, Vector2(x, [100, 200, 310][kind]), 30.0, 0.8, not night)
		await _click(_ui("EraseButton"))
		_line(Vector2(800, 150), Vector2(800, 360), 0.4, 20)
		await _click(_ui("EraseButton"))
		await _seconds(0.5)
		await _shot("soplo_%s_matices" % name)
		_tap_stroke(_painting().strokes[2])
		await _seconds(0.8)
		await _shot("soplo_%s_apagado" % name)
		_canvas._playing = true
		_audio.playing = true
	_let_breath_go()


## Con ventana: el vaho bajo el lápiz y en la vuelta. No se adelanta y, al recogerse, el papel queda idéntico.
func _check_blow_return_look() -> void:
	for paper: int in [Papers.SHEET, Papers.REEF]: # En blanco: ahí no se mueve nada más
		var night: bool = Papers.at(paper).night
		var title := "De noche" if night else "En papel"
		var name := "noche" if night else "papel"
		await _start_blank()
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.2)
		_canvas.toggle_playing()
		_audio.section = 0
		_audio.section_beat = -1.0
		_hold_breath(6)
		for i in 2: # Uno flojo y otro fuerte: no caben más a la vez
			var y := 130.0 + 200.0 * i
			_audio.beat = 4.0
			_button(Vector2(150, y), true)
			await _rub_on(Vector2(150, y), Vector2(1000, y), 0.3 + 0.6 * i, 0.5)
		await _seconds(0.12)
		await _shot("soplo_levantado_%s" % name)
		_button(Vector2(150, 540), true) # Y uno a medio pintar
		var began := Time.get_ticks_usec()
		while Time.get_ticks_usec() - began < 700000:
			await process_frame
			var t := (Time.get_ticks_usec() - began) / 700000.0
			_motion(Vector2(150 + 600 * t, 540 - 24 * sin(9.0 * t)), 0.2 + 0.7 * t)
		await _shot("soplo_directo_%s" % name)
		_canvas._finish_drawing()
		_button(Vector2(750, 540), false)
		_canvas.undo()
		_let_breath_go()
		_canvas.toggle_playing()
		_audio.beat = 34.0
		await _seconds(3.0)
		var still := _screen()
		_audio.beat = 35.7
		await _dwell(5.0)
		var rest := _screen()
		await _shot("soplo_vuelta_%s_0" % name)
		await _play_on(35.9)
		for moment: Array in [[36.25, 1], [36.62, 2], [37.05, 3], [37.7, 4]]:
			await _play_on(moment[0], 0.03)
			await _shot("soplo_vuelta_%s_%d" % [name, moment[1]])
			if moment[1] != 2:
				continue
			var now := _screen()
			var strength := []
			for i in 2:
				var y := 130 + 200 * i
				var stroke := _painting().strokes[i]
				var head: int = 150 + int(_passing(stroke)[3])
				var half := int((stroke._light_widths if night else stroke._ink_widths)[stroke.points.size() / 2])
				strength.append([_change(still, now, Rect2i(head - 130, y - half / 2, 60, half)), _change(still, now, Rect2i(head + 90, y - half / 2, 80, half)), _passing(stroke)[2]])
			print("       %s, detras del lapiz y delante: %s" % [title, strength])
			_check(strength.all(func(each: Array) -> bool: return each[0] > 3.0 * each[1] and each[0] > 0.008), "%s: el vaho sale por donde acaba de pasar, no por delante" % title)
			var loud := _painting().strokes[1]
			var reach := int(0.8 * (loud._light_widths if night else loud._ink_widths)[loud.points.size() / 2])
			var far := _change(still, now, Rect2i(150 + int(_passing(loud)[3]) - 260, 330 - reach, 160, reach / 2))
			_check(far > 0.004, "  y, fuerte, llega lejos de la linea (%.4f, a %d px)" % [far, reach])
		await _play_on(39.7, 0.03) # Ya recogido, un compás después: la tinta respira con el beat, y así va a la par
		await _dwell(5.0)
		var after := _change(rest, _screen(), Rect2i(150, 40, 850, 400))
		_check(_painting().strokes.all(func(stroke: MusicalStroke) -> bool: return _passing(stroke)[2] == 0.0) and (night or after < 0.002), "  y despues queda como estaba (%.4f)" % after) # De noche, el fondo se mueve
		await _check_short_blow(paper, title)
	_canvas._change_paper(_brasas().paper, 0, Vector2.ZERO)
	await _start_blank()


## Cinco notas cortas y a fondo, seguidas: cada una echa su nubecilla, redonda, que se abre en medio y no llega a las esquinas.
func _check_short_blow(paper: int, title: String) -> void:
	await _start_blank()
	_canvas._change_paper(paper, 0, Vector2.ZERO)
	await _seconds(2.2)
	_hold_breath(6)
	_canvas.toggle_playing()
	_audio.beat = 4.0
	await _seconds(1.5)
	var still := _screen()
	for i in 5:
		var from := Vector2(200 + 170 * i, 300)
		await _rub(from, from + Vector2(64, 0), 0.9, 0.12)
	await _seconds(0.12)
	var now := _screen()
	await _shot("soplo_corto_%s" % ("noche" if Papers.at(paper).night else "papel"))
	var puffs := []
	for i in range(2, 5): # Las primeras ya se han recogido
		var stroke := _painting().strokes[i]
		@warning_ignore("integer_division")
		var middle := stroke.points[stroke.points.size() / 2]
		var half := int(0.5 * stroke.points[0].distance_to(stroke.points[-1]))
		var up := int(0.55 * half)
		var corners := 0.0
		for corner: Vector2i in [Vector2i(-half, -up - 8), Vector2i(half - 10, -up - 8), Vector2i(-half, up - 2), Vector2i(half - 10, up - 2)]:
			corners += 0.25 * _change(still, now, Rect2i(Vector2i(middle) + corner, Vector2i(10, 10)))
		puffs.append([_change(still, now, Rect2i(Vector2i(middle) + Vector2i(-8, 5), Vector2i(16, 8))), corners])
	print("       %s, notas cortas, el vaho en medio y en las esquinas: %s" % [title, puffs])
	_check(puffs.all(func(each: Array) -> bool: return each[0] > 0.01 and each[1] < 0.4 * each[0]), "%s: una nota corta echa un vaho redondo" % title)
	_let_breath_go()


# --- Gotas sueltas ------------------------------------------------------------------------


func _hold_loose(role := 2) -> void:
	_hold(role)
	_canvas._touches[Brushes.DROPS] = Brushes.Touch.PLUCK
	_canvas._show_brush()


func _let_loose_go() -> void:
	_canvas._touches[Brushes.DROPS] = Brushes.Touch.LOOP
	_canvas._show_brush()


## Un toque que dura de verdad lo que tarda el motor en saber su fuerza.
func _peck(at: Vector2, pressure := 0.6) -> void:
	_button(at, true)
	_motion(at, pressure)
	await _seconds(0.05)
	_button(at, false)


func _drops_in(stroke: MusicalStroke) -> int:
	return stroke._drops_left().size()


func _check_loose_button() -> void:
	await _start_blank()
	_let_loose_go()
	_hold_loop()
	var paints: PaintBox = _canvas.get_node("%PaintBox")
	var drop: IconButton = _ui("PigmentButton")
	var label: Label = _ui("InstrumentLabel")
	await _pick(2)
	await _click(drop)
	await _seconds(0.4)
	var shown := func() -> Array: return range(3).filter(func(i: int) -> bool: return paints.touch_of(i).visible)
	_check(paints.get_node("%Touches").visible and shown.call() == [0, 2] and paints._touch == Brushes.Touch.LOOP, "Con las gotas, la caja enseña el bucle y las sueltas %s" % [shown.call()])
	var screen := Rect2(Vector2.ZERO, SIZE)
	_check(shown.call().all(func(i: int) -> bool: return screen.encloses(paints.touch_of(i).get_global_rect())) and not paints._panel.get_global_rect().intersects(_ui("Sheet").get_global_rect()),
			"  dentro de la pantalla y sin tapar la barra")
	await _click(paints.touch_of(Brushes.Touch.PLUCK))
	await _seconds(0.1)
	_check(drop.is_loose and not drop.is_strung and "suelt" in label.text, "Sueltas, la gota lleva otras dos y la barra lo nombra (%s)" % label.text)
	_check(screen.grow_individual(-8, 0, -8, 0).encloses(_ui("Sheet").get_global_rect()), "  y sigue cabiendo (%.0f px)" % _ui("Sheet").size.x)
	await _shot("gotas_caja")
	await _pick(0)
	await _seconds(0.3)
	_check(shown.call() == [0, 1] and not drop.is_loose and paints._touch == Brushes.Touch.LOOP, "El carbon sigue con sus dos, y con el bucle puesto")
	await _click(paints.touch_of(Brushes.Touch.BOW))
	await _click(drop)
	await _pick(4)
	_check(drop.is_loose and not drop.is_strung, "Cada herramienta recuerda el suyo, tambien con otro pigmento")
	await _pick(0)
	_check(drop.is_strung and not drop.is_loose, "  y el carbon, el arco")
	await _pick(1)
	_check(not drop.is_strung and not drop.is_loose, "  y la acuarela, en bucle, nada")
	_hold_loop()
	_let_loose_go()


func _check_loose_live() -> void:
	await _start_blank()
	_hold_loose()
	_audio.section = 0
	_audio.section_beat = 5.30
	var settled := _audio.settled
	_button(Vector2(300, 130), true)
	_check(_audio.hand.size() == 6 and is_equal_approx(_audio.hand[3], 1.0 - 130.0 / 648.0) and _audio.layers.values()[0].is_plucked, "Un toque pulsa la cuerda en el mismo evento de apoyar")
	_motion(Vector2(300, 130), 0.7)
	await _seconds(0.05)
	var stroke := _painting().drawing
	_check(_drops_in(stroke) == 1, "  y su gota se ve sin levantar el lapiz")
	_button(Vector2(300, 130), false)
	_check(_audio.hand.is_empty() and _audio.bows.size() == 1 and _painting().strokes == [stroke], "Al levantarlo, es un trazo con su nota")
	var bow: Array = _audio.bows.values()[0]
	_check(_audio.settled == settled + 1 and is_equal_approx(bow[2], _audio.settle_pluck(5.30)), "  llevada hacia el pulso, una sola vez (%.3f)" % bow[2])
	_audio.settled = settled
	_check(stroke.points.size() == MusicalStroke.DOT and stroke.points[1].distance_to(Vector2(300, 130)) < 0.01 and stroke.is_plucked and stroke.medium == Brushes.LOOSE, "La gota queda justo donde se toco")
	_check(stroke.bow.drops.size() == Bow.DROP and is_equal_approx(stroke.bow.drops[1], 1.0) and stroke.bow.drops[2] > 0.1, "  y guarda su sitio y su fuerza %s" % [stroke.bow.drops])
	_check(_canvas.tape.takes[-1].settings.bow == stroke.bow and stroke.bow.points == bow[4], "El trazo, su toma y el motor llevan el mismo gesto")
	var layer: FakeAudioBridge.Layer = _audio.layers.values()[0]
	await _frames(2)
	_check(is_equal_approx(layer.cutoff, RoleSound.PLUCK_CUTOFF[2]) and is_equal_approx(layer.reverb, RoleSound.PLUCK_REVERB) and layer.gestures == 0, "Su capa suena como se aprobo, sin forma ni motivo")

	# Un barrido.
	_audio.section_beat = 8.0
	_button(Vector2(200, 120), true)
	var began := Time.get_ticks_usec()
	var t := 0.0
	var seen := [0]
	while t < 1.0:
		await process_frame
		t = minf((Time.get_ticks_usec() - began) * 1e-6 / 0.6, 1.0)
		_motion(Vector2(200, 120).lerp(Vector2(900, 520), t), 0.3 + 0.6 * t)
		await _frames(1)
		seen.append(_drops_in(_painting().drawing))
	_button(Vector2(900, 520), false)
	var sweep: MusicalStroke = _painting().strokes[-1]
	var rising := range(1, seen.size()).all(func(i: int) -> bool: return seen[i] >= seen[i - 1])
	_check(_painting().strokes.size() == 2 and _painting().history.size() == 2 and _audio.bows.size() == 2, "Un barrido es un solo trazo y un solo gesto")
	_check(sweep.drops.size() == 7 * Bow.DROP and rising and seen.has(3), "  con una gota por cuerda, que salen segun se cruzan (%d)" % (sweep.drops.size() / Bow.DROP))
	var places := range(7).map(func(i: int) -> float: return sweep.drops[Bow.DROP * i + 1])
	var beats := range(7).map(func(i: int) -> float: return sweep.drops[Bow.DROP * i])
	var ordered := range(1, 7).all(func(i: int) -> bool: return places[i] > places[i - 1] and beats[i] > beats[i - 1])
	_check(ordered and places[0] == 0.0 and places[-1] <= sweep.points.size() - 1 and beats[-1] <= Bow.length(sweep.bow), "  en orden, sobre su recorrido y dentro del gesto")
	_check(sweep.drop_radius(18, true) > 1.5 * sweep.drop_radius(0, true), "  mas gorda cuanto mas fuerte (%.1f y %.1f px)" % [sweep.drop_radius(0, true), sweep.drop_radius(18, true)])
	_check(range(7).all(func(i: int) -> bool: return absf(sweep._drop_at(Bow.DROP * i).y - (120.0 + 400.0 * places[i] / (sweep.points.size() - 1))) < 14.0), "  y donde estaba el lapiz")
	_check(_audio.layers.size() == 1, "Toques y barridos comparten capa")
	_canvas.undo()
	_check(_painting().strokes.size() == 1 and _audio.bows.size() == 1, "Deshacer se lleva el barrido entero")
	_canvas.redo()
	_check(_painting().strokes.size() == 2 and _audio.bows.size() == 2 and _drops_in(_painting().strokes[1]) == 7, "  y Rehacer lo devuelve")

	# En pausa no hay pulso al que ir.
	_canvas.toggle_playing()
	await _frames(1)
	settled = _audio.settled
	_audio.section_beat = 3.10
	await _peck(Vector2(500, 200))
	await _peck(Vector2(500, 330))
	var paused := _audio.bows.values().slice(2)
	_check(_audio.settled == settled and paused.size() == 2 and paused.all(func(each: Array) -> bool: return is_equal_approx(each[2], 3.10)), "En pausa quedan en el beat en el que esta el reloj")
	_canvas.toggle_playing()

	# La celesta, en su capa; el carbón de arco, en otra.
	_hold_loose(4)
	await _peck(Vector2(700, 200))
	_check(_audio.layers.size() == 2 and _audio.layers.values()[1].is_plucked and _painting().strokes[-1].role == 4, "Con un pigmento claro es la celesta, en su propia capa")
	_canvas._fold = 4
	await _peck(Vector2(900, 200))
	_canvas._fold = 1
	_check(_painting().strokes[-1].copies.size() == 4 and _audio.bows.size() == 6 and is_equal_approx(_audio.bows.values()[-1][4][3], 0.0), "Con simetria hay cuatro gotas y una sola nota, en el centro")
	var layers := _audio.layers.size()
	_let_loose_go()
	_hold(2)
	_line(Vector2(300, 135), Vector2(500, 160), 0.6)
	_check(_audio.layers.size() == layers + 1 and not _painting().strokes[-1].is_bowed and _painting().strokes[-1].medium != Brushes.LOOSE, "Las gotas en bucle siguen siendo las de siempre, aparte")
	_audio.section_beat = -1.0

	# El primero de todos pone la música en marcha; un toque nunca es un roce.
	_canvas.clear()
	_audio.beat = 0.0
	_canvas._hold_music()
	_hold_loose()
	_button(Vector2(300, 300), true)
	_check(_audio.playing and not _audio.hand.is_empty(), "El primer toque pone la musica en marcha")
	_button(Vector2(300, 300), false)
	_check(_audio.playing and _painting().strokes.size() == 1 and _audio.bows.size() == 1, "  y por breve que sea, vale")

	# En una pieza con tramos.
	_canvas.clear()
	_canvas._cued = PackedInt32Array([2])
	await _peck(Vector2(300, 300))
	_check(not _painting().strokes[0].is_free and _audio.freed.is_empty() and _audio.bows.size() == 1, "En una pieza con tramos suenan sin soltar al arpa de los suyos")
	_canvas._cued = PackedInt32Array()
	_canvas.clear()
	_let_loose_go()


## La capa cabe entre las doce, y los 128 sitios se comparten.
func _check_loose_room() -> void:
	await _start_blank()
	_let_loose_go()
	for i in 3:
		_hold(2)
		_line(Vector2(80 + 420 * i, 150), Vector2(160 + 420 * i, 160), 0.6)
	_hold_loose()
	await _peck(Vector2(300, 300))
	_check(_audio.layers.size() == 4 and _painting().pool.layers.filter(func(layer: AudioLayer) -> bool: return layer.is_plucked).size() == 1, "La capa de las sueltas va aparte de las tres del arpa")
	_canvas.clear()
	_hold_bow()
	for i in 40:
		_line(Vector2(100 + 5 * i, 100 + 3 * i), Vector2(140 + 5 * i, 100 + 3 * i), 0.6, 6)
	_hold_loose()
	for i in 88:
		_tap(Vector2(60 + 11 * i, 80 + 5 * i))
	_check(_audio.bows.size() == 128 and _audio.layers.size() == 2, "Cuarenta arcos y 88 toques llenan los 128 sitios (%d)" % _audio.bows.size())
	_tap(Vector2(600, 100))
	_check(_audio.bows.size() == 128 and _painting().strokes.size() == 128, "  y uno mas no entra")
	_canvas.clear()
	_hold_loop()
	_let_loose_go()


## La goma se lleva gotas enteras, cada una con su nota.
func _check_loose_eraser() -> void:
	await _start_blank()
	_hold_loose()
	_audio.beat = 1.0
	await _rub(Vector2(200, 120), Vector2(900, 520), 0.5, 0.6)
	var stroke := _painting().strokes[0]
	var slot := stroke.bow_slot
	var third := stroke._drop_at(2 * Bow.DROP)
	_check(stroke.mask() == AudioLayer.WHOLE and _painting().stroke_at(third + Vector2(0, 8)) == stroke, "Entero, suena entero, y se le toca en la gota")
	await _click(_ui("EraseButton"))
	_button(third, true)
	_motion(third + Vector2(1, 0), 0.05)
	_button(third + Vector2(1, 0), false)
	await _frames(2)
	var mask: int = _audio.bows[slot][5]
	var held := func(i: int) -> bool: return Bow.is_open(stroke.bow, _audio.bows[slot][5], stroke.drops[Bow.DROP * i])
	_check(_drops_in(stroke) == 6 and mask == stroke.mask() and not held.call(2), "Tocar una gota se la lleva, con su nota")
	_check([0, 1, 3, 4, 5, 6].all(held), "  y las demas siguen sonando")
	_check(_audio.bows[slot][4] == stroke.bow.points, "  sin volver a mandar el gesto")
	var cut := _state()
	_canvas.undo()
	_check(_drops_in(stroke) == 7 and _audio.bows[slot][5] == AudioLayer.WHOLE, "Deshacer la devuelve")
	_canvas.redo()
	_check(_drops_in(stroke) == 6 and _state() == cut, "  y Rehacer se la vuelve a llevar")
	# Entre dos gotas no hay nada: ni que borrar ni que tocar.
	var between := stroke._drop_at(4 * Bow.DROP).lerp(stroke._drop_at(5 * Bow.DROP), 0.5)
	_button(between, true)
	_motion(between + Vector2(1, 0), 0.02)
	_button(between + Vector2(1, 0), false)
	_check(_state() == cut and _audio.bows[slot][5] == mask and _painting().history.size() == 2 and _painting().stroke_at(between) == null, "Entre dos no hay nada que borrar ni que tocar")
	_check(stroke.gone.count(1) >= 5 and not stroke.gone[0] and not stroke.gone[-1], "Con la gota se fue toda su parte del recorrido (%d de %d puntos)" % [stroke.gone.count(1), stroke.gone.size()])
	for i in 7:
		var at := stroke._drop_at(Bow.DROP * i)
		_button(at, true)
		_motion(at + Vector2(1, 0), 0.05)
		_button(at + Vector2(1, 0), false)
	_check(_painting().strokes.is_empty() and _audio.bows.is_empty() and _audio.layers.is_empty(), "Con la ultima gota se va el trazo, y la capa se apaga")
	_canvas.undo()
	_check(_painting().strokes.size() == 1 and _audio.bows.size() == 1 and _drops_in(_painting().strokes[0]) >= 1, "  y Deshacer lo trae de vuelta")
	_canvas.clear()
	await _click(_ui("EraseButton"))
	await _peck(Vector2(400, 300))
	await _click(_ui("EraseButton"))
	_line(Vector2(380, 300), Vector2(420, 300), 0.1, 6)
	_check(_painting().strokes.is_empty() and _audio.bows.is_empty(), "Un toque se borra de una vez")
	await _click(_ui("EraseButton"))

	# Los matices.
	_canvas.clear()
	await _rub(Vector2(200, 120), Vector2(900, 520), 0.5, 0.4)
	_canvas._set_shades(true)
	_line(Vector2(200, 120), Vector2(900, 520), 0.8, 40)
	_canvas._set_shades(false)
	await _frames(3)
	_check(_audio.layers.values()[0].sends.x > 0.3, "El Agua moja la capa de las sueltas (%.2f)" % _audio.layers.values()[0].sends.x)
	_canvas._show_brush()
	_let_loose_go()


func _check_loose_muting() -> void:
	await _start_blank()
	_hold_loose()
	for x: float in [250.0, 500.0, 750.0]:
		await _peck(Vector2(x, 300))
	var painting := _painting()
	_audio.orders.clear()
	_tap_stroke(painting.strokes[1], 1)
	var slot: int = painting.strokes[1].bow_slot
	_check(_muted() == [false, true, false] and _audio.orders == [[&"bow", slot, true]] and _audio.bows.size() == 3, "Una gota se apaga sola, y conserva su sitio")
	_tap_stroke(painting.strokes[1], 1)
	_check(_muted() == [false, false, false] and not _audio.bows[slot][6], "  y se enciende")
	_tap_stroke(painting.strokes[2], 1)
	await _down_and_up("Con gotas apagadas")
	_let_loose_go()


## Una pieza con toques y barridos de los dos instrumentos, cortados, apagados y con matices.
func _paint_loose() -> void:
	_hold_loose()
	await _peck(Vector2(250, 200), 0.4)
	_audio.beat += 1.3
	await _rub(Vector2(300, 520), Vector2(900, 120), 0.8, 0.5)
	_audio.beat += 1.0
	_hold_loose(4)
	_canvas._fold = 2
	await _peck(Vector2(300, 420), 0.9)
	_canvas._fold = 1
	_audio.beat += 1.7
	_hold_loop()
	_hold(0)
	_line(Vector2(150, 560), Vector2(900, 550), 0.6)
	_hold_loose()
	await _peck(Vector2(700, 480), 0.6)
	_audio.beat += 0.4
	await _frames(1)
	await _click(_ui("EraseButton"))
	var cut := _painting().strokes[1]._drop_at(3 * Bow.DROP)
	_line(cut, cut + Vector2(2, 0), 0.1, 4)
	await _click(_ui("EraseButton"))
	_canvas._set_shades(true)
	_line(Vector2(300, 520), Vector2(600, 320), 0.8, 20)
	_canvas._set_shades(false)
	_audio.beat += 1.0
	await _frames(1)
	_tap_stroke(_painting().strokes[0], 1)
	_audio.beat += 1.0
	await _frames(3)
	_let_loose_go()


func _check_loose_works() -> void:
	await _start_blank()
	_keeper().folder = _works()
	_keeper().turn_over()
	_audio.beat = 0.0
	await _frames(2)
	await _paint_loose()
	_check(_painting().strokes.size() == 5 and _audio.bows.size() == 4 and _painting().history.size() == 8, "Una pieza con dos toques, un barrido, una gota de celesta y un bucle (%d y %d)" % [_audio.bows.size(), _painting().history.size()])
	await _down_and_up("Las gotas sueltas")
	var made := _final_look()
	var asked := _asked_of_engine()
	var reel: Reel = _canvas.tape.reel({0: 64.0})
	var first := _replay(reel)
	var second := _replay(_canvas.tape.reel({0: 64.0}))
	_check(_same_look(_look_of(_painting(), false), first[-1]), "Repetida, la pieza es la misma, con las mismas gotas")
	_check(first == second, "  y siempre igual, en todo momento")

	_keeper().flush(true)
	var path := _works().path_join(_files()[0])
	var file := WorkFile.read(path) as WorkFile
	_check(file != null and file.head.format == 4 and file.state.strokes.filter(func(data: Dictionary) -> bool: return data.get("bow", {}).has("drops")).size() == 4, "Se guarda en formato 4, con las gotas dentro de cada gesto")
	_canvas.wipe()
	_check(_canvas.open_work(path) and _same_look(made, _final_look()), "Se abre igual, dato a dato")
	_check(_asked_of_engine() == asked, "  y el motor recibe los mismos gestos")
	_check(_painting().pool.layers.filter(func(layer: AudioLayer) -> bool: return layer.is_plucked).size() == 2, "  en sus dos capas")
	await _frames(20)
	_check(_painting().strokes.filter(func(stroke: MusicalStroke) -> bool: return stroke.is_plucked).all(func(stroke: MusicalStroke) -> bool:
			return stroke._drop_mesh != null and stroke._drop_mesh.get_surface_count() == 1 and stroke._mesh.get_surface_count() == 0), "  y se dibujan, sin nada entre ellas")

	# «Volver a ver», con el puente de la partitura.
	await _click(_ui("ReplayButton"))
	var replay := _replayer()
	await _wait_until(func() -> bool: return replay.is_ready, 12.0)
	_check(replay.is_ready and not replay.has_diverged and replay._score.errors == 0 and replay._score.lowered == 4 and replay._score.bows.size() == 4 and replay._score.settled == 0,
			"Volver a ver escribe las gotas en su partitura, sin volver a acercarlas al pulso (%d a mano, %d en su beat)" % [replay._score.lowered, replay._score.bows.size()])
	_key(KEY_ESCAPE, true)
	_key(KEY_ESCAPE, false)
	await _wait_until(func() -> bool: return not replay.is_open, 3.0)

	# El formato.
	var capture := func() -> int:
			var work: WorkFile = Work.capture(_painting(), _canvas.tape, _audio, _canvas._biomes, _canvas._scene, _balance().levels)
			work.to_bytes()
			return work.head.format
	await _start_blank()
	_keeper().turn_over()
	_hold_bow()
	_line(Vector2(300, 100), Vector2(500, 100), 0.6)
	_hold_loop()
	_hold(2)
	_line(Vector2(300, 400), Vector2(500, 400), 0.6)
	_check(capture.call() == WorkFile.BOWED, "Con un arco y gotas en bucle sigue en el 3")
	_hold_loose()
	await _peck(Vector2(800, 300))
	_check(capture.call() == 4, "  y con una suelta, en el 4")
	_canvas.undo()
	_check(capture.call() == WorkFile.BOWED, "  que deshecha no cuenta")
	_let_loose_go()
	_keeper().folder = ""
	_remove_works()
	await _start_blank()


## Lo que enseña cada trazo: los segundos que hace que empezó la vuelta de sus pulsos y cuánto se ven.
func _chime(stroke: MusicalStroke) -> Vector2:
	var chime: Variant = stroke._ink.get_instance_shader_parameter(&"chime")
	return chime if chime != null else Vector2.ZERO


## Los pulsos que lleva preparados: [dónde, a los cuántos segundos, púas].
func _pulses(stroke: MusicalStroke) -> Array:
	var list := []
	if not stroke._rung_arrays.is_empty():
		for vertex in range(0, stroke._rung_arrays[Mesh.ARRAY_VERTEX].size(), 4):
			var second: PackedFloat32Array = stroke._rung_arrays[Mesh.ARRAY_CUSTOM1].slice(4 * vertex, 4 * vertex + 4)
			list.append([stroke._rung_arrays[Mesh.ARRAY_VERTEX][vertex], second[0], int(second[1])])
	return list


## Los que están sobre una de sus gotas.
func _on_drops(stroke: MusicalStroke) -> int:
	return _pulses(stroke).filter(func(pulse: Array) -> bool: return Array(stroke._drops_left()).any(func(i: int) -> bool: return stroke._drop_at(i).distance_to(pulse[0]) < 0.01)).size()


## Cada gota se eriza con su nota: bajo el lápiz y cada vez que vuelve.
func _check_loose_ring() -> void:
	_check([43, 60, 70, 93].map(func(midi: int) -> int: return MusicalStroke.spikes_of(2, midi)) == [3, 4, 4, 5] and [69, 77, 85, 100].map(func(midi: int) -> int: return MusicalStroke.spikes_of(4, midi)) == [7, 8, 9, 10],
			"Pocas puas en el arpa y muchas en la celesta, mas cuanto mas aguda")
	await _start_blank()
	_audio.section = 0
	_audio.section_beat = -1.0
	_audio.beat = 1.0
	_hold_loose()
	_button(Vector2(300, 130), true)
	_motion(Vector2(300, 130), 0.7)
	await _dwell(0.05)
	var dot := _painting().drawing
	_check(_pulses(dot).size() == 1 and _pulses(dot)[0][0].distance_to(Vector2(300, 130)) < 9.0 and _chime(dot).x > 0.02 and _chime(dot).x < 0.3 and _chime(dot).y == 1.0, "Un toque se eriza bajo el lapiz (%s)" % _chime(dot))
	_button(Vector2(300, 130), false)
	await _dwell(0.1)
	_check(_on_drops(dot) == 1 and _chime(dot).x > 0.1, "  y sigue al levantarlo")
	_audio.beat = 5.0
	await _rub(Vector2(200, 120), Vector2(900, 520), 0.6, 0.5) # 5 a 6
	var sweep := _painting().strokes[1]
	await _dwell(0.05)
	var onsets := _pulses(sweep).map(func(pulse: Array) -> float: return pulse[1])
	_check(_pulses(sweep).size() == 7 and _on_drops(sweep) == 7 and range(1, 7).all(func(i: int) -> bool: return onsets[i] > onsets[i - 1]) and onsets[-1] > 0.3 and onsets[-1] < 0.6, "En un barrido, cada una a su tiempo %s" % [onsets])
	await _dwell(2.6)
	_check(_chime(sweep) == Vector2.ZERO and _chime(dot) == Vector2.ZERO, "Y despues, en reposo")

	# Vuelven cada 4 compases.
	await _play_on(14.0)
	_check(_chime(sweep) == Vector2.ZERO and _chime(dot) == Vector2.ZERO, "Hasta que no vuelven no se mueven")
	var listed := _audio.listed
	await _play_on(17.5)
	await _dwell(0.3)
	_check(_on_drops(dot) == 1 and absf(_chime(dot).x - 0.25) < 0.05 and _chime(dot).y > 0.9 and _chime(sweep) == Vector2.ZERO, "A los 4 compases el toque se eriza solo, con su nota (%s)" % _chime(dot))
	await _play_on(21.6)
	await _dwell(0.1)
	_check(_on_drops(sweep) == 7 and absf(_chime(sweep).x - 0.3) < 0.05 and _chime(dot) == Vector2.ZERO, "  y el barrido, en su beat (%s)" % _chime(sweep))
	_check(_audio.listed - listed == 2, "  preguntando al motor una sola vez por vuelta (%d)" % (_audio.listed - listed))

	# En pausa se apagan, y al seguir, siguen.
	_canvas.toggle_playing()
	await _seconds(1.5)
	_check(_chime(sweep) == Vector2.ZERO, "En pausa se recogen")
	_button(Vector2(1000, 130), true)
	_motion(Vector2(1000, 130), 0.7)
	await _seconds(0.1)
	_button(Vector2(1000, 130), false)
	await _seconds(0.2)
	var still := _painting().strokes[-1]
	_check(_on_drops(still) == 1 and _chime(still).x > 0.2 and _chime(still).y == 1.0, "  pero lo que se toca en pausa suena, y se eriza (%s)" % _chime(still))
	_canvas.undo()
	_canvas.toggle_playing()
	await _play_on(21.7)
	await _dwell(0.3)
	_check(_chime(sweep).y > 0.9, "  y al dar a Play siguen por donde iban")

	# Con otro acorde, las notas caen en otros sitios del recorrido.
	await _play_on(26.0)
	_audio.other_chord = 6.0
	await _play_on(37.6)
	await _dwell(0.1)
	var places := _pulses(sweep)
	_check(places.size() == 7 and _on_drops(sweep) <= 2, "Con otro acorde brotan tambien entre dos gotas (%d de %d, en su sitio)" % [_on_drops(sweep), places.size()])
	_check(places.all(func(pulse: Array) -> bool: return range(1, sweep.points.size()).any(func(i: int) -> bool:
			return Geometry2D.get_closest_point_to_segment(pulse[0], sweep.points[i - 1], sweep.points[i]).distance_to(pulse[0]) < 0.1)), "  siempre por donde fue el lapiz")
	_audio.other_chord = 0.0

	# Lo borrado calla: en su sitio ya no brota nada, tampoco con otro acorde.
	await _play_on(42.0)
	await _click(_ui("EraseButton"))
	var third := sweep._drop_at(2 * Bow.DROP)
	_line(third, third + Vector2(1, 0), 0.05, 2)
	await _click(_ui("EraseButton"))
	await _play_on(53.6)
	await _dwell(0.1)
	_check(_pulses(sweep).size() == 6 and _on_drops(sweep) == 6, "La borrada no se eriza, y las demas si")
	_audio.other_chord = 1.0
	await _play_on(69.6)
	await _dwell(0.1)
	_check(_pulses(sweep).size() == 6, "  tampoco con otro acorde")
	_audio.other_chord = 0.0

	# Apagar, y otra escena.
	_tap_stroke(sweep, 0)
	await _dwell(1.5)
	_check(sweep.muted and _chime(sweep) == Vector2.ZERO, "Apagada, se recoge")
	_tap_stroke(sweep, 0)
	await _dwell(1.0)
	_check(_chime(sweep).y > 0.9, "  y encendida a mitad, sigue")
	await _play_on(76.0)
	await _dwell(1.0)
	_audio.beat = 85.3
	await _dwell(0.1)
	var going := _chime(sweep).x
	_audio.is_between = true
	await _dwell(0.2)
	_check(_chime(sweep).x > going + 0.15 and _chime(sweep).y > 0.5, "Al entrar otra escena, lo que sonaba acaba a su paso (%.2f y %.2f)" % [going, _chime(sweep).x])
	_audio.is_between = false

	# Lo que cuestan 128 que vuelven a la vez.
	_canvas.clear()
	_audio.beat = 128.0
	_canvas.toggle_playing() # Todas en el mismo beat
	for i in 128:
		_line(Vector2(60 + 6 * i, 120 + 2 * i), Vector2(260 + 6 * i, 320 + 2 * i), 0.5, 10)
	_check(_audio.bows.size() == 128, "Con 128 barridos")
	_canvas.toggle_playing()
	_audio.beat = 142.0
	await _dwell(2.5)
	_audio.beat = 144.05
	var began := Time.get_ticks_usec()
	_painting()._follow_bows(1.0 / 60.0)
	var enters := (Time.get_ticks_usec() - began) / 1000.0
	began = Time.get_ticks_usec()
	for i in 100:
		_audio.beat += 0.0001
		_painting()._follow_bows(1.0 / 60.0)
	var cost := (Time.get_ticks_usec() - began) / 100000.0
	print("       128 barridos que vuelven a la vez: %.2f ms de CPU al empezar y %.2f por fotograma" % [enters, cost])
	_check(_painting().strokes.all(func(stroke: MusicalStroke) -> bool: return _pulses(stroke).size() >= 2) and cost < 3.0, "  que se erizan a la vez, y seguirlos cuesta poco")
	_let_loose_go()


## En «Volver a ver» y en el vídeo, lo mismo en cada momento, se llegue como se llegue.
func _check_loose_ring_replayed() -> void:
	await _start_blank()
	_audio.beat = 0.0
	await _frames(2)
	_hold_loose()
	await _peck(Vector2(300, 130))
	_audio.beat = 3.0
	await _rub(Vector2(200, 120), Vector2(900, 520), 0.6, 0.5)
	_let_loose_go()
	_audio.beat = 6.0
	await _frames(2)
	var score: Node = _audio.new_score()
	var deaf: Node = ReplayAudio.new()
	root.add_child(deaf)
	var made := Replay.new_painting(deaf, MusicalStroke.Pace.STEPS, _canvas._biomes[0], Vector2i(1152, 648), Vector2i(1152, 648))
	root.add_child(made.get_parent())
	made.frame(Vector2(1152, 648), Vector2.ZERO)
	var reel: Reel = _canvas.tape.reel({0: 64.0})
	reel.open(made)
	made.playing = true
	var step := func(seconds: float) -> Array:
			deaf.move_to(seconds, score, _audio)
			reel.go_to(made, deaf.beat)
			made.advance(1.0 / 30.0)
			return made.strokes.map(func(stroke: MusicalStroke) -> Array: return [_chime(stroke), _pulses(stroke) if _chime(stroke).y > 0.0 else []])
	var seen := []
	for i in 14 * 30:
		seen.append(step.call(i / 30.0))
	var sweep: Callable = func(i: int) -> Array: return seen[i][1] if seen[i].size() > 1 else [Vector2.ZERO, []]
	var struck := range(seen.size()).filter(func(i: int) -> bool: return sweep.call(i)[0].y > 0.0)
	var again := struck.filter(func(i: int) -> bool: return i > 6 * 30)
	_check(made.strokes.size() == 2 and struck.size() > again.size() and not again.is_empty() and sweep.call(5 * 30)[0] == Vector2.ZERO, "Al volver a ver se erizan al pintarlas y al volver")
	_check(absf(again[0] / 15.0 - 19.0) < 0.3 and sweep.call(again[0] + 10)[1].size() == 7, "  4 compases despues, todas (beat %.2f)" % (again[0] / 15.0))
	for moment: int in [int(struck[0]) + 8, int(again[0]) + 8]:
		for path: Array in [[13.9, "hacia atras"], [0.0, "de un salto"]]:
			step.call(path[0])
			var there: Array = []
			for i in range(moment - 6, moment + 1):
				there = step.call(i / 30.0)
			_check(there[1][1] == sweep.call(moment)[1] and there[1][0].distance_to(sweep.call(moment)[0]) < 0.1, "Yendo %s al beat %.1f se ve lo mismo (%s y %s)" % [path[1], moment / 15.0, there[1][0], sweep.call(moment)[0]])
	made.get_parent().free()
	deaf.free()
	score.free()


## Con ventana: las púas se ven, solo alrededor de la gota que suena, y al acabar queda como estaba.
func _check_loose_ring_look() -> void:
	for paper: int in [Papers.SHEET, Papers.REEF]:
		var night: bool = Papers.at(paper).night
		var title := "De noche" if night else "En papel"
		await _start_blank()
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.2)
		_canvas.toggle_playing()
		_audio.section = 0
		_audio.section_beat = -1.0
		_audio.beat = 4.0
		var forces := [0.15, 0.5, 0.95]
		for role: int in [2, 4]:
			_hold_loose(role)
			for i in 3:
				await _peck(Vector2((130 if role == 2 else 690) + 170 * i, 150), forces[i])
		_hold_loose()
		_audio.beat = 4.0
		await _rub(Vector2(120, 560), Vector2(620, 330), 0.7, 0.4)
		_hold_loose(4)
		await _rub(Vector2(690, 560), Vector2(1060, 330), 0.7, 0.4)
		_let_loose_go()
		await _seconds(2.5)
		var rest := _screen()
		await _shot("puas_%s_0" % ("noche" if night else "papel"))
		_canvas.toggle_playing()
		_audio.beat = 19.5
		await _dwell(0.2)
		var spots := func(now: Image) -> Array:
				return range(6).map(func(i: int) -> float: return _change(rest, now, Rect2i((130 if i < 3 else 690) + 170 * (i % 3) - 30, 120, 60, 60)))
		for k in 5:
			var beat: float = 20.0 + 2.0 * [0.05, 0.12, 0.22, 0.40, 0.70][k]
			await _play_on(beat, 0.1)
			await _dwell(0.05)
			await _shot("puas_%s_%d" % ["noche" if night else "papel", k + 1])
			if k == 0: # Con las puas en lo mas alto: la celesta rebota enseguida
				var now := _screen()
				var change: Array = spots.call(now)
				var apart := _change(rest, now, Rect2i(560, 60, 60, 180))
				_check(change.min() > 0.005 and change.min() > 3.0 * apart, "%s: al sonar, cada una se eriza (%s), y entre ellas nada (%.4f)" % [title, change.map(func(x: float) -> String: return "%.3f" % x), apart])
				_check(change[2] > change[0] and change[5] > change[3], "  mas cuanto mas fuerte")
		await _play_on(26.0, 0.1)
		await _dwell(0.5)
		var after: Array = spots.call(_screen())
		_check(night or after.max() < 0.003, "  y despues queda como estaba (%.4f)" % after.max())
	_canvas._change_paper(_brasas().paper, 0, Vector2.ZERO)
	await _start_blank()


## Lo que cuestan 128 trazos de gotas sueltas que vuelven a la vez, frente a los mismos en reposo, con el lastre de _measure_mirror().
## Cada caso, dos veces y alternados: si no coinciden, la medida no vale.
func _measure_loose() -> void:
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var ballast := _new_ballast()
	for skin: Array in [[Papers.STARS, "noche"], [Papers.SHEET, "papel"]]:
		for sweeps: bool in [false, true]:
			await _start_blank()
			_painting().background.show_paper(skin[0], 0, Vector2.ZERO, true)
			var empty := await _gpu_time(ballast, 15)
			_canvas.toggle_playing()
			_audio.beat = 128.0
			for i in 128:
				_hold_loose(2 if i % 2 else 4)
				var from := Vector2(70 + 62 * (i % 16), 70 + 60 * (i >> 4))
				if sweeps:
					_line(from, from + Vector2(110, 130 if i < 64 else -130), 0.7, 8)
				else:
					_line(from, from + Vector2(1, 0), 0.7, 2)
			var notes: int = _painting().strokes.map(func(stroke: MusicalStroke) -> int: return _drops_in(stroke)).reduce(func(a: int, b: int) -> int: return a + b)
			_canvas.toggle_playing()
			_audio.beat = 142.0
			await _dwell(2.5)
			var creep := func() -> void: _audio.beat += 1e-6
			process_frame.connect(creep)
			var idle: Array[float] = []
			var busy: Array[float] = []
			for i in 2:
				_audio.beat = 142.0
				await _seconds(0.3)
				idle.append((await _gpu_time(ballast, 15)).x)
				_audio.beat = 144.3 # 0,15 s después de atacar
				await _seconds(0.3)
				busy.append((await _gpu_time(ballast, 15)).x)
			var rings := _painting().strokes.filter(func(stroke: MusicalStroke) -> bool: return _chime(stroke).y > 0.9).size()
			process_frame.disconnect(creep)
			await _shot("coste_%s_%d" % [skin[1], int(sweeps)])
			print("       %s, %d trazos de gotas (%d notas), %d sonando: en reposo, %.2f y %.2f ms de GPU; erizadas, %.2f y %.2f (lienzo vacio, %.2f; lastre, %.2f)" % [
					skin[1], _painting().strokes.size(), notes, rings, idle[0], idle[1], busy[0], busy[1], empty.x, empty.y])
	ballast.queue_free()
	_let_loose_go()
	await _start_blank()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)


## Cómo se ven, con la GPU: una gota por nota, más gorda cuanto más fuerte.
func _check_loose_look() -> void:
	await _start_blank()
	for paper: int in [Papers.SHEET, Papers.REEF]: # La hoja lisa no se mueve por detrás
		var night: bool = Papers.at(paper).night
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.2)
		_canvas._playing = false
		_audio.playing = false
		await _seconds(0.5)
		var before := _screen()
		_hold_loose()
		var sizes := [0.05, 0.3, 0.6, 0.95]
		for i in 4:
			await _peck(Vector2(180 + 130 * i, 130), sizes[i])
		_hold_loose(4)
		for i in 4:
			await _peck(Vector2(720 + 110 * i, 130), sizes[i])
		_hold_loose()
		await _rub(Vector2(150, 480), Vector2(560, 210), 0.45, 0.5)
		_button(Vector2(640, 520), true)
		for i in range(1, 61): # Sube y baja, cada vez más fuerte
			var t := i / 60.0
			_motion(Vector2(640 + 420 * t, 370 + 150 * cos(TAU * 1.5 * t)), t)
			await _frames(1)
		_button(Vector2(1060, 220), false)
		await _seconds(2.5) # Se han erizado al tocarlas
		await _shot("gotas_noche" if night else "gotas_papel")
		var after := _screen()
		var area := func(at: Vector2, now: Image) -> int:
			var count := 0
			for dy in range(-46, 47):
				for dx in range(-46, 47):
					var a := before.get_pixel(int(at.x) + dx, int(at.y) + dy)
					var b := now.get_pixel(int(at.x) + dx, int(at.y) + dy)
					count += int(absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.3)
			return count
		var force := func(now: Image) -> float: # Cuánto se nota la cuarta
			var sum := 0.0
			for dy in range(-46, 47):
				for dx in range(-46, 47):
					var a := before.get_pixel(570 + dx, 130 + dy)
					var b := now.get_pixel(570 + dx, 130 + dy)
					sum += absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)
			return sum
		var heard: float = force.call(after)
		var areas := range(4).map(func(i: int) -> int: return area.call(Vector2(180 + 130 * i, 130), after))
		_check(areas[0] > 20 and range(1, 4).all(func(i: int) -> bool: return areas[i] > 1.25 * areas[i - 1]), "%s: cada toque, una gota, mas gorda cuanto mas fuerte %s" % ["De noche" if night else "En papel", areas])
		var sweep: MusicalStroke = _painting().strokes[8]
		var on := range(0, sweep.drops.size(), Bow.DROP).map(func(i: int) -> int: return area.call(sweep._drop_at(i), after))
		_check(on.min() > 60, "  y en el barrido, una por cuerda %s" % [on])
		# Con los tres matices, uno detrás de otro, y una apagada.
		var ends := [sweep.points[0], sweep.points[-1]]
		_canvas._set_shades(true)
		for shade in 3:
			_canvas._shade = shade
			_line(ends[0].lerp(ends[1], shade / 3.0), ends[0].lerp(ends[1], (shade + 0.9) / 3.0), 0.95, 20)
		_canvas._set_shades(false)
		_canvas._show_brush()
		_tap_stroke(_painting().strokes[3], 1)
		await _seconds(1.5)
		await _shot("gotas_matices_noche" if night else "gotas_matices_papel")
		after = _screen()
		_check(_painting().strokes[3].muted and force.call(after) < 0.6 * heard, "  apagada, apenas se nota (%.0f de %.0f)" % [force.call(after), heard])
		_canvas._playing = true
		_audio.playing = true
		_canvas.clear()
		await _seconds(0.4)
	_let_loose_go()
	_canvas._change_paper(_brasas().paper, 0, Vector2.ZERO)
	await _start_blank()


# --- Apagar y encender --------------------------------------------------------------------


func _muted() -> Array:
	return _painting().strokes.map(func(stroke: MusicalStroke) -> bool: return stroke.muted)


## Un toque en Deformar, sobre el punto `i` de ese trazo.
func _tap_stroke(stroke: MusicalStroke, i := 5) -> void:
	_key(KEY_SPACE, true)
	_tap(stroke.points[i])
	_key(KEY_SPACE, false)


func _touch(pos: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.position = pos
	event.pressed = pressed
	root.push_input(event, true)


## Qué es un toque y qué no, con cada manera de llegar a Deformar.
func _check_mute_touch() -> void:
	await _start_blank()
	_hold(1)
	_line(Vector2(200, 300), Vector2(700, 300), 0.6)
	await _seconds(0.1)
	var stroke: MusicalStroke = _painting().strokes[0]
	var layer: FakeAudioBridge.Layer = _audio.layers[0]
	var at := stroke.points[20]
	await _click(_ui("ModeButton"))
	_button(at, true)
	await _frames(3) # Mientras tanto empuja un poco
	_button(at, false)
	await _frames(2)
	_check(stroke.muted and layer.muted and _audio.layers.size() == 1 and _painting().history.size() == 2, "Un toque corto en Deformar apaga el trazo, que conserva su capa")
	var kinds: Array = _canvas.tape.takes.filter(func(take: Tape.Take) -> bool: return not take.is_setting()).map(func(take: Tape.Take) -> int: return take.kind)
	_check(kinds == [Tape.Kind.STROKE, Tape.Kind.MUTE], "  y en la cinta queda el toque, no un empujon %s" % [kinds])
	_tap(at + Vector2(3, 2))
	_check(not stroke.muted and not layer.muted, "Otro lo enciende")
	_touch(at, true)
	_touch(at, false)
	_check(stroke.muted, "Con el dedo, igual")
	_tap(at)

	var depth := _painting().history.size()
	_button(at, true)
	await _seconds(0.32)
	_button(at, false)
	_check(not stroke.muted, "Mantenerlo apoyado no es un toque")
	_button(at, true)
	_motion(at + Vector2(14, 0), 0.6)
	_motion(at, 0.6)
	_button(at, false)
	_check(not stroke.muted, "  ni moverlo, aunque vuelva al mismo sitio")
	var takes: int = _canvas.tape.count_ink()
	_tap(Vector2(900, 550))
	_check(_painting().history.size() == depth and _canvas.tape.count_ink() == takes, "Un toque donde no hay nada no deja rastro")
	_button(at, true)
	_canvas.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_button(at, false)
	_check(not stroke.muted, "Perder el foco a medias tampoco es un toque")
	await _click(_ui("ModeButton"))
	_tap(at)
	_check(not stroke.muted and _painting().strokes.size() == 1, "En Pintar, un toque no apaga nada")

	_key(KEY_SPACE, true)
	_button(at, true)
	_key(KEY_SPACE, false) # Se suelta antes que el lápiz
	_button(at, false)
	_check(stroke.muted and _painting().strokes.size() == 1, "Con Espacio, aunque se suelte antes de levantar el lapiz")
	_button(at, true, MOUSE_BUTTON_RIGHT)
	_button(at, false, MOUSE_BUTTON_RIGHT)
	_check(not stroke.muted, "Un clic del boton derecho o lateral, sin apoyar la punta")
	_button(at, true, MOUSE_BUTTON_RIGHT)
	_motion(at, 0.6, MOUSE_BUTTON_MASK_RIGHT)
	_motion(at, 0.0, MOUSE_BUTTON_MASK_RIGHT)
	_check(stroke.muted, "Con el lateral apretado, la punta da un toque")
	_button(at, false, MOUSE_BUTTON_RIGHT)
	_check(stroke.muted, "  y al soltar el boton no cuenta otra vez")
	_button(at, true, MOUSE_BUTTON_RIGHT)
	_motion(at, 0.6, MOUSE_BUTTON_MASK_RIGHT)
	_button(at, false, MOUSE_BUTTON_RIGHT)
	_check(not stroke.muted, "  tampoco si se suelta con la punta apoyada: es un solo toque")
	_button(at, true, MOUSE_BUTTON_RIGHT)
	await _seconds(0.32)
	_button(at, false, MOUSE_BUTTON_RIGHT)
	_check(not stroke.muted, "Mantener el boton no apaga")
	_button(at, true, MOUSE_BUTTON_RIGHT)
	_motion(at + Vector2(0, 12), 0.0, MOUSE_BUTTON_MASK_RIGHT)
	_button(at + Vector2(0, 12), false, MOUSE_BUTTON_RIGHT)
	_check(not stroke.muted, "  ni arrastrarlo")
	_button(Vector2(200, 480), true)
	_motion(Vector2(300, 480), 0.6)
	_button(at, true, MOUSE_BUTTON_RIGHT)
	_button(at, false, MOUSE_BUTTON_RIGHT)
	_button(at, false)
	_check(_muted() == [false, false], "  ni darle mientras se pinta")
	_motion(at, 0.0, 0, true)
	_key(KEY_SPACE, true)
	_button(at, true)
	_button(at, false)
	_key(KEY_SPACE, false)
	_motion(at, 0.0, 0, false)
	_check(true not in _muted(), "Con el lapiz del reves se borra, no se apaga")

	# Cuál se toca.
	await _start_blank()
	_canvas._nibs.fill(Brushes.Nib.FINE)
	_hold(3)
	_line(Vector2(200, 200), Vector2(600, 200), 0.1)
	_canvas._nibs.fill(Brushes.Nib.NORMAL)
	_hold(0)
	_line(Vector2(400, 60), Vector2(400, 400), 0.95)
	var thin: MusicalStroke = _painting().strokes[0]
	_check(_painting().stroke_at(Vector2(250, 208)) == thin and _painting().stroke_at(Vector2(250, 222)) == null, "A un trazo de un hilo se le acierta desde al lado")
	_check(_painting().stroke_at(Vector2(400, 200)) == _painting().strokes[1], "Donde se cruzan dos, el de encima")
	_canvas._fold = 4
	_hold(1)
	_line(Vector2(700, 500), Vector2(1000, 520), 0.6)
	_canvas._fold = 1
	var many: MusicalStroke = _painting().strokes[2]
	_check(range(4).all(func(k: int) -> bool: return _painting().stroke_at(many.copies[k] * many.points[10]) == many), "Desde cualquiera de sus copias")
	await _click(_ui("EraseButton"))
	_line(Vector2(300, 190), Vector2(300, 215), 0.3, 5)
	await _click(_ui("EraseButton"))
	_check(thin.gone.has(1) and _painting().stroke_at(Vector2(300, 200)) == null, "  y no en lo borrado")


## Un grupo se apaga entero, y uno nuevo encima no hereda el silencio.
func _check_mute_groups() -> void:
	await _start_blank()
	_hold(1)
	_line(Vector2(300, 300), Vector2(600, 300), 0.6)
	_line(Vector2(320, 340), Vector2(620, 340), 0.6)
	_line(Vector2(340, 380), Vector2(640, 380), 0.6)
	_hold(3)
	_line(Vector2(300, 560), Vector2(600, 560), 0.6)
	await _seconds(0.6)
	var layer: AudioLayer = _painting().pool.by_id(_painting().strokes[0].layer_id)
	var heard: FakeAudioBridge.Layer = _audio.layers[layer.id]
	var asked := _asked_of_engine()
	_check(layer.strokes.size() == 3, "Tres trazos en una capa")
	_audio.orders.clear()
	_tap_stroke(_painting().strokes[1])
	_check(_muted() == [true, true, true, false] and heard.muted and not _audio.layers[_painting().strokes[3].layer_id].muted, "Tocar uno los apaga a los tres, y a nadie mas")
	_check(_audio.orders == [[&"mute", layer.id, true]], "  con una sola orden %s" % [_audio.orders])
	await _seconds(0.6)
	_check(_painting().strokes[0]._lit == 0.0 and _painting().strokes[0]._shown.x < 0.01 and _painting().strokes[3]._lit == 1.0, "  y se quedan sin actividad")
	_audio.orders.clear()
	_tap_stroke(_painting().strokes[2])
	_check(_audio.orders == [[&"mute", layer.id, false]] and _asked_of_engine() == asked, "Encenderlos es otra, y el motor queda como estaba")

	# Un trazo nuevo encima, con el lápiz aún apoyado.
	_tap_stroke(_painting().strokes[0])
	_audio.orders.clear()
	_hold(1)
	_button(Vector2(420, 360), true)
	_check(_painting().drawing.layer_id == layer.id and _audio.layers.size() == 2 and not heard.muted, "Un trazo nuevo se une al grupo apagado sin abrir otra capa, y suena desde que se apoya")
	var names := _audio.orders.map(func(order: Array) -> StringName: return order[0])
	_check(names == [&"shape", &"mute", &"touch"], "  primero su forma, despues se enciende y despues el toque %s" % [names])
	_check(is_equal_approx(heard.density, layer.gesture.density) and not heard.held and is_equal_approx(heard.pan, _painting().drawing.pan), "  solo cuenta el: densidad, paneo y nada de nota pedal")
	for x in range(430, 1000, 10):
		_motion(Vector2(x, 360), 0.6)
	_button(Vector2(1000, 360), false)
	await _seconds(0.8)
	var newest: MusicalStroke = _painting().strokes[-1]
	_check(_muted() == [true, true, true, false, false] and absf(heard.pan - newest.pan) < 0.01, "  y al terminarlo los demas siguen apagados")
	_tap_stroke(_painting().strokes[0])
	_check(_muted() == [false, false, false, false, false] and not heard.muted and heard.density > layer.gesture.density, "Tocar uno apagado los enciende todos")
	_tap_stroke(newest, 60)
	_check(_muted() == [true, true, true, false, true] and heard.muted, "  y uno encendido los apaga todos")
	_canvas.undo()
	_canvas.undo()
	_check(_muted() == [true, true, true, false, false] and not heard.muted, "Deshacer vuelve a dejar encendido solo el nuevo")

	# Quitar lo único encendido.
	await _click(_ui("EraseButton"))
	_line(Vector2(700, 360), Vector2(1020, 360), 0.99, 30)
	_check(newest.gone.has(1) and heard.mask == newest.mask() and heard.mask != AudioLayer.WHOLE and not heard.muted, "Con un tramo borrado, la mascara es la del encendido")
	_line(Vector2(400, 360), Vector2(720, 360), 0.99, 30)
	await _click(_ui("EraseButton"))
	_check(newest not in _painting().strokes, "Borrado entero")
	if _painting().strokes.size() == 4:
		_check(heard.muted and _audio.layers.has(layer.id), "  la capa vuelve a callar")
	_canvas.undo()
	_check(newest in _painting().strokes and not heard.muted, "  y Deshacer la despierta")
	_canvas.undo()
	_canvas.undo()
	_check(_painting().strokes.size() == 4 and heard.muted, "Deshacer el nuevo la apaga")
	_button(Vector2(420, 360), true)
	_check(not heard.muted, "Un roce la despierta mientras dura")
	_button(Vector2(424, 360), false)
	_check(heard.muted and _painting().strokes.size() == 4, "  y al descartarse vuelve a callar")

	# Lo borrado, borrado se queda.
	await _click(_ui("EraseButton"))
	for x: float in [330.0, 400.0]:
		_line(Vector2(x, 280), Vector2(x, 400), 0.8, 20)
	await _click(_ui("EraseButton"))
	var left := layer.mask()
	_check(left != AudioLayer.WHOLE and heard.mask == left and heard.muted, "La goma recorta igual los apagados, sin despertarlos")
	_tap_stroke(_painting().strokes[0], 25)
	_check(heard.mask == left and not heard.muted and layer.mask() == left, "  y al encenderlos sigue borrado")

	# Una nota pedal.
	await _start_blank()
	_hold(1)
	_line(Vector2(100, 560), Vector2(900, 560), 0.6)
	heard = _audio.layers.values()[0]
	var was_held := heard.held
	_line(Vector2(110, 540), Vector2(200, 530), 0.6)
	_check(was_held and not heard.held, "Una pedal, y un detalle que la pone en marcha")
	_tap_stroke(_painting().strokes[0], 70)
	_line(Vector2(100, 500), Vector2(900, 500), 0.6)
	_check(_muted() == [true, true, false] and heard.held, "Con el detalle apagado, otra larga encima vuelve a ser una pedal")

	# «Guardar» necesita algo encendido.
	_check(_canvas._can_save(), "Con algo encendido se puede guardar")
	_tap_stroke(_painting().strokes[2], 70)
	await _frames(2)
	_check(not _canvas._can_save(), "  y con todo apagado, no")


## Con las doce capas ocupadas y apagadas.
func _check_mute_full() -> void:
	await _start_blank()
	var spots := {} # Papel -> sus capas
	for role: int in [0, 1, 3, 2, 4]:
		_hold(role)
		for x: float in [80.0, 500.0, 920.0]:
			_line(Vector2(x, 60 + 110 * role), Vector2(x + 80, 70 + 110 * role), 0.6, 10)
	_check(_audio.layers.size() == 12, "Doce capas")
	for layer: AudioLayer in _painting().pool.layers.duplicate():
		_tap_stroke(layer.strokes[0], 4)
	_check(false not in _muted() and _audio.layers.values().all(func(layer: FakeAudioBridge.Layer) -> bool: return layer.muted), "  todas apagadas: siguen contando para las doce")
	var strokes := _painting().strokes.size()
	for role in 5:
		_hold(role)
		_button(Vector2(290, 90 + 110 * role), true) # Lejos de las de su papel: pediría otra capa, y no la hay
		var drawing := _painting().drawing
		_check(drawing != null and drawing.layer_id >= 0 and not drawing.muted and not _audio.layers[drawing.layer_id].muted and _audio.layers[drawing.layer_id].pattern == role,
				"Uno nuevo del papel %d entra en una de las suyas y suena" % role)
		_motion(Vector2(330, 95 + 110 * role), 0.6)
		_motion(Vector2(370, 95 + 110 * role), 0.6)
		_button(Vector2(370, 95 + 110 * role), false)
	_check(_audio.layers.size() == 12 and _painting().strokes.size() == strokes + 5 and _muted().slice(strokes) == [false, false, false, false, false]
			and false not in _muted().slice(0, strokes), "  sin pasar de doce, y los de antes siguen apagados")
	var takes: int = _canvas.tape.takes.size()
	_canvas._toolbar.modulate = Color.WHITE
	_hold_bow()
	_line(Vector2(300, 300), Vector2(500, 300), 0.6)
	_check(_audio.layers.size() == 12 and _painting().strokes.size() == strokes + 5 and _canvas.tape.takes.size() == takes and _ui("CountLabel").modulate != Color.WHITE,
			"Un arco, que necesita su propia capa, no entra, y lo dice el contador")
	_hold_loop()


## Deshacer, Rehacer, la goma y la papelera.
func _check_mute_history() -> void:
	await _start_blank()
	_hold(1)
	_line(Vector2(300, 300), Vector2(600, 300), 0.6)
	_line(Vector2(320, 340), Vector2(620, 340), 0.6)
	_hold(3)
	_line(Vector2(300, 520), Vector2(600, 520), 0.6)
	_tap_stroke(_painting().strokes[0])
	_check(_painting().undone.is_empty(), "Apagar entra en el historial")
	_hold(1)
	_line(Vector2(340, 380), Vector2(640, 380), 0.6)
	_tap_stroke(_painting().strokes[2])
	_canvas.wipe()
	await _down_and_up("Con trazos apagados")
	_audio.orders.clear()
	_canvas.undo()
	var adds := _audio.orders.filter(func(order: Array) -> bool: return order[0] == &"add")
	_check(adds.size() == 2 and adds.any(func(order: Array) -> bool: return order[1] == _painting().strokes[2].layer_id and order[2]), "Lo que vuelve apagado nace apagado %s" % [_audio.orders])
	_check(_muted() == [true, true, true, false], "  y la papelera devuelve cada uno como estaba")
	_canvas.undo()
	_canvas.undo() # Sin el nuevo
	await _click(_ui("EraseButton"))
	_line(Vector2(280, 300), Vector2(620, 300), 0.99, 30)
	await _click(_ui("EraseButton"))
	_audio.orders.clear()
	_canvas.undo()
	_check(_muted() == [true, true, false] and _audio.orders.filter(func(order: Array) -> bool: return order[0] in [&"touch", &"mute"]).is_empty(),
			"Recuperar uno apagado en su capa apagada no la despierta %s" % [_audio.orders])
	_canvas.undo()
	_check(_muted() == [false, false, false], "Deshacer un toque enciende el grupo")
	_line(Vector2(700, 100), Vector2(900, 100), 0.6)
	_check(_painting().undone.is_empty(), "  y pintar algo nuevo suelta lo deshecho")


## Los arcos, de uno en uno.
func _check_mute_bows() -> void:
	await _start_blank()
	_hold_bow()
	for y: float in [200.0, 300.0, 400.0]:
		_audio.beat = 0.0
		await _rub(Vector2(200, y), Vector2(700, y), 0.7, 0.5)
	var painting := _painting()
	var slot: int = painting.strokes[1].bow_slot
	_audio.orders.clear()
	_tap_stroke(painting.strokes[1])
	_check(_muted() == [false, true, false] and _audio.orders == [[&"bow", slot, true]] and _audio.bows.size() == 3, "Un arco se apaga solo, y conserva su sitio %s" % [_audio.orders])
	await _play_on(8.4)
	await _frames(12)
	_check(_lit_bows() == [true, false, true], "En su vuelta se recorren los otros dos %s" % [_lit_bows()])
	_tap_stroke(painting.strokes[1])
	await _dwell(0.2)
	_check(_audio.bows[slot][6] == false and _lit_bows() == [true, true, true], "Encendido a mitad, se le ve entrar %s" % [_lit_bows()])
	for stroke in painting.strokes:
		_tap_stroke(stroke)
	_check(_audio.bows.values().all(func(bow: Array) -> bool: return bow[6]) and _audio.layers.size() == 1 and not _canvas._can_save(), "Los tres apagados, su capa sigue")
	_audio.beat += 0.5
	_line(Vector2(200, 500), Vector2(700, 500), 0.7)
	_check(_muted() == [true, true, true, false] and _audio.bows.size() == 4, "Uno nuevo suena")
	_canvas.undo()
	_canvas.wipe()
	_canvas.undo()
	_check(_audio.bows.size() == 3 and _audio.bows.values().all(func(bow: Array) -> bool: return bow[6]), "La papelera, deshecha, los devuelve apagados")
	_canvas.redo()
	await _down_and_up("Con arcos")
	_hold_loop()


## Apagar lo pintado a mano en una pieza con tramos la devuelve a ellos.
func _check_mute_cues() -> void:
	await _start_blank()
	_canvas._cued = PackedInt32Array([2])
	_hold(2)
	_line(Vector2(300, 200), Vector2(600, 210), 0.6)
	var painting := _painting()
	_check(painting.strokes[0].is_free and Array(_audio.freed) == [2], "Un trazo libre suelta al arpa de sus tramos")
	_tap_stroke(painting.strokes[0])
	_check(_audio.freed.is_empty(), "  apagado, vuelve a ellos")
	_tap_stroke(painting.strokes[0])
	_check(Array(_audio.freed) == [2], "  y encendido, los deja otra vez")
	_canvas._cued = PackedInt32Array()


## La cinta, el archivo y las medidas de antes.
func _check_mute_works() -> void:
	await _start_blank()
	_keeper().folder = _works()
	_keeper().turn_over()
	_audio.beat = 0.0
	await _frames(2)
	var capture := func() -> int:
			var work: WorkFile = Work.capture(_painting(), _canvas.tape, _audio, _canvas._biomes, _canvas._scene, _balance().levels)
			work.to_bytes()
			return work.head.format
	_hold(1)
	_line(Vector2(300, 300), Vector2(600, 300), 0.6)
	_check(capture.call() == WorkFile.PLAIN, "Sin nada apagado, formato 2")
	_hold_bow()
	_audio.beat = 2.0
	await _rub(Vector2(200, 500), Vector2(500, 500), 0.7, 0.4)
	_hold_loop()
	_check(capture.call() == WorkFile.BOWED, "  con un arco, 3")
	_audio.beat += 1.0
	await _frames(1)
	_tap_stroke(_painting().strokes[0])
	_audio.beat += 1.0
	await _frames(1)
	_tap_stroke(_painting().strokes[1])
	_audio.beat += 1.0
	await _frames(1)
	_line(Vector2(320, 340), Vector2(620, 350), 0.6)
	await _frames(2)
	_check(_muted() == [true, true, false], "Un bucle y un arco apagados, y otro bucle encima del primero")
	var made := _final_look()
	var asked := _asked_of_engine()
	_keeper().flush(true)
	var path := _works().path_join(_files()[0])
	var file := WorkFile.read(path) as WorkFile
	_check(file.head.format == 4 and file.state.strokes.map(func(data: Dictionary) -> bool: return data.has("muted")) == [true, true, false], "Se guarda en formato 4, con la marca solo en los apagados")
	var older := FileAccess.get_file_as_bytes(path)
	_check(older.size() > 0 and WorkFile.MUTED == 4, "  que una version anterior sabe que no sabe leer")
	_canvas.wipe()
	_audio.orders.clear()
	_check(_canvas.open_work(path) and _same_look(made, _final_look()) and _asked_of_engine() == asked, "Se abre igual, tambien para el motor")
	_check(_painting().strokes[0]._lit == 0.0 and _painting().strokes[2]._lit == 1.0, "  y ya se ve asi, sin transicion")
	var replayed: Array = _replay(_canvas.tape.reel({0: 64.0}))[-1]
	replayed[1] = 0
	_check(_same_look(made, replayed), "Volver a verla los apaga en su momento, y acaba igual")
	_check(_go_back(_canvas.tape.reel({0: 64.0})), "  tambien hacia atras")

	# Encendido y borrado, solo queda en la cinta; deshecho, ni ahi.
	await _start_blank()
	_keeper().turn_over()
	_hold(1)
	_line(Vector2(300, 300), Vector2(600, 300), 0.6)
	_tap_stroke(_painting().strokes[0])
	_tap_stroke(_painting().strokes[0])
	_check(_muted() == [false] and capture.call() == 4, "Encendido otra vez, la cinta aun lo lleva: formato 4")
	_canvas.undo()
	_canvas.undo()
	_check(capture.call() == 2, "  y deshecho, en el 2")
	_keeper().folder = ""
	_remove_works()
	await _start_blank()


## Recorre la repetición a saltos, hacia delante y hacia atrás: en cada sitio, lo mismo que la primera vez.
func _go_back(reel: Reel, muted := [true, true, false]) -> bool:
	var stage := SubViewport.new()
	stage.size = SIZE
	stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var painting: Painting = load("res://scenes/painting.tscn").instantiate()
	painting.pace = MusicalStroke.Pace.STEPS
	painting.audio = ReplayAudio.new()
	stage.add_child(painting.audio)
	root.add_child(stage)
	stage.add_child(painting)
	painting.home = _brasas()
	reel.open(painting)
	var last: float = reel.takes[-1].end + 0.5
	var seen := {}
	for i in 13:
		reel.go_to(painting, last * i / 12.0)
		seen[i] = painting.strokes.map(func(stroke: MusicalStroke) -> bool: return stroke.muted)
	var same: bool = seen[12] == muted
	for i: int in [7, 10, 3, 12, 0, 9, 8, 5, 12, 11]:
		reel.go_to(painting, last * i / 12.0)
		same = same and seen[i] == painting.strokes.map(func(stroke: MusicalStroke) -> bool: return stroke.muted)
	stage.free()
	return same


## Con ventana: un fantasma tenue, pero que se encuentra, y que no sigue a la música.
func _check_mute_look() -> void:
	await _start_blank()
	_canvas._playing = false
	_audio.playing = false
	for paper: int in [Papers.HILLS, Papers.SHEET, Papers.REEF, Papers.STARS]:
		var night: bool = Papers.at(paper).night
		_canvas._change_paper(paper, 0, Vector2.ZERO)
		await _seconds(2.4)
		var empty := _screen()
		for role in 5:
			_hold(role)
			_line(Vector2(120, 70 + 84 * role), Vector2(520, 80 + 84 * role), 0.8)
			_line(Vector2(640, 70 + 84 * role), Vector2(1040, 80 + 84 * role), 0.8)
		_hold_bow()
		_line(Vector2(120, 490), Vector2(520, 500), 0.8)
		_line(Vector2(640, 490), Vector2(1040, 500), 0.8)
		_hold_loop()
		await _seconds(2.6)
		var lit := _screen()
		for i in range(1, 12, 2): # Los de la derecha
			if not _painting().strokes[i].muted:
				_tap_stroke(_painting().strokes[i], 20)
		await _seconds(1.0)
		await _shot("apagar_%s_%d" % ["noche" if night else "papel", paper])
		var ghosts := _screen()
		var shares := []
		for row in 6:
			var area := Rect2i(660, 40 + 84 * row, 360, 70)
			shares.append(_change(empty, ghosts, area) / maxf(_change(empty, lit, area), 1e-5))
		_check(shares.min() > 0.04 and shares.max() < 0.55, "Fondo %d: apagados se ven tenues, sin desaparecer %s" % [paper, shares.map(func(share: float) -> String: return "%.2f" % share)])
		_canvas.clear()
		await _seconds(0.4)
	_canvas._playing = true
	_audio.playing = true
	_canvas._change_paper(_brasas().paper, 0, Vector2.ZERO)
	await _start_blank()
