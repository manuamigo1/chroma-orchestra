extends SceneTree
## Comprobación automática y silenciosa del lienzo: simula los gestos del usuario.
## godot --headless --path godot --script res://tests/main_canvas_check.gd
## Sin --headless compila además el shader y compara su deformación con la de la CPU.
## Con `-- --shots=<carpeta>` guarda capturas; con `-- --only=trazos`, `-- --only=capas`,
## `-- --only=remolinos`, `-- --only=escenas`, `-- --only=biomas`, `-- --only=gestos`,
## `-- --only=goma`, `-- --only=fondos` o `-- --only=arranque` pasa solo ese grupo, y se pueden lanzar a la vez.

const FakeAudioBridge := preload("res://tests/fake_audio_bridge.gd")
const ForceField := preload("res://scripts/force_field.gd")
const AudioLayer := preload("res://scripts/audio_layer.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const RoleSound := preload("res://scripts/role_sound.gd")
const VortexField := preload("res://scripts/vortex_field.gd")
const Palette := preload("res://scripts/stroke_palette.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const StrokeGesture := preload("res://scripts/stroke_gesture.gd")
const Toolbar := preload("res://ui/toolbar.gd")
const Welcome := preload("res://ui/welcome.gd")
const SceneCard := preload("res://ui/scene_card.gd")
const IconButton := preload("res://ui/icon_button.gd")
const CanvasBackground := preload("res://scripts/canvas_background.gd")

const SIZE := Vector2i(1152, 648)

var _failures := 0
var _canvas: Node2D
var _audio: FakeAudioBridge
var _shots := ""
var _only := ""


func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--shots="):
			_shots = argument.trim_prefix("--shots=")
		elif argument.begins_with("--only="):
			_only = argument.trim_prefix("--only=")
	if _only not in ["", "trazos", "capas", "remolinos", "escenas", "biomas", "gestos", "goma", "fondos", "arranque"]:
		push_error("Grupo desconocido: " + _only)
		quit(1)
		return
	root.size = SIZE
	if DisplayServer.get_name() == "headless": # Su ventana es siempre de 64 x 64
		root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
		root.content_scale_size = SIZE

	await _open_app(_make_scenes_folder(), false)
	_remove_scenes_folder()

	if _only in ["", "trazos"]:
		await _check_touch()
		await _check_drawing()
		await _check_sound_on_release()
		await _check_twelve()
		await _check_deformation()
		await _check_temporary_deform()
		await _check_toolbar()
		await _check_instruments()
	if _only in ["", "capas"]:
		await _check_shared_layers()
		await _check_group_sound()
		await _check_many_strokes()
	if _only in ["", "remolinos"]:
		await _check_vortices()
		await _check_vortex_editing()
	if _only in ["", "escenas"]:
		_check_library()
		await _check_scene_change()
		await _check_jump()
		await _check_scene_strip()
	if _only in ["", "biomas"]:
		await _check_biomes()
		_check_shuffle()
		_check_welcome_layout()
		await _check_welcome()
	if _only in ["", "gestos"]:
		_check_gesture_shapes()
		await _check_anchor()
	if _only in ["", "goma"]:
		await _check_eraser()
		await _check_pen_eraser()
	if _only in ["", "fondos"]:
		await _check_backgrounds()
		await _check_activity()
	if _only in ["", "arranque"]:
		await _check_silence()
		await _check_hints()
	_check(_audio.errors == 0, "Ninguna orden invalida al puente (%d)" % _audio.errors)
	if DisplayServer.get_name() != "headless":
		await _check_gpu_matches_cpu()
		await _check_gpu_twist()
	DirAccess.remove_absolute(_memory())
	print("TODO CORRECTO" if _failures == 0 else "HAY FALLOS")
	quit(0 if _failures == 0 else 1)


func _check_touch() -> void:
	_check(_audio.playing, "El motor arranca ya en marcha")
	_button(Vector2(300, 300), true)
	_check(_audio.added == 1 and _audio.layers.has(0), "Suena nada mas apoyar, en el mismo evento")
	_check(absf(_audio.layers[0].pan - (600.0 / 1152 - 1.0)) < 0.01, "Paneo inicial segun la X")
	_motion(Vector2(312, 300), 0.5)
	_button(Vector2(312, 300), false)
	_check(_audio.layers.is_empty() and _audio.removed == 1 and _canvas._strokes.is_empty(),
			"Un roce de 12 px se descarta y se calla")
	_line(Vector2(300, 300), Vector2(330, 300), 0.5, 6)
	_check(_canvas._strokes.size() == 1, "Un trazo de 30 px si cuenta")
	_canvas.clear()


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

	var stroke: MusicalStroke = _canvas._strokes[0]
	var worst := 0.0
	var sharpest := 0.0
	var mean := 0.0
	for i in range(1, stroke.points.size()):
		var segment := stroke.points[i] - stroke.points[i - 1]
		worst = maxf(worst, absf(segment.length() - stroke.SPACING))
		mean += stroke.points[i].x / (stroke.points.size() - 1)
		if i > 1:
			sharpest = maxf(sharpest, absf((stroke.points[i - 1] - stroke.points[i - 2]).angle_to(segment)))
	_check(worst < 0.01 and sharpest < deg_to_rad(20), "Curva suave con puntos cada 8 px")
	var thickest: float = Array(stroke.pressures).max()
	_check(stroke.pressures[3] < 0.35 and thickest > 0.8, "La presion del lapiz llega al trazo")
	await _seconds(2.5)
	_check(absf(_audio.layers[0].pan - (2.0 * mean / SIZE.x - 1.0)) < 0.02, "Al soltar, paneo en la X media")
	_check(absf(_audio.layers[0].expression - MusicalStroke.REST_EXPRESSION) < 0.01, "Al soltar, expresion de reposo")
	_canvas.clear()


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
		await _click(_ui("Swatches").get_child(i % 5))
		var x := 110.0 + 320.0 * (i % 3)
		_line(Vector2(x, 90 + 120 * (i / 3)), Vector2(x + 260, 130 + 120 * (i / 3)), 0.3 + 0.05 * i)
	var patterns := _audio.layers.values().map(func(l: FakeAudioBridge.Layer) -> int: return l.pattern)
	_check(_audio.layers.size() == 12 and patterns.slice(0, 6) == [0, 1, 2, 3, 4, 0],
			"En pausa se pintan 12 trazos separados, cada uno con su capa")
	_line(Vector2(800, 550), Vector2(1100, 550), 0.6)
	_check(_audio.layers.size() == 12 and _canvas._strokes.size() == 13, "El trazo 13 se une a una capa")
	_check(_ui("CountLabel").text == "13 trazos" and "12 de 12" in _hint_text("CountLabel"),
			"Contador de trazos, con los grupos en su aviso")
	await _click(_ui("PlayButton"))
	_check(_audio.playing, "Reanudar")
	_audio.beat = 4.0
	await _shot("1_doce_trazos")

	_key(KEY_Z, true, true)
	_check(_audio.layers.size() == 12 and _canvas._strokes.size() == 12, "Ctrl+Z quita el 13 sin tocar las capas")
	_key(KEY_Z, true, true)
	_check(_audio.layers.size() == 11 and not _audio.layers.has(11), "  y el 12 con la suya")
	_canvas._discard(_canvas._strokes.pop_at(4))
	_line(Vector2(800, 550), Vector2(1100, 550), 0.6)
	_check(_canvas._strokes[-1].layer_id == 4, "Se reutiliza la primera capa libre")
	_canvas.clear()
	await _seconds(0.3)


func _check_deformation() -> void:
	# Un trazo arriba y otro abajo: solo debe responder el cercano.
	await _click(_ui("Swatches").get_child(3))
	_line(Vector2(200, 180), Vector2(950, 180), 0.6)
	await _click(_ui("Swatches").get_child(1))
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
	var strong: float = _canvas._manual_field.strength
	_motion(Vector2(560, 101), 0.15)
	await _seconds(0.4)
	_check(_canvas._manual_field.strength < 0.6 * strong, "Aflojar el lapiz reduce la deformacion (%.2f a %.2f)"
			% [strong, _canvas._manual_field.strength])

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
	_check(_canvas.is_deforming() and _ui("ModeButton").text == "Deformar", "Mantener Espacio deforma")
	_line(Vector2(300, 300), Vector2(400, 300), 0.6)
	_key(KEY_SPACE, false)
	_check(not _canvas.is_deforming() and _canvas._strokes.size() == 1, "  y al soltarlo vuelve a Pintar")

	# Cambio a mitad de trazo, sin levantar el lápiz.
	_button(Vector2(200, 400), true)
	for x in range(200, 400, 10):
		_motion(Vector2(x, 400), 0.6)
	_key(KEY_SPACE, true)
	_check(_canvas._strokes.size() == 2, "Espacio a mitad de trazo lo termina")
	_motion(Vector2(405, 400), 0.6)
	await _seconds(0.5)
	_check(_canvas._manual_field.strength > 0.5, "  y el mismo contacto ya deforma")
	_key(KEY_SPACE, false)
	_motion(Vector2(500, 400), 0.6)
	_button(Vector2(500, 400), false)
	_check(_canvas._strokes.size() == 2, "  sin dejar restos al volver")
	await _seconds(0.5)

	# Botón lateral del lápiz: con la punta como clic izquierdo o solo como derecho.
	_button(Vector2(300, 300), true, MOUSE_BUTTON_RIGHT)
	_check(_canvas.is_deforming(), "Boton derecho mantenido deforma")
	_motion(Vector2(301, 300), 0.0, MOUSE_BUTTON_MASK_RIGHT)
	_check(not _canvas._stylus.current.is_down, "  sin apoyar la punta no hace nada")
	_motion(Vector2(303, 300), 0.6, MOUSE_BUTTON_MASK_RIGHT)
	_motion(Vector2(305, 300), 0.6, MOUSE_BUTTON_MASK_RIGHT)
	await _seconds(0.3)
	_check(_canvas._stylus.current.is_down and _canvas._manual_field.strength > 0.5, "  la punta sola con ese boton tambien deforma")
	_button(Vector2(305, 300), false, MOUSE_BUTTON_RIGHT)
	_check(not _canvas.is_deforming() and not _canvas._stylus.current.is_down and _canvas._strokes.size() == 2,
			"  y al soltarlo vuelve a Pintar")
	await _seconds(0.5)


func _check_vortices() -> void:
	_canvas.clear()
	await _click(_ui("Swatches").get_child(3))
	_line(Vector2(200, 180), Vector2(950, 180), 0.6)
	await _click(_ui("Swatches").get_child(1))
	_line(Vector2(200, 480), Vector2(950, 480), 0.6)
	await _seconds(2.5)
	var near: FakeAudioBridge.Layer = _audio.layers[0]
	var far: FakeAudioBridge.Layer = _audio.layers[1]

	_audio.beat = 6.0 # Mitad del ciclo de 4 beats: el momento más apretado
	await _click(_ui("VortexButton"))
	_check(_ui("ModeButton").text == "Remolino" and _ui("CountLabel").text == "0/11", "Modo Remolino")
	_tap(Vector2(560, 180))
	await _frames(1)
	_check(_opening(near) < 0.35, "Un remolino nace sin salto")
	await _seconds(0.8)
	_check(_audio.layers.size() == 2 and _canvas._vortices.count() == 1, "Tocar un hueco crea un remolino, no un trazo")
	_check(_opening(near) > 0.7 and near.reverb > MusicalStroke.REST_REVERB + 0.25
			and near.tremolo > 0.5 and near.wobble > 0.3,
			"Solo, abre filtro (%.2f) y reverb (%.2f) y trae tremolo (%.2f) y wobble (%.2f)"
			% [near.cutoff, near.reverb, near.tremolo, near.wobble])
	_check(_opening(far) < 0.02 and far.tremolo == 0.0, "El trazo lejano no cambia")
	await _shot("3_remolino_apretado")

	var tight := _opening(near)
	_audio.beat = 8.0
	await _seconds(0.5)
	_check(_opening(near) < tight - 0.5, "Al compas del reloj se afloja (%.2f a %.2f del recorrido)" % [tight, _opening(near)])
	var vortex: VortexField = _canvas._vortices.fields[0]
	var still := vortex.twist
	await _seconds(0.2)
	_check(absf(vortex.twist - still) < 0.001, "Con el reloj parado, el remolino se queda quieto")
	await _shot("4_remolino_flojo")

	# Mover: ahora le toca al otro trazo.
	_audio.beat = 6.0
	_line(Vector2(565, 185), Vector2(565, 485), 0.6)
	await _seconds(0.5)
	_check(vortex.position.distance_to(Vector2(560, 480)) < 0.1 and _canvas._vortices.count() == 1, "Arrastrar el nucleo lo mueve")
	_check(far.tremolo > 0.5 and near.tremolo == 0.0, "  y modula al trazo que tiene ahora cerca")

	# Pintar encima: la tinta sigue al lápiz y el remolino entra al soltar.
	await _click(_ui("Swatches").get_child(0))
	_check(_ui("ModeButton").text == "Pintar", "Elegir un color vuelve a Pintar")
	_button(Vector2(400, 440), true)
	for x in range(400, 720, 10):
		_motion(Vector2(x, 440), 0.6)
	await _seconds(0.2)
	_check(_canvas._drawing.vortex_influence == 0.0 and _audio.layers[2].tremolo == 0.0, "Mientras se pinta, el remolino no actua")
	_button(Vector2(720, 440), false)
	await _frames(2)
	_check(_audio.layers[2].tremolo < 0.2, "  al soltar entra poco a poco")
	await _seconds(2.0)
	_check(_audio.layers[2].tremolo > 0.4, "  hasta su efecto completo (%.2f)" % _audio.layers[2].tremolo)
	_canvas.clear()
	await _seconds(1.5)
	_check(_canvas._vortices.fields.is_empty() and _canvas._vortices.get_child_count() == 0, "Limpiar quita tambien los remolinos")


func _check_vortex_editing() -> void:
	_line(Vector2(200, 180), Vector2(950, 180), 0.6)
	await _click(_ui("VortexButton"))
	_line(Vector2(300, 180), Vector2(300, 280), 0.6)
	_line(Vector2(700, 200), Vector2(700, 600), 0.6)
	var small: VortexField = _canvas._vortices.fields[0]
	var large: VortexField = _canvas._vortices.fields[1]
	_check(is_equal_approx(small.target_radius, 100.0) and large.target_radius == VortexField.MAX_RADIUS,
			"Arrastrar al crear decide el tamano, con tope")
	_check(small.cycle_beats() == 2.0 and large.cycle_beats() == 8.0, "  y el tamano, el ritmo")

	# Un gesto manual temporal no toca los remolinos ni cambia el modo.
	_key(KEY_SPACE, true)
	_line(Vector2(300, 180), Vector2(340, 180), 0.6)
	_key(KEY_SPACE, false)
	_check(_canvas._vortices.count() == 2 and small.position == Vector2(300, 180)
			and _ui("ModeButton").text == "Remolino", "Espacio deforma y vuelve a Remolino")

	await _seconds(0.5)
	_tap(Vector2(305, 185))
	_check(_canvas._vortices.count() == 1 and small.vanishing, "Tocar el nucleo lo borra")
	await _frames(2)
	_check(small.strength > 0.3, "  con fundido")
	_key(KEY_Z, true, true)
	_check(_canvas._vortices.count() == 0 and _canvas._strokes.size() == 1, "Deshacer quita lo ultimo: el remolino")
	_key(KEY_Z, true, true)
	_check(_canvas._strokes.is_empty() and _ui("UndoButton").disabled, "  y despues el trazo")
	await _seconds(1.5)

	for i in 12:
		_tap(Vector2(120 + 180 * (i % 6), 150 + 250 * (i / 6)))
	_check(_canvas._vortices.count() == 11 and _ui("CountLabel").text == "11/11", "Caben 11 remolinos y el 12 se rechaza")
	await _click(_ui("ModeButton"))
	_check(_ui("ModeButton").text == "Pintar", "El boton de modo sale de Remolino")
	await _shot("5_remolinos")
	for i in 128:
		_line(Vector2(80, 60 + 4 * i), Vector2(1070, 80 + 4 * i), 0.5, 10)
		if i % 16 == 0:
			await _frames(1)
	await _seconds(2.0)
	_check(_canvas._strokes.size() == 128, "Caben 128 trazos con 11 remolinos")
	var start := Time.get_ticks_usec()
	for i in 20:
		_canvas._process(0.0)
	print("       128 trazos y 11 remolinos: %.2f ms de CPU por fotograma" % ((Time.get_ticks_usec() - start) / 20000.0))
	if DisplayServer.get_name() != "headless":
		var stages: Array[RID] = [root.get_viewport_rid()]
		for stage: SubViewport in _canvas._background._stages:
			stages.append(stage.get_viewport_rid())
		for stage in stages:
			RenderingServer.viewport_set_measure_render_time(stage, true)
		await _frames(30)
		var spent := Vector2.ZERO
		for i in 60:
			await _frames(1)
			spent.x += RenderingServer.viewport_get_measured_render_time_gpu(stages[0]) / 60.0
		_canvas.set_process(false) # El fondo solo se mide si se dibuja sin parar
		_canvas._background._stages[_canvas._background._front].render_target_update_mode = SubViewport.UPDATE_ALWAYS
		await _frames(30)
		for i in 30:
			await _frames(1)
			spent.y += RenderingServer.viewport_get_measured_render_time_gpu(stages[1 + _canvas._background._front]) / 30.0
		_canvas.set_process(true)
		print("       en la GPU: %.2f ms de media, mas %.2f ms el fondo cuando se recalcula" % [spent.x, spent.y])
	_key(KEY_SPACE, true)
	_button(Vector2(500, 300), true)
	start = Time.get_ticks_usec()
	for i in 20:
		_motion(Vector2(500 + 10 * i, 300), 0.9)
		_canvas._process(0.016)
	print("       lo mismo arrastrando el lapiz: %.2f ms" % ((Time.get_ticks_usec() - start) / 20000.0))
	_button(Vector2(690, 300), false)
	_key(KEY_SPACE, false)
	await _shot("6_todo_lleno")
	_canvas.clear()
	await _seconds(1.5)


func _check_toolbar() -> void:
	var count: int = _canvas._strokes.size()
	await _click(_ui("UndoButton"))
	_check(_canvas._strokes.size() == count - 1, "Boton Deshacer, sin pintar debajo")
	await _click(_ui("ClearButton"))
	_check(_audio.layers.is_empty() and _canvas._strokes.is_empty(), "Boton Limpiar")
	await _seconds(0.4)
	_check(_canvas.get_node("Strokes").get_child_count() == 0, "Los trazos borrados se liberan")


## Los cinco instrumentos en paralelo: cada uno con su reposo, su tope y su respuesta.
func _check_instruments() -> void:
	const NAMES := ["Cello", "Viola", "Arpa", "Clarinete", "Celesta"]
	const REST := [0.55, 0.45, 0.75, 0.65, 0.82]
	const TOP := [0.98, 0.98, 1.0, 0.98, 1.0]
	_canvas.clear()
	var named := true
	var live := true
	for role in 5:
		var swatch: Button = _ui("Swatches").get_child(role)
		await _click(swatch)
		named = named and _canvas.get_node("%Toolbar").hint_of(swatch)[0] == NAMES[role] and _ui("InstrumentLabel").text == NAMES[role]
		_button(Vector2(200, 300 + 4 * role), true)
		for x in range(200, 950, 25):
			_motion(Vector2(x, 300 + 4 * role), 0.99) # 1 exacto sería un ratón
		await _seconds(0.3)
		live = live and absf(_audio.layers[role].cutoff - TOP[role]) < 0.02
		_button(Vector2(950, 300 + 4 * role), false)
	_check(named, "Cada color nombra su instrumento en la barra y en su aviso")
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
		await _click(_ui("Swatches").get_child(role))
		if role == 4:
			fifth_was_free = _audio.layers.size() < 12 and _layers_of(4).is_empty()
		for i: int in [16, 4, 4, 4, 2][role]:
			var start := Vector2(60 + 480 * (i % 3), 60 + 35 * (i / 3) + 90 * role)
			_line(start, start + Vector2(60, 25), 0.6, 8)
			most = maxi(most, _audio.layers.size())
		await _frames(1)
	var strokes: Array = _canvas._strokes
	var counts := range(5).map(func(role: int) -> int: return _layers_of(role).size())
	_check(strokes.size() == 30, "Se pintan 30 trazos, 16 seguidos de un color")
	_check(fifth_was_free and counts == [3, 3, 3, 2, 1], "Los 5 instrumentos tienen capa, tambien el ultimo %s" % [counts])
	_check(most == 12 and _audio.errors == 0, "Nunca mas de 12 capas (%d) ni de 3 por color" % most)
	_check(strokes.all(func(s: MusicalStroke) -> bool:
			return _audio.layers.has(s.layer_id) and _audio.layers[s.layer_id].pattern == s.pattern_id),
			"Cada trazo suena en una capa de su color")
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
	_check(_audio.layers.is_empty() and _canvas._pool.layers.is_empty(), "  y al final no queda ninguna")
	await _seconds(0.3)


## Dos trazos juntos comparten sonido; el tercero, lejos, tiene el suyo.
func _check_group_sound() -> void:
	await _click(_ui("Swatches").get_child(1))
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
	_check(_audio.layers.size() == 2 and _canvas._drawing.layer_id == 0, "Un trazo cercano se une nada mas apoyar")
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
	_check(_canvas._pool.layers.is_empty(), "Limpiar suelta todas las capas")
	await _seconds(0.3)


func _check_many_strokes() -> void:
	for i in 129:
		_line(Vector2(60 + 60 * (i % 16), 60 + 55 * (i / 16)), Vector2(100 + 60 * (i % 16), 60 + 55 * (i / 16)), 0.5, 4)
	_check(_canvas._strokes.size() == 128 and _canvas._drawing == null, "El trazo 129 se rechaza")
	_check(_audio.layers.size() == 3, "  y 128 seguidos de lado a lado de un color ocupan sus 3 capas")
	var pans := _audio.layers.values().map(func(l: FakeAudioBridge.Layer) -> float: return l.pan)
	_check(pans.max() - pans.min() > 0.5, "  repartidas por el estereo (%.2f a %.2f)" % [pans.min(), pans.max()])
	_canvas.clear()
	await _seconds(0.3)


## Las medidas del trazo, con formas conocidas.
func _check_gesture_shapes() -> void:
	var canvas := Vector2(SIZE)
	var line := func(from: Vector2, to: Vector2) -> StrokeGesture:
		return StrokeGesture.measure(_sampled(func(t: float) -> Vector2: return from.lerp(to, t)), canvas)
	var middle: StrokeGesture = line.call(Vector2(300, 324), Vector2(700, 324))
	_check(middle.register_shift == 0 and middle.time_scale == 1.0, "Un trazo mediano en el centro no cambia registro ni velocidad")
	var shifts := [40, 150, 270, 324, 380, 500, 600].map(func(y: float) -> int:
			return line.call(Vector2(300, y), Vector2(700, y)).register_shift)
	var falls := range(1, shifts.size()).all(func(i: int) -> bool: return shifts[i] <= shifts[i - 1])
	_check(shifts[0] == 7 and shifts[-1] == -7 and falls and shifts[1] in [3, 4, 5], "La altura da el registro, de octava arriba a octava abajo %s" % [shifts])
	_check(line.call(Vector2(300, 324), Vector2(400, 324)).time_scale == 2.0 and line.call(Vector2(200, 324), Vector2(950, 324)).time_scale == 0.5,
			"Corto va al doble y largo, a la mitad")
	_check(middle.density < 0.15, "Un trazo recto pide un esqueleto (%.2f)" % middle.density)
	var wave := func(height: float, turns: float) -> StrokeGesture:
		return StrokeGesture.measure(_sampled(func(t: float) -> Vector2:
				return Vector2(300 + 400 * t, 324 + height * sin(TAU * turns * t))), canvas)
	var densities := [0.0, 40.0, 60.0, 90.0, 150.0].map(func(h: float) -> float: return wave.call(h, 2.0).density)
	var grows := range(1, 5).all(func(i: int) -> bool: return densities[i] > densities[i - 1] or densities[i] == 1.0)
	_check(grows and densities[-1] > 0.95, "Cuanto mas rizado, mas densidad %s" % [densities.map(func(d: float) -> String: return "%.2f" % d)])
	var curl := StrokeGesture.measure(_sampled(func(t: float) -> Vector2:
			return Vector2(500 + 90 * t, 100) + 25 * Vector2.from_angle(TAU * 3.0 * t)), canvas)
	_check(curl.time_scale == 2.0 and curl.density == 1.0, "Un rizo pequeno es corto aunque recorra mucho: rapido y denso")
	var closed := StrokeGesture.measure(_sampled(func(t: float) -> Vector2: return Vector2(500, 324) + 80 * Vector2.from_angle(TAU * t)), canvas)
	_check(closed.density == 1.0 and is_finite(closed.time_scale), "Un trazo cerrado no rompe la medida")


func _check_anchor() -> void:
	_canvas.clear()
	await _seconds(0.3)
	await _click(_ui("Swatches").get_child(2))
	_button(Vector2(150, 120), true)
	for x in range(150, 950, 20):
		_motion(Vector2(x, 120), 0.6)
	await _frames(2)
	var anchor: FakeAudioBridge.Layer = _audio.layers[0]
	_check(anchor.gestures == 0, "Mientras se dibuja, la capa suena neutra")
	_button(Vector2(950, 120), false)
	_check(anchor.gestures == 1 and anchor.register_shift >= 5 and anchor.time_scale == 0.5 and anchor.density < 0.15,
			"Al soltar, el primer trazo fija la capa: registro %+d, %.1fx y densidad %.2f" % [anchor.register_shift, anchor.time_scale, anchor.density])
	await _seconds(0.2)
	_check(anchor.gestures == 1, "  y se manda una sola vez")

	var shift := anchor.register_shift
	var bare := anchor.density
	var touched := _audio.touched
	_line(Vector2(300, 170), Vector2(340, 330), 0.6, 10) # Corto y hacia abajo: por sí solo sería otra cosa
	_check(_audio.layers.size() == 1 and _audio.touched == touched + 1, "Un detalle cercano se une y despierta la capa")
	_check(anchor.register_shift == shift and anchor.time_scale == 0.5, "  sin tocar su registro ni su velocidad")
	_check(anchor.density > bare + 0.05 and anchor.density < bare + 0.2, "  y sube un poco su densidad (%.2f a %.2f)" % [bare, anchor.density])
	var steps: Array[float] = [anchor.density]
	for i in 10:
		_line(Vector2(300 + 30 * i, 90), Vector2(330 + 30 * i, 60), 0.6, 5)
		steps.append(anchor.density)
	_check(range(1, 11).all(func(i: int) -> bool: return steps[i] > steps[i - 1]) and steps[-1] < 1.0 and steps[-1] > 0.75,
			"Dibujar detalles la hace florecer sin pasarse (%.2f)" % steps[-1])
	for i in 11:
		_key(KEY_Z, true, true)
	_check(is_equal_approx(anchor.density, bare) and _canvas._strokes.size() == 1, "Deshacer los detalles la devuelve a su sitio")

	# El mismo instrumento, lejos: abajo y a un lado.
	_line(Vector2(150, 560), Vector2(280, 560), 0.6, 10)
	_check(_audio.layers.size() == 2 and _audio.layers[1].register_shift <= -5 and _audio.layers[1].time_scale == 2.0,
			"Lejos en vertical, otra capa del mismo color con su registro (%+d) y su velocidad" % _audio.layers[1].register_shift)
	_line(Vector2(880, 420), Vector2(1080, 420), 0.6, 10)
	_check(_audio.layers.size() == 3 and _audio.layers[2].time_scale == 2.0, "Lejos en horizontal, tambien")
	_check(anchor.register_shift == shift and anchor.time_scale == 0.5, "  y la primera sigue como estaba")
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
	await _click(_ui("Swatches").get_child(0))
	_line(Vector2(850, 500), Vector2(1080, 500), 0.6)
	await _click(_ui("Swatches").get_child(1))
	_line(Vector2(100, 100), Vector2(400, 100), 0.6) # Ancla
	_line(Vector2(100, 200), Vector2(400, 200), 0.6) # Detalle
	var shared: FakeAudioBridge.Layer = _audio.layers[1]
	var full := shared.density
	var shift := shared.register_shift
	_check(_audio.layers.size() == 2, "Tres trazos en dos capas")

	await _click(_ui("EraseButton"))
	_check(_ui("ModeButton").text == "Borrar" and _ui("EraseButton").button_pressed, "El boton activa la goma")
	_hover_at(Vector2(700, 300))
	await _seconds(0.3)
	_check(_cursor().visible and _cursor().position == Vector2(700, 300) and _cursor().level > 0.9, "Un anillo sigue al lapiz")
	_line(Vector2(700, 300), Vector2(750, 300), 0.6, 5)
	_check(_canvas._strokes.size() == 3 and _canvas._history.size() == 3, "Borrar en vacio no hace nada ni gasta un Deshacer")

	var detail: MusicalStroke = _canvas._strokes[2]
	var anchor: MusicalStroke = _canvas._strokes[1]
	_line(Vector2(250, 150), Vector2(250, 220), 0.6, 5)
	_check(_canvas._strokes.size() == 2 and detail not in _canvas._strokes and _audio.layers.size() == 2, "Pasar por encima borra ese trazo y ningun otro")
	_check(shared.density < full and shared.register_shift == shift and _audio.layers.has(1), "  su capa sigue sonando")
	_check(shared.density < full, "  con menos densidad (%.2f a %.2f)" % [full, shared.density])
	await _seconds(0.1)
	_check(detail.visible and detail._brightness < 0.95 and detail._brightness > 0.2, "  y se desvanece poco a poco (%.2f)" % detail._brightness)
	await _shot("16_goma")
	await _seconds(0.5)
	_check(not detail.visible, "  hasta desaparecer")
	var removed := _audio.removed
	_line(Vector2(250, 60), Vector2(250, 130), 0.6, 5)
	_check(_audio.removed == removed + 1 and not _audio.layers.has(1) and _canvas._pool.layers.size() == 1, "Borrar el ultimo de la capa la apaga y libera su sitio")
	_check(_ui("CountLabel").text == "1 trazo", "  y el contador lo dice")

	_key(KEY_Z, true, true)
	var back: FakeAudioBridge.Layer = _audio.layers.get(1)
	_check(back != null and _canvas._strokes[1] == anchor and anchor.layer_id == 1, "Deshacer devuelve el trazo, su sitio y su capa")
	_check(back.pattern == 1 and back.register_shift == shift and is_equal_approx(back.density, shared.density), "  con el mismo registro y la misma densidad")
	_key(KEY_Z, true, true)
	_check(_canvas._strokes == [_canvas._strokes[0], anchor, detail] and _audio.layers.size() == 2 and is_equal_approx(back.density, full), "  y otra vez, el anterior")
	await _seconds(0.5)
	_check(anchor.visible and detail.visible and detail._brightness == 1.0, "  ya visibles")

	# Sin el ancla, la capa conserva lo que ella fijó.
	_line(Vector2(250, 60), Vector2(250, 130), 0.6, 5)
	_check(_audio.layers.size() == 2 and back.register_shift == shift and back.density < full, "Borrar el ancla no cambia el registro de los demas")
	_key(KEY_Z, true, true)
	_check(_canvas._pool.by_id(1).strokes[0] == anchor, "  y al recuperarla vuelve a ser el ancla")

	# Una pasada rápida: dos muestras muy separadas.
	_button(Vector2(250, 40), true)
	_motion(Vector2(250, 300), 0.6)
	_check(_canvas._strokes.size() == 1, "Una pasada rapida no se salta ningun trazo")
	_motion(Vector2(950, 520), 0.6)
	_button(Vector2(950, 520), false)
	_check(_canvas._strokes.is_empty() and _audio.layers.is_empty(), "  y sigue borrando hasta levantar")
	_check(_ui("ClearButton").disabled and not _ui("UndoButton").disabled, "Con todo borrado solo queda Deshacer")
	_key(KEY_Z, true, true)
	_check(_canvas._strokes.size() == 3 and _audio.layers.size() == 2 and _canvas._history.size() == 3, "Deshacer revierte la pasada entera")

	# Otros trazos después de borrar: la ranura libre se reutiliza y Deshacer va en orden.
	_line(Vector2(950, 460), Vector2(950, 540), 0.6, 5)
	_check(not _audio.layers.has(0), "La capa 0 queda libre")
	await _click(_ui("Swatches").get_child(4))
	_check(_ui("ModeButton").text == "Pintar", "Elegir un color deja la goma")
	_line(Vector2(850, 200), Vector2(1080, 200), 0.6)
	_check(_audio.layers[0].pattern == 4, "  y el trazo nuevo ocupa el sitio libre")
	_key(KEY_Z, true, true)
	_check(not _audio.layers.has(0), "Deshacer quita primero el nuevo")
	_key(KEY_Z, true, true)
	_check(_audio.layers[0].pattern == 0 and _canvas._strokes.size() == 3, "  y luego recupera el borrado")
	for i in 3:
		_key(KEY_Z, true, true)
	_check(_canvas._strokes.is_empty() and _audio.layers.is_empty() and _ui("UndoButton").disabled, "  y por ultimo quita los tres, sin restos")
	await _seconds(0.5)
	_check(_canvas.get_node("Strokes").get_child_count() == 0 and _canvas._sent_density.is_empty(), "  ni en memoria")

	# Limpiar también suelta lo borrado.
	for i in 3:
		_line(Vector2(100, 100 + 150 * i), Vector2(400, 100 + 150 * i), 0.6)
	await _click(_ui("EraseButton"))
	_line(Vector2(250, 60), Vector2(250, 130), 0.6, 5)
	await _click(_ui("ClearButton"))
	_check(_canvas._history.is_empty() and _audio.layers.is_empty() and _ui("UndoButton").disabled, "Limpiar tras borrar no deja nada que deshacer")
	await _seconds(0.5)
	_check(_canvas.get_node("Strokes").get_child_count() == 0, "  y libera tambien lo borrado")

	# Lo borrado no se acumula sin fin.
	for pass_index in 5:
		await _click(_ui("Swatches").get_child(pass_index))
		for i in 30:
			_line(Vector2(100 + 30 * i, 100), Vector2(100 + 30 * i, 140), 0.6, 4)
		await _click(_ui("EraseButton"))
		_line(Vector2(60, 120), Vector2(1060, 120), 0.6, 20)
	await _seconds(0.6)
	_check(_canvas._strokes.is_empty() and _canvas.get_node("Strokes").get_child_count() == 120, "De 150 borrados se guardan como mucho 128")
	for i in 4:
		_key(KEY_Z, true, true)
		for k in 30:
			_key(KEY_Z, true, true)
	_check(_canvas._strokes.is_empty() and _canvas._history.is_empty() and _audio.layers.is_empty(), "  y Deshacer sigue cuadrando")
	await _click(_ui("EraseButton"))
	await _seconds(0.5)


func _check_pen_eraser() -> void:
	_canvas.clear()
	await _click(_ui("Swatches").get_child(2))
	_line(Vector2(200, 200), Vector2(700, 200), 0.6)
	_line(Vector2(200, 480), Vector2(700, 480), 0.6)
	_hover_at(Vector2(450, 100), true)
	await _frames(2)
	_check(_ui("ModeButton").text == "Borrar" and _cursor().visible, "Dar la vuelta al lapiz basta para ver la goma")
	_button(Vector2(450, 150), true)
	for i in 10:
		_motion(Vector2(450, 150 + 10 * i), 0.6, MOUSE_BUTTON_MASK_LEFT, true)
	_button(Vector2(450, 240), false)
	_check(_canvas._strokes.size() == 1 and _canvas._drawing == null and _audio.layers.size() == 1, "  y borra al pasar, sin pintar")
	_hover_at(Vector2(460, 240))
	await _frames(2)
	_check(_ui("ModeButton").text == "Pintar" and _canvas._mode == Toolbar.Mode.PAINT, "Al volver a la punta sigue la herramienta de antes")
	_line(Vector2(200, 100), Vector2(700, 100), 0.6)
	_check(_canvas._strokes.size() == 2, "  y pinta")

	# El driver solo lo dice con el lápiz ya apoyado.
	_button(Vector2(450, 420), true)
	_check(_canvas._drawing != null, "Si al apoyar no se sabe aun, empieza un trazo")
	for i in 10:
		_motion(Vector2(450, 430 + 10 * i), 0.6, MOUSE_BUTTON_MASK_LEFT, true)
	_button(Vector2(450, 520), false)
	_check(_canvas._drawing == null and _canvas._strokes.size() == 1 and _audio.layers.size() == 1, "  que se descarta en cuanto se sabe, y borra")
	_hover_at(Vector2(460, 520))
	await _click(_ui("VortexButton"))
	_button(Vector2(900, 300), true)
	_motion(Vector2(902, 300), 0.6, MOUSE_BUTTON_MASK_LEFT, true)
	_button(Vector2(902, 300), false)
	_check(_canvas._vortices.count() == 0, "  tampoco deja un remolino")
	_hover_at(Vector2(460, 520))
	await _frames(2)
	_check(_ui("ModeButton").text == "Remolino", "  y vuelve a Remolino")

	# Se borra donde se ve: el remolino ha apartado el trazo de donde se pintó.
	_canvas.clear()
	await _seconds(1.5)
	await _click(_ui("Swatches").get_child(2))
	_line(Vector2(200, 300), Vector2(900, 300), 0.6)
	await _click(_ui("VortexButton"))
	_audio.beat = 6.0
	_tap(Vector2(560, 300))
	await _seconds(2.5)
	var vortex: VortexField = _canvas._vortices.fields[0]
	var painted := Vector2(500, 300)
	var seen := _twisted(vortex, painted)
	_check(seen.distance_to(Vector2(seen.x, 300)) > 30.0, "Un remolino aparta el trazo de donde se pinto")
	await _click(_ui("EraseButton"))
	_tap(painted)
	_check(_canvas._strokes.size() == 1, "  la goma no borra donde ya no esta")
	_tap(seen)
	_check(_canvas._strokes.is_empty(), "  y si donde se ve")

	# Otra escena entre borrar y deshacer: vuelve con los colores de ahora.
	_audio.active_scene = 3
	await _seconds(1.5)
	_key(KEY_Z, true, true)
	_check(_canvas._strokes.size() == 1 and _wears(_canvas._biomes[3]), "Lo recuperado lleva los colores de la escena que suena")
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
		for role in range(1, 5):
			ordered = ordered and palette[role].get_luminance() > palette[0].get_luminance()
			ordered = ordered and palette[4].get_luminance() >= palette[role].get_luminance()
			for other in role:
				var a := palette[role]
				var b := palette[other]
				distinct = distinct and Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length() > 0.22
	_check(ordered, "En todas las paletas el cello es el color mas oscuro y la celesta el mas claro")
	_check(distinct, "  y los cinco colores se distinguen entre si")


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
		shaders[biome.shader] = true
	_check(shaders.size() == 8 and not shaders.has(SceneLibrary.FLOWER), "Cada bioma tiene su propia criatura")
	_check(biomes.slice(8).all(func(b: SceneLibrary.Biome) -> bool: return b.shader == SceneLibrary.FLOWER and b.petals >= 5.0),
			"  y los demas generos, una flor")
	_check_palettes(biomes.map(func(b: SceneLibrary.Biome) -> PackedColorArray: return b.palette))
	var same := true
	var repeated := SceneLibrary.choices(again)
	for i in biomes.size():
		same = same and biomes[i].palette == repeated[i].palette and biomes[i].flower_seed == repeated[i].flower_seed
	_check(same, "Al volver a abrir la app cada genero conserva su aspecto")
	_check(all.size() == biomes.size() + 5 and all.slice(0, 5).all(func(b: SceneLibrary.Biome) -> bool: return b.genre.is_empty()),
			"Las cinco escenas propias no se ofrecen si hay biomas")
	bridge.free()

	# Las criaturas, dormidas y despiertas, tal como las dibuja la tarjeta.
	var wall := ColorRect.new()
	wall.color = Color.BLACK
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
			card._blink = 9.0
			card.animate(0.03, 0.3, 0.0)
		await _frames(1)
	_check(cards.all(func(c: SceneCard) -> bool: return (c._eyes > 0.9) == c.is_active), "Las ocho criaturas duermen y se despiertan")
	await _shot("16_biomas")
	wall.queue_free()


func _check_welcome_layout() -> void:
	var biomes: Array[SceneLibrary.Biome] = []
	for i in 20:
		biomes.append(SceneLibrary._biome_of("Genero %d" % i))
	var fits := true
	for count: int in [1, 3, 8, 11, 20]:
		var welcome: Welcome = load("res://ui/welcome.tscn").instantiate()
		root.add_child(welcome)
		welcome.set_anchors_preset(Control.PRESET_TOP_LEFT)
		welcome.setup(biomes.slice(0, count))
		for area: Vector2 in [Vector2(1152, 648), Vector2(1920, 1080), Vector2(640, 360), Vector2(500, 900)]:
			welcome.size = area
			var taken: Array[Rect2] = []
			for card in welcome._cards:
				var box := Rect2(card.position, card.size + Vector2(0.0, 36.0 * welcome._zoom))
				fits = fits and Rect2(Vector2(0.0, 0.14 * area.y), Vector2(area.x, 0.86 * area.y)).encloses(box)
				fits = fits and taken.all(func(other: Rect2) -> bool: return not other.intersects(box))
				taken.append(box)
			if count == 8 and area.x == 1152.0:
				_check(welcome._cards[3].position.y == welcome._cards[0].position.y
						and welcome._cards[4].position.y > welcome._cards[0].position.y and welcome._zoom > 1.3,
						"Ocho biomas: dos filas de cuatro, un %d %% mas grandes que en la tira" % roundi(100.0 * welcome._zoom - 100.0))
		welcome.free()
	_check(fits, "De 1 a 20 biomas caben sin pisarse, en pantallas anchas, pequeñas y verticales")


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
	_check(welcome.visible and welcome._cards.size() == 8 and not _ui("Toolbar").visible and not _strip().visible,
			"Al abrir solo se ve la bienvenida, con los ocho biomas")
	_check(not _audio.playing and _audio.scene_requests == 0, "  y nada suena hasta elegir")
	_motion(Vector2(5, 5), 0.0, 0)
	await _seconds(0.3)
	_check(welcome._cards.all(func(c: SceneCard) -> bool: return c._eyes < 0.1), "  con todas las criaturas dormidas")
	await _shot("17_bienvenida")
	for card in welcome._cards:
		card._blink = 9.0
	welcome._peek_left = 0.0
	await _seconds(0.6)
	var awake := welcome._cards.filter(func(c: SceneCard) -> bool: return c._eyes > 0.9)
	_check(awake.size() == 1, "Cada poco, una abre los ojos sola")
	var jazz: SceneCard = welcome._cards[5]
	var gospel: SceneCard = welcome._cards[4]
	jazz._blink = 9.0
	_hover(jazz)
	await _seconds(0.7)
	_check(jazz._eyes > 0.9 and gospel._eyes < 0.1, "Al acercar el lapiz se despierta esa, y solo esa")
	await _shot("18_bienvenida_encima")
	var middle := jazz.get_global_rect().get_center()
	_line(gospel.get_global_rect().get_center(), middle, 0.6)
	_line(Vector2(20, 100), Vector2(20, 600), 0.6)
	await _frames(2)
	_check(_canvas._strokes.is_empty() and welcome.is_waiting(), "Arrastrar por la bienvenida ni pinta ni elige")

	await _click(jazz)
	await _frames(1)
	_check(jazz.biome.scenes.has(_audio.active_scene) and _audio.scene_requests == 1 and _canvas._background.biome == jazz.biome,
			"Tocar una criatura trae su bioma en el acto")
	_check(not _audio.playing and _audio.added == 0, "  pero la musica espera")
	await _seconds(0.15)
	await _shot("19_ola")
	await _seconds(0.55)
	var home := _card("Jazz")
	_check(_ui("Toolbar").visible and _strip().is_open and welcome.visible and not home.visible, "La barra y la tira aparecen mientras la criatura vuela")
	await _shot("20_vuelo")
	await _seconds(0.65)
	_check(not welcome.visible and home.visible and home.is_active and home._eyes > 0.5, "  hasta ocupar su sitio en la tira")
	var landed := jazz.position + 0.5 * jazz.size
	_check(landed.distance_to(home.get_global_rect().get_center()) < 3.0 and absf(jazz.scale.x * welcome._zoom - 1.0) < 0.01,
			"  sin saltos: mismo punto y mismo tamaño")
	_check(welcome.mouse_filter == Control.MOUSE_FILTER_IGNORE and _ui("ScenesButton").button_pressed, "  y la bienvenida ya no estorba")
	await _shot("21_dentro")
	await _seconds(1.8)
	_check(not _strip().visible and not _ui("ScenesButton").button_pressed, "Tras un momento la tira se pliega y deja libre el lienzo")
	_check(_ui("Toolbar")._creature.biome == jazz.biome and _ui("Toolbar")._creature.is_active, "  con Jazz en el boton de la barra")
	_check(not _audio.playing and _ui("PlayButton").icon_kind == IconButton.Icon.PLAY, "  y en silencio: el boton ofrece Play")
	await _shot("22_lienzo_libre")
	_line(Vector2(150, 90), Vector2(900, 130), 0.6)
	_check(_audio.playing and _audio.added == 1 and _canvas._strokes[0]._flame == Palette.JAZZ[0], "El primer trazo pone en marcha la musica, con los colores del bioma")
	var heard := _audio.active_scene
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
	_check(welcome._cards.size() == 1 and welcome._cards[0].biome.title == "Brasas", "Sin escenas importadas da la bienvenida Brasas")
	await _click(welcome._cards[0])
	await _seconds(1.5)
	_check(not _audio.playing and _audio.active_scene == 0 and not welcome.visible and _strip()._cards.size() == 1
			and _canvas._background.biome.title == "Brasas", "  y se entra igual")
	# Con prisa: pintar mientras la criatura vuela.
	_canvas.free()
	await _open_app(_folder().path_join("no_existe"), true)
	welcome = _ui("Welcome")
	await _click(welcome._cards[0])
	await _seconds(0.7)
	_button(Vector2(200, 200), true)
	for x in range(200, 700, 10):
		_motion(Vector2(x, 200), 0.6)
	await _frames(2)
	_check(welcome.visible and _strip().is_open, "Si se pinta con la criatura en vuelo, ella llega a su sitio")
	await _seconds(0.9)
	_check(not welcome.visible and not _strip().is_open and _canvas._drawing != null, "  la tira se pliega enseguida y el trazo sigue")
	_button(Vector2(700, 200), false)
	_canvas.free()
	_canvas = usual
	_audio = usual_audio
	root.add_child(usual)


func _check_scene_change() -> void:
	_canvas.clear()
	_audio.beat = 1.0
	_line(Vector2(100, 610), Vector2(330, 610), 0.6) # Donde estaría la tira abierta
	_check(_canvas._strokes.size() == 1 and not _strip().visible, "Cerrada, la tira no estorba al lapiz")
	_canvas.clear()
	for role in 5:
		await _click(_ui("Swatches").get_child(role))
		_line(Vector2(120 + 40 * role, 60 + 55 * role), Vector2(900 + 40 * role, 90 + 55 * role), 0.6)
	await _seconds(0.3)
	var strokes: Array = _canvas._strokes.duplicate()
	var layers: Array = _audio.layers.keys()
	_check(_wears(_brasas()), "Los trazos nacen con la paleta de Brasas")

	await _click(_ui("ScenesButton"))
	await _seconds(0.8)
	_check(_strip().visible and _ui("ScenesButton").button_pressed, "El boton abre la tira")
	await _shot("10_tira_abierta")
	_check(_strip()._cards.all(func(c: SceneCard) -> bool: return not c.is_active), "Brasas suena de fondo, sin tarjeta")
	var tide := _card("Neo-Soul")
	var folk := _card("Folk")
	tide._blink = 9.0 # Parpadea al azar: que no le toque justo al mirar
	_hover(tide)
	await _seconds(0.5)
	_check(tide._eyes > 0.9 and folk._eyes < 0.1, "Al acercar el lapiz, la criatura se despierta; las demas duermen")
	await _shot("11_lapiz_encima")
	await _click(tide)
	_audio.beat = 2.0
	await _seconds(0.3)
	_check(tide.biome.scenes.has(_audio.pending_scene) and tide.is_queued and _audio.active_scene == 0, "Tocar una tarjeta la pone en cola y lo que suena sigue")
	_check(_ui("ScenesButton").badge.a > 0.0 and _wears(_brasas()), "  el boton avisa y los colores no cambian todavia")
	_check(_canvas._strokes.size() == 5, "  y no se pinta debajo")
	_audio.beat = 3.0
	await _frames(2)
	await _shot("12_en_cola")
	var progress: float = tide._material.get_shader_parameter("progress")
	_check(absf(progress - 2.0 / 3.0) < 0.01, "  con el anillo a dos tercios del camino (%.2f)" % progress)

	_audio.beat = 4.0
	await _seconds(0.35)
	var flame: Color = strokes[2]._flame
	_check(flame != Palette.OWN[0][2] and flame != Palette.OWN[3][2], "Al entrar, el color pasa poco a poco")
	await _seconds(1.4)
	_check(_wears(tide.biome), "  hasta la paleta de Neo-Soul, en los trazos y en los botones")
	_check(_canvas._strokes == strokes and _audio.layers.keys() == layers, "  y los trazos y sus capas siguen vivos")
	_check(tide.is_active and not tide.is_queued and _ui("ScenesButton").badge.a == 0.0, "  con su tarjeta activa y sin aviso")
	await _shot("13_neo_soul")

	_line(Vector2(120, 340), Vector2(700, 340), 0.6)
	_check(_canvas._strokes[-1]._flame == Palette.OWN[3][4], "Un trazo nuevo nace ya con la paleta del bioma")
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
	var colors: Array = _canvas._strokes.map(func(s: MusicalStroke) -> Color: return s._flame)
	_audio.beat = 24.0
	await _frames(2)
	_check(jazz._flash > 0.5, "Al entrar, la criatura lo celebra")
	_check(_canvas._strokes.map(func(s: MusicalStroke) -> Color: return s._flame) == colors, "  y los colores no se mueven")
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
	strip._scroll_target = 0.0
	await _seconds(0.5)
	var from: Vector2 = _card("Jazz").get_global_rect().get_center()
	_button(from, true)
	for i in 30:
		_motion(from - Vector2(12 * i, 0), 0.6)
		await _frames(1)
	_button(from - Vector2(348, 0), false)
	await _seconds(0.5)
	_check(strip._scroll > 50.0 and _audio.scene_requests == requests, "Arrastrar la desplaza sin elegir nada")
	_check(_card("Soul").get_global_rect().end.x < strip._panel.get_global_rect().end.x, "  hasta la ultima tarjeta, sin pasarse")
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
	_check(strip._hovered == null and _canvas._drawing != null, "Un trazo que cruza la tira sigue pintando")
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


func _check_backgrounds() -> void:
	var background: CanvasBackground = _canvas._background
	_check(background.biome == _brasas() and background.wave == 1.0, "El lienzo arranca con el fondo de su bioma")
	var biomes: Array[SceneLibrary.Biome] = []
	for genre: String in SceneLibrary.GENRES:
		biomes.append(SceneLibrary._biome_of(genre))
	biomes.append(SceneLibrary._biome_of("Reggae"))
	var shaders := {}
	for biome in biomes:
		shaders[biome.background] = true
	_check(shaders.size() == 9 and biomes[8].background == SceneLibrary.PETALS, "Cada bioma tiene su fondo; los generos sin criatura, petalos")

	# Transición, y otro cambio antes de que acabe.
	background.show_biome(biomes[0], Vector2(576, 600))
	var before := background.matter()
	await _seconds(0.5)
	_check(background.wave > 0.05 and background.wave < 0.6 and background.matter() != before, "El fondo nuevo entra poco a poco (%.2f)" % background.wave)
	background.show_biome(biomes[6], Vector2(576, 600))
	background.show_biome(biomes[7], Vector2(576, 600))
	_check(background.biome == biomes[0], "  si llegan otros, el que entra termina")
	await _seconds(1.2)
	_check(background.biome == biomes[7], "  y le sigue el ultimo que se pidio")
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
			var middle := Vector2(1.0, 0.0)
			var high := 0.0
			var top := 0.0
			for moment in 8:
				background._clock = 20.0 + 97.0 * moment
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
			await _shot("30_fondo_%d" % i)
		# Los cinco colores sobre cada fondo.
		for i in biomes.size():
			background.show_biome(biomes[i], Vector2.ZERO, true)
			for role in 5:
				_canvas._pattern_id = role
				_canvas._scene = 0
				var y := 90.0 + 105.0 * role
				_button(Vector2(130, y), true)
				for k in range(1, 91):
					var t := k / 90.0
					_motion(Vector2(130 + 880 * t, y + 38 * sin(t * (5.0 + role))), 0.12 + 0.8 * pow(sin(PI * t * (1.0 + 0.4 * role)), 2.0))
				_button(Vector2(1010, y), false)
				_canvas._strokes[-1].set_pattern(role, biomes[i].palette)
			for id in 5:
				_audio.levels[id] = 0.12 if id != 3 or i % 2 == 0 else 0.0
			await _seconds(0.9)
			await _shot("31_trazos_%d" % i)
			_canvas.clear()
			await _seconds(0.25)
		_audio.levels.fill(0.0)
		_canvas._pattern_id = 0
		_canvas.get_node("UI").visible = true
	background.show_biome(_brasas(), Vector2.ZERO, true)


func _check_activity() -> void:
	_canvas.clear()
	_audio.beat = 1.0
	for role: int in [3, 4]:
		await _click(_ui("Swatches").get_child(role))
		_line(Vector2(150, 120 + 260 * (role - 3)), Vector2(900, 120 + 260 * (role - 3)), 0.6)
	var clarinet: MusicalStroke = _canvas._strokes[0]
	var celesta: MusicalStroke = _canvas._strokes[1]
	await _frames(2)
	_check(clarinet._shown.x > 0.9, "La tinta recien puesta esta encendida")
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
	var stroke: MusicalStroke = _canvas._strokes[-1]
	var width := func(i: int) -> float: return absf(stroke._uvs[2 * i].y)
	var count := stroke.points.size()
	_check(width.call(int(count * 0.3)) < 6.0 and width.call(int(count * 0.7)) > 25.0, "De un hilo a una pincelada ancha, segun la presion (%.1f a %.1f px)"
			% [width.call(int(count * 0.3)), width.call(int(count * 0.7))])
	_check(width.call(0) < 2.0 and width.call(count - 1) < 1.0 and width.call(count - 8) < 0.6 * width.call(count - 25), "  con las puntas afinadas")
	# Lo que se construye a trozos es igual que hecho de una vez.
	var live := stroke._vertices.duplicate()
	stroke._vertices.clear()
	stroke._uvs.clear()
	stroke._custom.clear()
	stroke._indices.clear()
	stroke._rebuild()
	var worst := 0.0
	for i in live.size():
		worst = maxf(worst, live[i].distance_to(stroke._vertices[i]))
	_check(worst < 0.01 and live.size() == stroke._vertices.size(), "  y sin restos de cuando la punta estaba antes (%.3f px)" % worst)
	_canvas.clear()
	await _seconds(0.3)


# --- Arranque y avisos --------------------------------------------------------------


func _check_silence() -> void:
	_canvas.clear()
	await _click(_ui("Swatches").get_child(3))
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
	_check(_audio.layers.size() == 1 and _canvas._drawing.layer_id >= 0, "  y entra en cuanto se mueve")
	_button(Vector2(500, 200), false)
	_check(_audio.layers.size() == 1 and _audio.added > added, "  una sola vez")

	# Con trazos sonando, todo como siempre.
	await _click(_ui("ScenesButton"))
	await _seconds(0.8)
	await _click(_card("Techno"))
	_check(_audio.playing and _audio.pending_scene >= 0, "Con trazos sonando, el cambio espera al compas sin cortar la musica")
	_audio.beat = 4.0
	await _seconds(0.2)
	_check(_card("Techno").biome.scenes.has(_audio.active_scene) and _audio.playing and "Techno" in [_canvas._background.biome.title, _canvas._background._next.title if _canvas._background._next != null else ""],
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
	await _seconds(0.3)
	var harp: Control = _ui("Swatches").get_child(2)
	_hover(harp)
	await _seconds(0.25)
	_check(not hint.visible, "Pasar deprisa por un boton no enseña nada")
	await _seconds(0.7)
	_check(hint.visible and hint.modulate.a > 0.9 and _ui_text(hint) == "Arpa", "Con el lapiz quieto sale su aviso")
	await _shot("40_aviso_arpa")
	var inside := true
	var short := true
	var plain := true
	for control: Control in bar._hints:
		_hover(control)
		await _seconds(0.45)
		var box := hint.get_global_rect()
		inside = inside and hint.visible and Rect2(Vector2.ZERO, SIZE).encloses(box) and box.end.y < bar.get_global_rect().position.y
		inside = inside and _ui_text(hint) == bar.hint_of(control)[0]
		short = short and "\n" not in bar.hint_of(control)[1] and bar.hint_of(control)[1].length() < 80
		for word: String in ["capa", "audio", "BPM", "MIDI", "filtro", "acorde"]:
			plain = plain and word not in bar.hint_of(control)[1]
		plain = plain and control.tooltip_text.is_empty()
	_check(bar._hints.size() == 14 and inside, "Todos los botones tienen el suyo, dentro de la pantalla y sin tapar la barra")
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
	_check(not hint.visible and _canvas._drawing != null, "Pintando por encima de la barra no sale ninguno")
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
	var palette := biome.palette
	var ok := true
	for role in 5:
		ok = ok and _ui("Swatches").get_child(role).tint.is_equal_approx(palette[role])
	for stroke: MusicalStroke in _canvas._strokes:
		ok = ok and stroke._flame.is_equal_approx(palette[stroke.pattern_id])
	return ok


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
	_canvas.stroke_material.set_shader_parameter("hdr_gain", 0.4) # Sin saturar
	_canvas.stroke_material.set_shader_parameter("wander", 0.0) # El nervio, justo en el eje
	_canvas._background.visible = false
	_canvas.get_node("WorldEnvironment").environment.glow_enabled = false
	var field: ForceField = _canvas._manual_field
	field.position = Vector2(560, 400)
	field.drag = Vector2(0, -80)
	field.strength = 0.9
	_canvas._upload_fields()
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
		var distance: float = _canvas._strokes[0].distance_to(Vector2(x, 400)) # ~0: está en la recta
		var weight := ForceField.falloff(field.position.distance_to(Vector2(x, 400)), field.radius)
		var expected := 400.0 + distance + field.drag.y * weight * field.strength
		worst = maxf(worst, absf(found + 0.5 - expected))
	_check(worst < 3.0, "GPU y CPU deforman igual (error maximo %.1f px)" % worst)


## Lo mismo con un remolino: busca el núcleo a ambos lados de donde lo sitúa la CPU.
func _check_gpu_twist() -> void:
	_canvas._manual_field.strength = 0.0
	_canvas._strokes[0].update_sound(10.0) # Los remolinos ya actúan del todo
	var vortex := VortexField.new()
	vortex.position = Vector2(560, 380) # Un poco fuera del trazo, que pasa por y = 400
	vortex.strength = 0.9
	vortex.radius = 170.0
	vortex.twist = 1.5
	_canvas._fields.append(vortex)
	_canvas._upload_fields()
	await _frames(4)
	var image := root.get_texture().get_image()
	var worst := 0.0
	for x in range(300, 820, 10):
		var expected := _twisted(vortex, Vector2(x, 400))
		var along := _twisted(vortex, Vector2(x + 1, 400)) - _twisted(vortex, Vector2(x - 1, 400))
		var normal := along.normalized().orthogonal()
		var brightest := 0.0
		var found := 0.0
		for i in range(-24, 25):
			var point := expected + normal * i * 0.5
			var level := image.get_pixelv(Vector2i(point.floor())).get_luminance()
			if level > brightest:
				brightest = level
				found = i * 0.5
		worst = maxf(worst, absf(found) if brightest > 0.05 else INF)
	_check(worst < 3.0, "GPU y CPU giran igual (error maximo %.1f px)" % worst)
	await _shot("7_giro_gpu")


func _twisted(vortex: VortexField, point: Vector2) -> Vector2:
	var arm := point - vortex.position
	var weight := ForceField.falloff(arm.length(), vortex.radius) * vortex.strength
	return vortex.position + arm.rotated(vortex.twist * weight)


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


func _key(code: Key, pressed: bool, ctrl := false) -> void:
	var event := InputEventKey.new()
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
