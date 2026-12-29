extends SceneTree
## La prueba en la tablet (Slice 22a), imitada en el PC: la app ampliada, el medidor y el lienzo cargado, con el puente de verdad
## y en silencio. Con ventana:
## <consola> --path godot --resolution 1920x1200 --script res://tests/tablet_check.gd -- --tablet --diagnostico [--shots=<carpeta>]

const Quiet := preload("res://tests/quiet.gd")
const Diagnostics := preload("res://scripts/diagnostics.gd")
const Tablet := preload("res://scripts/tablet.gd")
const Papers := preload("res://scripts/papers.gd")

var _failures := 0
var _shots := ""
var _app: Node2D


func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--shots="):
			_shots = argument.trim_prefix("--shots=")
	_run()


func _run() -> void:
	_app = Quiet.canvas()
	_app.works_folder = "" # Nunca las obras del usuario
	_app.memory_path = "user://test_tablet.cfg"
	_app.scenes_folder = "user://no_hay"
	_app.show_welcome = false
	root.add_child(_app)
	await _seconds(0.5)
	var seen := root.get_visible_rect().size
	var grown := root.size.x / seen.x
	print("       ventana de %s vista como %s: x%.2f" % [root.size, seen, grown])
	_check(Tablet.is_here() and seen.x >= Tablet.BASE.x and seen.y >= Tablet.BASE.y, "La ventana se amplia sin quedarse corta")
	var painting: Node2D = _app._painting
	_check(painting.canvas.is_equal_approx(seen) and painting.zoom == 1.0, "La obra mide lo que se ve")
	_app._set_land(true) # Con las herramientas del paisaje, la barra es la mas ancha
	await _seconds(0.3)
	var bar: Rect2 = _app._toolbar.get_global_rect()
	_check(Rect2(Vector2.ZERO, seen).encloses(bar), "La barra cabe entera (%.0f de %.0f)" % [bar.size.x, seen.x])
	_app._set_land(false)

	await _check_hidden()
	var meter: Diagnostics = _app._meter
	_check(meter != null, "El medidor esta puesto")
	var canvas_before: Vector2 = painting.canvas
	await _check_finger(meter)
	meter.paint_few()
	await _seconds(2.6)
	_check(painting.strokes.size() == 5, "Un toque pone un dibujo normal (%d trazos)" % painting.strokes.size())
	await _shot("normal")
	_app.clear()
	for skin: Array in [[Papers.SHEET, "papel"], [Papers.STARS, "noche"]]:
		painting.show_paper(skin[0], 0, Vector2.ZERO, true)
		for load in 2:
			meter.fill_canvas()
			var limit := Time.get_ticks_msec() + 8000
			while meter._to_paint > 0 and Time.get_ticks_msec() < limit:
				await process_frame
		await _seconds(2.6)
		await _shot("%s_x1" % skin[1])
		for i in 2: # x1.5 y la de la pantalla, si es otra
			meter._next_sharpness()
			await _seconds(2.6)
			await _shot("%s_%s" % [skin[1], painting.background.pixels().x])
		while painting.background.pixel_ratio != 1.0:
			meter._next_sharpness()
	_check(painting.strokes.size() == 128, "El lienzo se carga con 128 trazos (%d)" % painting.strokes.size())
	_check(painting.pool.layers.size() == 12, "en 12 capas (%d)" % painting.pool.layers.size())
	_check(painting.canvas == canvas_before, "Cambiar la nitidez no cambia la obra")
	meter.fill_canvas()
	await _seconds(0.3)
	_check(painting.strokes.size() == 128, "Lleno, no se pone ninguno mas")
	var sound: Dictionary = _app.get_node("AudioBridge").read_meter()
	_check(sound.load > 0.0 and sound.worst >= sound.load and sound.voices > 0, "El audio se mide con lo que suena")
	_app.queue_free()
	await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_tablet.cfg"))
	print("\n%s (%d fallos)" % ["TODO CORRECTO" if _failures == 0 else "HAY FALLOS", _failures])
	quit(1 if _failures > 0 else 0)


## El medidor arranca apagado, sale y se va con F3 o manteniendo pulsado el contador, y no deja nada cambiado. Acaba puesto.
func _check_hidden() -> void:
	var asked := "--diagnostico" in OS.get_cmdline_user_args()
	_check((_app._meter != null) == asked, "El medidor solo sale al arrancar si se pide")
	if asked:
		_app.toggle_meter()
	await _seconds(0.2)
	_check(_meters() == 0, "Quitado, no queda nada de el")
	var counter: Control = _app._toolbar._count_label
	var at: Vector2 = counter.get_global_rect().get_center()
	await _hold(at, 0.3)
	_check(_meters() == 0, "  un toque corto en el contador no lo saca")
	await _hold(at, 1.8)
	_check(_meters() == 1, "  y mantenerlo pulsado, si")
	_app._meter._next_sharpness()
	_app._stylus.finger_by_speed = false
	for wanted in 2:
		var key := InputEventKey.new()
		key.keycode = KEY_F3
		key.pressed = true
		root.push_input(key)
		await _seconds(0.2)
		_check(_meters() == wanted, "  F3 lo %s" % ("saca" if wanted else "quita"))
		if wanted == 0:
			_check(_app._painting.background.pixel_ratio == 1.0 and _app._stylus.finger_by_speed, "  y deja la nitidez y el dedo como estaban")
	_check(_app._painting.strokes.is_empty(), "  sin pintar nada en el lienzo")


func _meters() -> int:
	return _app.get_children().filter(func(child: Node) -> bool: return child is Diagnostics).size()


func _hold(at: Vector2, time: float) -> void:
	for down in [true, false]:
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = down
		press.position = at
		press.global_position = at
		root.push_input(press, true)
		await _seconds(time if down else 0.1)


## Lo que manda el dedo sale tal cual, y con «velocidad», la app usa otra cosa.
func _check_finger(meter: Diagnostics) -> void:
	for by_speed: bool in [true, false]:
		if not by_speed:
			meter._by_speed.pressed.emit()
		var from := Vector2(300, 400)
		_touch(from, true)
		for i in range(1, 21):
			var event := InputEventScreenDrag.new()
			event.position = from + Vector2(8 * i, 0)
			event.pressure = 0.4
			root.push_input(event, true)
			await process_frame
		await _seconds(0.2)
		_check("0.400" in meter._touch_label.text, "Sin levantar el dedo ya se lee su presion")
		_touch(from + Vector2(160, 0), false)
		await _seconds(0.2)
		var told: Diagnostics.Contact = meter._contact
		_check(told.kind == "dedo 0" and told.values.size() == 1 and is_equal_approx(told.most, 0.4) and told.samples == 20 and "0.400" in meter._touch_label.text,
				"El medidor dice la presion del dedo: %s" % meter._touch_label.text)
		_touch(meter._sharpen.get_global_rect().get_center(), true) # Tocar un botón no la borra
		_touch(meter._sharpen.get_global_rect().get_center(), false)
		await _seconds(0.2)
		_check("0.400" in meter._touch_label.text, "  y sigue a la vista despues de tocar un boton")
		_check((told.used.y - told.used.x > 0.05) == by_speed, "  y la app usa %s" % ("la velocidad" if by_speed else "la que llega"))
	meter._by_speed.pressed.emit()
	_app.clear()
	await _seconds(0.5)


func _touch(at: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.position = at
	event.pressed = pressed
	root.push_input(event, true)


func _shot(name: String) -> void:
	if _shots.is_empty() or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(_shots.path_join("tablet_%s.png" % name))


func _seconds(time: float) -> void:
	await create_timer(time).timeout


func _check(ok: bool, label: String) -> void:
	print("[%s] %s" % [" OK " if ok else "FALLO", label])
	if not ok:
		_failures += 1
