extends CanvasLayer
## Medidor para desarrollar, apagado de serie: sale y se va con F3 o manteniendo pulsado el contador de trazos de la barra.
## Fotogramas, CPU, GPU, audio y dedo: cada dos segundos lo enseña arriba a la izquierda y lo escribe en el registro (`adb logcat -s godot`), en una línea que empieza por MEDIDA; cada toque, en otra que
## empieza por TOQUE. Con sus botones se carga el lienzo, para no pintar 128 trazos a mano, y se cambian la resolución de las hojas,
## el búfer de audio y de dónde sale la presión del dedo. «Perfil» mide por separado cada parte del papel (profile.gd) y enseña
## el resultado. Solo mira: sin él, todo es igual.

const Painting := preload("res://scripts/painting.gd")
const Brushes := preload("res://scripts/brushes.gd")
const StylusInput := preload("res://scripts/stylus_input.gd")
const Profile := preload("res://scripts/profile.gd")

const EVERY := 2.0 # s entre dos lecturas
const LOAD := 32 # Trazos que pone cada toque
const FEW := 5 # Los de un dibujo normal, repartidos por el lienzo
const PER_FRAME := 2
const MARGIN := 10.0
const CELESTA := 4 # Su papel. Sin ella, el reparto le guardaría una de las 12 capas
const PIGMENTS := 15
const TELL_TOUCH := 0.15 # s entre dos avisos del mismo toque

## Un contacto, tal como llega del sistema, y lo que la app ha entendido.
class Contact:
	var kind := ""
	var device := 0
	var last := 0.0 # Presión
	var least := INF
	var most := -INF
	var values := {} # Las distintas: con una sola, la pantalla no mide lo que se aprieta
	var tilt := Vector2.ZERO
	var samples := 0
	var used := Vector2(INF, -INF) # La que ha usado la app
	var speeds := PackedFloat32Array() # px/s, una por fotograma

	func _to_string() -> String:
		if samples == 0:
			return "%s, sin moverse: no llega ninguna presión" % kind
		var sorted := speeds.duplicate()
		sorted.sort()
		var speed := func(part: float) -> float: return sorted[int(part * (sorted.size() - 1))] if not sorted.is_empty() else 0.0
		return "%s, device %d: presión %.3f (de %.3f a %.3f, %d valores en %d muestras), inclinación (%.2f, %.2f); la app usa de %.2f a %.2f; velocidad %.0f, %.0f y %.0f" % [
				kind, device, last, least, most, values.size(), samples, tilt.x, tilt.y, used.x, used.y, speed.call(0.1), speed.call(0.5), speed.call(0.9)] # La lenta, la media y la rápida

var _painting: Painting
var _audio: Node
var _stylus: StylusInput
var _ready_to_paint: Callable # Si ya se ha entrado en el lienzo
var _start_music: Callable
var _label := Label.new()
var _buttons := HBoxContainer.new()
var _sharpen := Button.new()
var _last := 0
var _spent := PackedFloat32Array() # ms de cada fotograma desde la última lectura
var _began := 0 # Cuándo ha empezado el paso de este fotograma
var _steps := 0.0 # ms sumados: lo que tardan los guiones
var _drawing := 0 # Cuándo ha empezado a dibujarse
var _draws := 0.0 # ms sumados del dibujo entero, también lo que se espera a la GPU
var _gpu := Vector2.ZERO # ms sumados y fotogramas en los que la GPU los ha dicho
var _contact: Contact # El de ahora o el último
var _moved: Contact # El último que se ha movido: se queda a la vista, aunque después se toque un botón
var _touch_label := Label.new()
var _touch_told := 0.0
var _by_speed := Button.new()
var _buffer := Button.new()
var _is_tuned := true
var _to_paint := 0
var _few_to_paint := 0
var _profile := Profile.new()
var _result := PanelContainer.new() # Lo que ha dado el perfil, hasta que se cierra
var _result_text := Label.new()


func setup(painting: Painting, audio: Node, stylus: StylusInput, ready_to_paint: Callable, start_music: Callable) -> void:
	_painting = painting
	_audio = audio
	_stylus = stylus
	_ready_to_paint = ready_to_paint
	_start_music = start_music


func _ready() -> void:
	layer = 3 # Por encima de la barra
	var column := VBoxContainer.new()
	column.position = Vector2(MARGIN, MARGIN)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(column)
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0, 0, 0, 0.5)
	back.set_content_margin_all(5.0)
	back.set_corner_radius_all(6)
	for label: Label in [_label, _touch_label]:
		label.add_theme_font_size_override("font_size", 12)
		label.add_theme_color_override("font_color", Color(1, 1, 1, 0.85))
		label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
		label.add_theme_constant_override("outline_size", 4)
		label.add_theme_stylebox_override("normal", back)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(label)
	_touch_label.text = "toque: ninguno todavía"
	_buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_buttons)
	var fill := Button.new()
	fill.text = "+%d trazos" % LOAD
	fill.pressed.connect(fill_canvas)
	var few := Button.new()
	few.text = "+%d normales" % FEW
	few.pressed.connect(paint_few)
	_sharpen.pressed.connect(_next_sharpness)
	_by_speed.pressed.connect(func() -> void:
			_stylus.finger_by_speed = not _stylus.finger_by_speed
			_show_choices())
	_buffer.pressed.connect(func() -> void:
			_is_tuned = not _is_tuned
			_audio.set_buffer_tuning(_is_tuned)
			_show_choices())
	_buffer.visible = false # Hasta saber que esta salida se puede ajustar
	var profile := Button.new()
	profile.text = "Perfil"
	profile.pressed.connect(func() -> void:
			_label.text = "Perfil: unos 5 minutos. No toques la pantalla; al acabar sale aquí el resultado."
			await get_tree().create_timer(2.0).timeout # Para poder leerlo: mientras mide, no se ve nada de esto
			_profile.run())
	for button: Button in [few, fill, _sharpen, _by_speed, _buffer, profile]:
		button.custom_minimum_size = Vector2(96, 36)
		button.focus_mode = Control.FOCUS_NONE
		button.modulate.a = 0.9
		_buttons.add_child(button)
	_profile.setup(get_parent(), self, _painting)
	_profile.finished.connect(_show_result)
	add_child(_profile)
	_build_result(back)
	_show_sharpness()
	_show_choices()
	for stage in _stages():
		RenderingServer.viewport_set_measure_render_time(stage, true)
	_audio.set_metering(true)
	get_tree().process_frame.connect(func() -> void: _began = Time.get_ticks_usec())
	RenderingServer.frame_pre_draw.connect(func() -> void: _drawing = Time.get_ticks_usec())
	RenderingServer.frame_post_draw.connect(func() -> void: _draws += (Time.get_ticks_usec() - _drawing) * 0.001)
	_last = Time.get_ticks_usec()
	print("MEDIDA inicio: ", OS.get_model_name(), ", ", OS.get_name(), " ", OS.get_version(), ", ", RenderingServer.get_video_adapter_name(),
			", pantalla ", DisplayServer.screen_get_size(), " a ", DisplayServer.screen_get_refresh_rate(), " Hz, ", DisplayServer.screen_get_dpi(), " ppp")


## Mientras corre el perfil no se puede quitar.
func is_busy() -> bool:
	return _profile.is_running


## Se va y deja todo como estaba de serie.
func close() -> void:
	_audio.set_metering(false)
	_audio.set_buffer_tuning(true)
	_stylus.finger_by_speed = true
	_painting.background.pixel_ratio = 1.0
	for stage in _stages():
		RenderingServer.viewport_set_measure_render_time(stage, false)
	queue_free()


func _input(event: InputEvent) -> void:
	if event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if event is InputEventScreenTouch or (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT):
		if event.pressed and (_contact == null or not _stylus.current.is_down): # Los demás dedos no cuentan
			_contact = Contact.new()
			_contact.kind = "dedo %d" % event.index if event is InputEventScreenTouch else "lápiz o ratón"
			_contact.device = event.device
			_touch_told = 0.0
		elif not event.pressed and _contact != null:
			print("TOQUE ", _contact)
			_touch_told = 0.0
	elif _contact != null and (event is InputEventScreenDrag or (event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT)):
		_contact.last = event.pressure
		_contact.least = minf(_contact.least, event.pressure)
		_contact.most = maxf(_contact.most, event.pressure)
		_contact.values[snappedf(event.pressure, 0.001)] = true
		_contact.tilt = event.tilt
		_contact.samples += 1
		_moved = _contact


func _process(delta: float) -> void:
	if _stylus.current.is_down and _contact != null:
		_contact.used = Vector2(minf(_contact.used.x, _stylus.current.pressure), maxf(_contact.used.y, _stylus.current.pressure))
		_contact.speeds.append(_stylus.current.velocity.length())
	_touch_told -= delta
	if _contact != null and _touch_told <= 0.0:
		_touch_told = TELL_TOUCH if _stylus.current.is_down else INF
		_touch_label.text = "toque: %s" % (_contact if _moved == null or _stylus.current.is_down else _moved)
	var now := Time.get_ticks_usec() # `delta` puede venir suavizado
	_spent.append((now - _last) * 0.001)
	_last = now
	_steps += (now - _began) * 0.001 # Este nodo es el último de la app: lo demás ya ha hecho su paso
	var gpu := 0.0
	var stages := _stages()
	for i in stages.size():
		if i == 0 or _painting.background.is_night():
			gpu += RenderingServer.viewport_get_measured_render_time_gpu(stages[i])
	if gpu > 0.0:
		_gpu += Vector2(gpu, 1.0)
	_buttons.visible = _ready_to_paint.call()
	for i in PER_FRAME:
		if _to_paint > 0 and _buttons.visible:
			_to_paint -= 1
			_paint_one()
		elif _few_to_paint > 0 and _buttons.visible:
			_few_to_paint -= 1
			_paint_one(true)
	var whole := 0.0
	for one in _spent:
		whole += one
	if whole >= EVERY * 1000.0:
		_tell(whole)


func _stages() -> Array[RID]:
	return [get_tree().root.get_viewport_rid(), _painting.background.night_stage.get_viewport_rid()]


func _tell(whole: float) -> void:
	_spent.sort()
	var sound: Dictionary = _audio.read_meter()
	var cuts := "?" if sound.cuts < 0 else str(sound.cuts)
	var latency := "?" if sound.latency_ms < 0.0 else "%.0f ms" % sound.latency_ms
	var background := _painting.background
	var middle := _spent[floori(0.5 * _spent.size())]
	var lines := PackedStringArray([
		"%.0f fps, mediana %.1f, p95 %.1f, peor %.1f ms" % [1000.0 * _spent.size() / whole, middle, _spent[floori(0.95 * _spent.size())], _spent[-1]],
		"paso %.1f ms, dibujo con su espera %.1f ms, GPU %s" % [_steps / _spent.size(), _draws / _spent.size(), "%.1f ms" % (_gpu.x / _gpu.y) if _gpu.y > 0.0 else "?"],
		"audio %.0f %%, peor bloque %.0f %%, tarde %d de %d, cortes %s, latencia %s" % [100.0 * sound.load, 100.0 * sound.worst, sound.late, sound.blocks, cuts, latency],
		"%s a %d Hz (motor, %d), %s" % [sound.backend, sound.device_rate, sound.rate, _tell_buffer(sound)],
		"%d trazos, %d capas, %d voces, %s, hojas %d x %d" % [_painting.strokes.size(), _painting.pool.layers.size(), sound.voices,
				("noche" if background.is_night() else "papel") + ("" if background.wave == 1.0 else ", cambiando"), background.pixels().x, background.pixels().y],
	])
	_buffer.visible = sound.burst > 0
	_label.text = "\n".join(lines)
	print("MEDIDA ", " | ".join(lines))
	_spent.clear()
	_steps = 0.0
	_draws = 0.0
	_gpu = Vector2.ZERO


func _tell_buffer(sound: Dictionary) -> String:
	if sound.burst <= 0:
		return "%d x %d" % [sound.periods, sound.period]
	return "búfer %s de %d (%.0f ms; cabe hasta %d), ráfagas de %d, vía rápida %s, MMAP %s, exclusivo %s" % ["ajustado" if _is_tuned else "del sistema", sound.buffer,
			1000.0 * sound.buffer / sound.device_rate, sound.capacity, sound.burst, "sí" if sound.low_latency else "no",
			"?" if sound.mapped < 0 else ("sí" if sound.mapped == 1 else "no"), "sí" if sound.exclusive else "no"]


func _show_choices() -> void:
	_by_speed.text = "Dedo: velocidad" if _stylus.finger_by_speed else "Dedo: como llega"
	_buffer.text = "Búfer: ajustado" if _is_tuned else "Búfer: sistema"


# --- El perfil --------------------------------------------------------------------


func _build_result(back: StyleBox) -> void:
	_result.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, roundi(MARGIN))
	var dark: StyleBoxFlat = back.duplicate()
	dark.bg_color.a = 0.9
	_result.add_theme_stylebox_override("panel", dark)
	_result.visible = false
	add_child(_result)
	var column := VBoxContainer.new()
	_result.add_child(column)
	var close := Button.new()
	close.text = "Cerrar"
	close.custom_minimum_size = Vector2(96, 36)
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(func() -> void: _result.visible = false)
	column.add_child(close)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var even := SystemFont.new() # Todas las letras igual de anchas: son columnas
	even.font_names = PackedStringArray(["Consolas", "monospace"])
	_result_text.add_theme_font_override("font", even)
	_result_text.add_theme_font_size_override("font_size", 11)
	_result_text.mouse_filter = Control.MOUSE_FILTER_PASS
	scroll.add_child(_result_text)


func _show_result() -> void:
	_result_text.text = "\n".join(_profile.report)
	_result.visible = true


# --- Cargar el lienzo -------------------------------------------------------------


func fill_canvas() -> void:
	_start_music.call()
	_to_paint += mini(LOAD, Painting.MAX_STROKES - _painting.strokes.size() - _to_paint - _few_to_paint)


func paint_few() -> void:
	_start_music.call()
	_few_to_paint += mini(FEW, Painting.MAX_STROKES - _painting.strokes.size() - _to_paint - _few_to_paint)


## Trazos de los cinco instrumentos repartidos en doce capas, y uno de cada cuatro con los tres matices: la carga con la que
## se mide en el PC (`--only=coste`). Con `spread`, los mismos sin amontonar, como en un dibujo de verdad.
func _paint_one(spread := false) -> void:
	if _painting.is_drawing() or _painting.erasing or _painting.shading != null: # Hay un dedo pintando: después
		if spread:
			_few_to_paint += 1
		else:
			_to_paint += 1
		return
	var i := _painting.strokes.size()
	var brush := i % 4
	var unit := _painting.canvas / Vector2(1152, 648)
	var from := Vector2(80 + 330 * (i % 3), 60 + 4 * (i % 128))
	if spread:
		@warning_ignore("integer_division")
		from = Vector2(80 + 330 * (i % 3), 250 + 55 * (i / 3 % 6))
	var to := from + Vector2(300, 20)
	var pigment := Brushes.HOME_PIGMENT[brush]
	while i % 8 == 7 and Brushes.role_of(brush, pigment) != CELESTA:
		pigment = (pigment + 1) % PIGMENTS
	if not _painting.begin_stroke(brush, pigment, Brushes.Nib.NORMAL, 1, from * unit, 0.5):
		_to_paint = 0
		return
	for step in range(1, 31):
		_painting.extend_to(from.lerp(to, step / 30.0) * unit, 0.5)
	_painting.finish_drawing()
	@warning_ignore("integer_division")
	if i % 4 != (i / 4) % 4:
		return
	for kind in 3:
		_painting.begin_shade(kind, false, from * unit, 0.7, 30.0)
		_painting.shade_to(to * unit, 0.7, 30.0)
		_painting.end_shade()


# --- Resolución -------------------------------------------------------------------


## Las hojas del fondo, el paisaje y la luz se calculan a un píxel por unidad y se amplían; con más, se ven más nítidas y cuestan más.
func _choices() -> Array[float]:
	var window := get_window()
	return [1.0, 1.5, maxf(window.size.x / window.get_visible_rect().size.x, 1.0)]


func _next_sharpness() -> void:
	var background := _painting.background
	for choice in _choices():
		if choice > background.pixel_ratio + 0.01:
			background.pixel_ratio = choice
			_show_sharpness()
			return
	background.pixel_ratio = 1.0
	_show_sharpness()


func _show_sharpness() -> void:
	_sharpen.text = "Nitidez x%.1f" % _painting.background.pixel_ratio
