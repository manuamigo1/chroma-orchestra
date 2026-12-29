extends CanvasLayer
## Medidor discreto para la prueba en la tablet: fotogramas, CPU, GPU, audio y dedo. Cada dos segundos lo enseña arriba a la
## izquierda y lo escribe en el registro (`adb logcat -s godot`), en una línea que empieza por MEDIDA. Con sus botones se
## carga el lienzo, para no pintar 128 trazos a mano, y se cambia la resolución de las hojas. Solo mira: sin él, todo es igual.

const Painting := preload("res://scripts/painting.gd")
const Brushes := preload("res://scripts/brushes.gd")

const EVERY := 2.0 # s entre dos lecturas
const LOAD := 32 # Trazos que pone cada toque
const PER_FRAME := 2
const MARGIN := 10.0
const CELESTA := 4 # Su papel. Sin ella, el reparto le guardaría una de las 12 capas
const PIGMENTS := 15

var _painting: Painting
var _audio: Node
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
var _touch := Vector2(INF, -INF) # Presión mínima y máxima que ha mandado el dedo
var _touches := 0
var _to_paint := 0


func setup(painting: Painting, audio: Node, ready_to_paint: Callable, start_music: Callable) -> void:
	_painting = painting
	_audio = audio
	_ready_to_paint = ready_to_paint
	_start_music = start_music


func _ready() -> void:
	layer = 3 # Por encima de la barra
	var column := VBoxContainer.new()
	column.position = Vector2(MARGIN, MARGIN)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(column)
	_label.add_theme_font_size_override("font_size", 12)
	_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.85))
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	_label.add_theme_constant_override("outline_size", 4)
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0, 0, 0, 0.5)
	back.set_content_margin_all(5.0)
	back.set_corner_radius_all(6)
	_label.add_theme_stylebox_override("normal", back)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_label)
	_buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_buttons)
	var fill := Button.new()
	fill.text = "+%d trazos" % LOAD
	fill.pressed.connect(fill_canvas)
	_sharpen.pressed.connect(_next_sharpness)
	for button: Button in [fill, _sharpen]:
		button.custom_minimum_size = Vector2(96, 36)
		button.focus_mode = Control.FOCUS_NONE
		button.modulate.a = 0.9
		_buttons.add_child(button)
	_show_sharpness()
	for stage in _stages():
		RenderingServer.viewport_set_measure_render_time(stage, true)
	_audio.set_metering(true)
	get_tree().process_frame.connect(func() -> void: _began = Time.get_ticks_usec())
	RenderingServer.frame_pre_draw.connect(func() -> void: _drawing = Time.get_ticks_usec())
	RenderingServer.frame_post_draw.connect(func() -> void: _draws += (Time.get_ticks_usec() - _drawing) * 0.001)
	_last = Time.get_ticks_usec()
	print("MEDIDA inicio: ", OS.get_model_name(), ", ", OS.get_name(), " ", OS.get_version(), ", ", RenderingServer.get_video_adapter_name(),
			", pantalla ", DisplayServer.screen_get_size(), " a ", DisplayServer.screen_get_refresh_rate(), " Hz, ", DisplayServer.screen_get_dpi(), " ppp")


func _input(event: InputEvent) -> void:
	if event is InputEventScreenDrag:
		_touch = Vector2(minf(_touch.x, event.pressure), maxf(_touch.y, event.pressure))
		_touches += 1


func _process(_delta: float) -> void:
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
		"%s, %d x %d a %d Hz (motor, %d)" % [sound.backend, sound.periods, sound.period, sound.device_rate, sound.rate],
		"%d trazos, %d capas, %d voces, %s, hojas %d x %d" % [_painting.strokes.size(), _painting.pool.layers.size(), sound.voices,
				"noche" if background.is_night() else "papel", background.pixels().x, background.pixels().y],
		"dedo: %s" % ("nada" if _touches == 0 else "presión %.2f a %.2f, %d muestras" % [_touch.x, _touch.y, _touches]),
	])
	_label.text = "\n".join(lines)
	print("MEDIDA ", " | ".join(lines))
	_spent.clear()
	_steps = 0.0
	_draws = 0.0
	_gpu = Vector2.ZERO
	_touch = Vector2(INF, -INF)
	_touches = 0


# --- Cargar el lienzo -------------------------------------------------------------


func fill_canvas() -> void:
	_start_music.call()
	_to_paint += mini(LOAD, Painting.MAX_STROKES - _painting.strokes.size() - _to_paint)


## Trazos de los cinco instrumentos repartidos en doce capas, y uno de cada cuatro con los tres matices: la carga con la que
## se mide en el PC (`--only=coste`).
func _paint_one() -> void:
	if _painting.is_drawing() or _painting.erasing or _painting.shading != null:
		_to_paint += 1 # Hay un dedo pintando: después
		return
	var i := _painting.strokes.size()
	var brush := i % 4
	var unit := _painting.canvas / Vector2(1152, 648)
	var from := Vector2(80 + 330 * (i % 3), 60 + 4 * (i % 128))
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
