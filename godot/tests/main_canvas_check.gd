extends SceneTree
## Comprobación automática y silenciosa del lienzo: simula los gestos del usuario.
## godot --headless --path godot --script res://tests/main_canvas_check.gd
## Sin --headless compila además el shader y compara su deformación con la de la CPU.
## Con `-- --shots=<carpeta>` guarda capturas.

const FakeAudioBridge := preload("res://tests/fake_audio_bridge.gd")
const ForceField := preload("res://scripts/force_field.gd")

var _failures := 0
var _canvas: Node2D
var _audio: FakeAudioBridge
var _shots := ""


func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--shots="):
			_shots = argument.trim_prefix("--shots=")
	root.size = Vector2i(1152, 648)

	_canvas = load("res://scenes/main_canvas.tscn").instantiate()
	var real := _canvas.get_node("AudioBridge")
	_canvas.remove_child(real)
	real.free()
	_audio = FakeAudioBridge.new()
	_audio.name = "AudioBridge"
	_canvas.add_child(_audio)
	root.add_child(_canvas)
	await _frames(3)

	await _check_drawing()
	await _check_deformation()
	await _check_clear()
	if DisplayServer.get_name() != "headless":
		await _check_gpu_matches_cpu()
	print("TODO CORRECTO" if _failures == 0 else "HAY FALLOS")
	quit(0 if _failures == 0 else 1)


func _check_drawing() -> void:
	_button(Vector2(300, 300), true)
	_button(Vector2(300, 300), false)
	_check(_audio.layers.is_empty() and _canvas._stroke == null, "Un toque accidental no crea trazo")

	await _draw_wave(func(t: float) -> float: return 0.15 + 0.8 * sin(PI * t))
	var stroke: Node2D = _canvas._stroke
	_check(stroke != null and stroke.layer_id == 0, "Dibujar crea un trazo en la capa 0")
	if stroke == null:
		return
	var worst := 0.0
	var sharpest := 0.0
	for i in range(1, stroke.points.size()):
		var segment: Vector2 = stroke.points[i] - stroke.points[i - 1]
		worst = maxf(worst, absf(segment.length() - stroke.SPACING))
		if i > 1:
			var previous: Vector2 = stroke.points[i - 1] - stroke.points[i - 2]
			sharpest = maxf(sharpest, absf(previous.angle_to(segment)))
	_check(worst < 0.01, "Puntos cada 8 px (%d puntos)" % stroke.points.size())
	_check(sharpest < deg_to_rad(20), "Curva suave: giro maximo %.1f grados" % rad_to_deg(sharpest))
	var thickest: float = Array(stroke.pressures).max()
	_check(stroke.pressures[3] < 0.35 and thickest > 0.8, "La presion del lapiz llega al trazo")
	_check(stroke.points[-1].distance_to(_wave(1.0)) < 9.0, "El trazo llega hasta el lapiz")
	await _shot("1_dibujado")

	await _draw_wave(func(_t: float) -> float: return 1.0) # Lo que envía un ratón
	_check(_audio.layers.keys() == [0], "Un trazo nuevo sustituye al anterior")
	thickest = Array(_canvas._stroke.pressures).max()
	_check(thickest > 0.4 and thickest < 0.75, "Raton: presion simulada (%.2f)" % thickest)
	_check(not _audio.playing, "En Dibujar no suena")


func _check_deformation() -> void:
	_key(KEY_SPACE)
	await _frames(2)
	_check(_audio.playing, "Espacio pasa a Play")
	_check(is_equal_approx(_audio.cutoff, _canvas.REST_CUTOFF), "En reposo, modulacion de reposo")

	_button(Vector2(600, 620), true)
	_motion(Vector2(601, 620), 0.8)
	await _seconds(0.3)
	_check(is_equal_approx(_audio.cutoff, _canvas.REST_CUTOFF), "Lejos del trazo no modula")
	_button(Vector2(601, 620), false)
	await _seconds(0.3)

	var start: Vector2 = _canvas._stroke.points[_canvas._stroke.points.size() / 2]
	_button(start, true)
	_motion(start + Vector2(1, 0), 0.8)
	await _seconds(0.3)
	var touched := _audio.cutoff
	for i in 10:
		_motion(start + Vector2(4, -9) * i, 0.8)
		await process_frame
	await _seconds(0.4)
	_check(touched > _canvas.REST_CUTOFF + 0.1, "Apoyar sobre el trazo abre el filtro (%.2f)" % touched)
	_check(_audio.cutoff > touched + 0.1, "Empujar lo abre mas (%.2f)" % _audio.cutoff)
	_check(_audio.reverb > _canvas.REST_REVERB + 0.2 and _audio.expression > _canvas.REST_EXPRESSION + 0.2,
			"Empujar sube reverb (%.2f) y expresion (%.2f)" % [_audio.reverb, _audio.expression])
	await _shot("2_deformado")

	var pushed := _audio.cutoff
	_button(start + Vector2(36, -81), false)
	await process_frame
	await process_frame
	_check(_audio.cutoff > lerpf(_canvas.REST_CUTOFF, pushed, 0.5), "Al soltar no hay salto")
	await _seconds(3.0)
	_check(is_equal_approx(_audio.cutoff, _canvas.REST_CUTOFF) and _canvas._manual_field.strength == 0.0,
			"Tras soltar vuelve a reposo")
	_audio.beat = 6.02
	await _shot("3_reposo_en_pulso")


func _check_clear() -> void:
	var clear: Button = _canvas.get_node("%ClearButton")
	_canvas.toggle_mode()
	if DisplayServer.get_name() == "headless": # Su ventana es de 64 x 64: acerca el botón
		_canvas.get_node("UI/Bar").position.x -= clear.get_global_rect().position.x
		await _frames(2)
	_button(clear.get_global_rect().get_center(), true)
	_button(clear.get_global_rect().get_center(), false)
	await _frames(2)
	_check(_audio.layers.is_empty() and _canvas._strokes.get_child_count() == 0,
			"Limpiar borra trazo y capa, y el clic no dibuja")


## Dibuja una recta, la deforma en vertical y busca el núcleo en los píxeles.
func _check_gpu_matches_cpu() -> void:
	_button(Vector2(150, 400), true)
	for x in range(150, 1000, 10):
		_motion(Vector2(x, 400), 0.6)
	_button(Vector2(990, 400), false)
	_canvas.set_process(false)
	_canvas.stroke_material.set_shader_parameter("hdr_gain", 0.4) # Sin saturar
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
		var distance: float = _canvas._stroke.distance_to(Vector2(x, 400)) # ~0: está en la recta
		var weight := ForceField.falloff(field.position.distance_to(Vector2(x, 400)), field.radius)
		var expected := 400.0 + distance + field.drag.y * weight * field.strength
		worst = maxf(worst, absf(found + 0.5 - expected))
	_check(worst < 3.0, "GPU y CPU deforman igual (error maximo %.1f px)" % worst)


func _draw_wave(pressure: Callable) -> void:
	_button(_wave(0.0), true)
	for i in range(1, 91):
		_motion(_wave(i / 90.0), pressure.call(i / 90.0))
		if i % 2 == 0:
			await process_frame
	_button(_wave(1.0), false)
	await _frames(2)


func _wave(t: float) -> Vector2:
	return Vector2(160 + 820 * t, 330 + 130 * sin(t * TAU * 1.25))


func _button(pos: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = pos
	event.global_position = pos
	root.push_input(event)


func _motion(pos: Vector2, pressure: float) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.global_position = pos
	event.pressure = pressure
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event)


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	root.push_input(event)


func _frames(count: int) -> void:
	for i in count:
		await process_frame


func _seconds(duration: float) -> void:
	await create_timer(duration).timeout


func _shot(label: String) -> void:
	if _shots.is_empty() or DisplayServer.get_name() == "headless":
		return
	await _frames(3)
	root.get_texture().get_image().save_png(_shots.path_join(label + ".png"))


func _check(ok: bool, label: String) -> void:
	print("[%s] %s" % [" OK " if ok else "FALLO", label])
	if not ok:
		_failures += 1
