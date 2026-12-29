extends Node
## Cuánto cuesta en la GPU cada parte del papel (Slice 22c). Solo en el APK de pruebas, desde el botón «Perfil» del medidor
## (diagnostics.gd). Quita y pone cada parte desde fuera: con el perfil parado, la app no hace nada distinto.
##
## La GPU de una tablet cambia de velocidad según lo que se le pide, y no deja leer a cuál va. Por eso:
##   - sin sincronía vertical y con un patrón, una carga fija, para que vaya siempre a tope y la CPU nunca la haga esperar. Lo que cuesta una parte es lo que
##     alarga el fotograma. Al lado va lo que la gráfica le apunta al lienzo, que a veces incluye algo de otra ventana: si las dos
##     cifras coinciden, no hay duda;
##   - cada caso se resta de su base en la misma vuelta, y hay varias, de ida y de vuelta. Se da la mediana y entre qué valores
##     ha estado. Si el patrón de un caso no tarda lo de siempre, sale marcado con «!».

const Painting := preload("res://scripts/painting.gd")
const Papers := preload("res://scripts/papers.gd")
const Brushes := preload("res://scripts/brushes.gd")
const Shades := preload("res://scripts/shades.gd")
const StrokeShades := preload("res://scripts/stroke_shades.gd")
const Tablet := preload("res://scripts/tablet.gd")

const FEW := 9
const MANY := 20
const FULL := 128
const PATTERN := Vector2(6.0, 40.0) # ms: lo menos y lo más que puede tardar el patrón
const AHEAD := 1.3 # Lo que tarda, en veces lo que gasta la CPU en un fotograma: así manda siempre la GPU
const PATTERN_SIDE := 512
const OFF := 0.06 # Lo que puede apartarse un patrón de lo de siempre, por arriba o por abajo
const SETTLE := 0.3 # s que se dejan pasar tras cada cambio
const SETTLE_FRAMES := 6 # y fotogramas: lo que dice la GPU llega con dos o tres de retraso
const FILE := "perfil_papel.txt"

## Lo que hay a la vista. Cada caso cambia algo de esto.
const NORMAL := {
	paper = Papers.SHEET,
	day = "", # La hoja: "", como en la app; "lisa", un solo color; "no", sin ella
	count = 0, # Trazos a la vista
	ink = "", # Como en la app o "lisa": la misma malla, sin calcular nada
	medium = -1, # Solo los de este material (Brushes.MEDIUM)
	shades = "", # "", sin matices; "reales", uno de cada cinco trazos con los tres, como en el 22b; "todos"
	pieces = ["agua", "eco", "brisa"],
	scale = 0.0, # Píxeles por unidad a los que se pinta la ventana entera; 0, los de la pantalla
	sharpness = 1.0, # La «Nitidez» del medidor
	bar = false,
	kept = false, # Una imagen del tamaño de la pantalla encima: lo que costaría tener los trazos ya pintados
}

## Nombre, qué cambia y de qué caso se resta. Las bases van sin nombre de otra.
const EMPTY := "papel vacío"
const TWENTY := "20 trazos"
const NOTHING := "nada"
const MAIN: Array[Array] = [
	[NOTHING, {day = "no"}, ""],
	["hoja lisa", {day = "lisa"}, NOTHING],
	[EMPTY, {}, NOTHING],
	["Niebla", {paper = Papers.MIST}, NOTHING],
	["Jardín", {paper = Papers.GARDEN}, NOTHING],
	["Colinas", {paper = Papers.HILLS}, NOTHING],
	["Confeti", {paper = Papers.CONFETTI}, NOTHING],
	["barra de la app", {bar = true}, EMPTY],
	["papel vacío, nitidez 1,5", {sharpness = 1.5}, EMPTY],
	["imagen guardada encima", {kept = true}, EMPTY],
	["9 trazos", {count = FEW}, EMPTY],
	[TWENTY, {count = MANY}, EMPTY],
	["20, tinta lisa", {count = MANY, ink = "lisa"}, EMPTY],
	["5 de carbón", {count = MANY, medium = 0}, EMPTY],
	["5 de acuarela", {count = MANY, medium = 1}, EMPTY],
	["5 de lápiz", {count = MANY, medium = 3}, EMPTY],
	["5 de gotas", {count = MANY, medium = 4}, EMPTY],
	["9, matices en 1 de cada 5", {count = FEW, shades = "reales"}, "9 trazos"],
	["20, matices en 1 de cada 5", {count = MANY, shades = "reales"}, TWENTY],
	["20, los 20 con Agua", {count = MANY, shades = "todos", pieces = ["agua"]}, TWENTY],
	["20, los 20 con Eco", {count = MANY, shades = "todos", pieces = ["eco"]}, TWENTY],
	["20, los 20 con Brisa", {count = MANY, shades = "todos", pieces = ["brisa"]}, TWENTY],
	["20, los 20 con los tres", {count = MANY, shades = "todos"}, TWENTY],
	["20 con matices, nitidez 1,5", {count = MANY, shades = "reales", sharpness = 1.5}, NOTHING],
	["20 con matices, resolución de pantalla", {count = MANY, shades = "reales"}, NOTHING],
	["20 con matices, resolución 1,5", {count = MANY, shades = "reales", scale = 1.5}, NOTHING],
	["20 con matices, resolución 1", {count = MANY, shades = "reales", scale = 1.0}, NOTHING],
	["Colinas y barra, 5 con matices", {paper = Papers.HILLS, bar = true, count = 5, shades = "reales"}, NOTHING],
	["Colinas y barra, 10 con matices", {paper = Papers.HILLS, bar = true, count = 10, shades = "reales"}, NOTHING],
	["Colinas y barra, 20 con matices", {paper = Papers.HILLS, bar = true, count = MANY, shades = "reales"}, NOTHING],
]
const HEAVY: Array[Array] = [
	[NOTHING, {day = "no"}, ""],
	[EMPTY, {}, NOTHING],
	["noche vacía", {paper = Papers.STARS}, NOTHING],
	["noche, 20 con matices", {paper = Papers.STARS, count = MANY, shades = "reales"}, NOTHING],
	["noche, 20 con matices, nitidez 1,5", {paper = Papers.STARS, count = MANY, shades = "reales", sharpness = 1.5}, NOTHING],
	["papel, 128 sin matices", {count = FULL}, NOTHING],
	["papel, 128 con matices", {count = FULL, shades = "reales"}, NOTHING],
	["papel, 128 con matices, nitidez 1,5", {count = FULL, shades = "reales", sharpness = 1.5}, NOTHING],
	["noche, 128 con matices", {paper = Papers.STARS, count = FULL, shades = "reales"}, NOTHING],
	["noche, 128 con matices, nitidez 1,5", {paper = Papers.STARS, count = FULL, shades = "reales", sharpness = 1.5}, NOTHING],
]
## Como se usa de verdad: con sincronía, sin patrón y con la barra. Va lo primero y de menos a más, y acaba como empieza: si el sistema
## ha bajado la pantalla a 30 Hz a mitad, el último no vuelve a lo del primero.
const REAL: Array[Array] = [
	["Colinas vacío", {}],
	["Colinas, 5 con matices", {count = 5, shades = "reales"}],
	["Colinas, 10 con matices", {count = 10, shades = "reales"}],
	["Colinas, 20 con matices", {count = MANY, shades = "reales"}],
	["noche, 20 con matices", {paper = Papers.STARS, count = MANY, shades = "reales"}],
	["Colinas vacío, otra vez", {}],
]

signal finished

## Lo que ha dado un caso en una vuelta: medianas, en ms.
class Taken:
	var frame := 0.0
	var worst := 0.0 # El que solo pasan 5 de cada 100
	var fps := 0.0
	var gpu := 0.0 # Lo que la gráfica le apunta al lienzo
	var pattern := 0.0

var rounds := 3
var watch := 1.2 # s que se mira cada caso
var folder := "" ## Dónde deja el resultado
var is_running := false
var report := PackedStringArray()

var _app: Node2D
var _meter: CanvasLayer
var _painting: Painting
var _pattern: SubViewport
var _paper := {} # Lo que se ve al empezar, para dejarlo igual
var _plain_inks := {} # La tinta lisa, por material
var _plain_day := ColorRect.new()
var _real := {} # Los trazos a los que el medidor les ha puesto matices
var _kept := CanvasLayer.new()
var _scaled := false
var _started := 0
var _wanted := 0.0 # ms que se ha querido que tarde el patrón
var _cpu := 0.0 # ms por fotograma sin nada que haga esperar a la GPU


func setup(app: Node2D, meter: CanvasLayer, painting: Painting) -> void:
	_app = app
	_meter = meter
	_painting = painting
	folder = Tablet.save_folder(OS.SYSTEM_DIR_DOCUMENTS) if OS.has_feature("mobile") else "user://"


## Guarda la obra que haya, trabaja en un lienzo nuevo que no se guarda y al acabar deja otro en blanco.
func run() -> void:
	if is_running or not _app._start_anew():
		return
	is_running = true
	_started = Time.get_ticks_msec()
	report.clear()
	_real.clear()
	var keeper: Node = _app._keeper
	var works: String = keeper.folder
	keeper.folder = ""
	var background := _painting.background
	_paper = {paper = background.paper, tint = background.tint, sharpness = background.pixel_ratio}
	_app._stylus.set_process_unhandled_input(false)
	background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
	await _paint(MANY)
	for i in _painting.strokes.size():
		if not _real.has(_painting.strokes[i]):
			var each := PackedFloat32Array()
			each.resize(_painting.strokes[i].points.size())
			each.fill(Shades.strength_at(0.7, _painting.strokes[i].FULL_PRESSURE))
			var all: Array[PackedFloat32Array] = [each, each, each]
			_painting.strokes[i].show_shades(all)
	_meter.visible = false
	_meter.set_process(false)
	await _seconds(1.0) # Que se seque la tinta y se rehagan las mallas
	_tell("%s, %s, pantalla %s; lienzo de %s" % [OS.get_model_name(), RenderingServer.get_video_adapter_name(), DisplayServer.screen_get_size(), _painting.canvas])
	await _see_real()

	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	await _add_pattern()
	_tell("")
	_tell("Sin sincronía: %s; CPU, %.1f ms por fotograma; patrón de %.1f ms (%d vueltas)" % [
			"sí" if DisplayServer.window_get_vsync_mode() == DisplayServer.VSYNC_DISABLED else "no se deja", _cpu, _wanted, _pattern.get_child(0).material.get_shader_parameter("laps")])
	await _compare("PARTES", MAIN, rounds, watch)
	_meter.set_process(true)
	_show(NORMAL)
	await _paint(FULL)
	_meter.set_process(false)
	await _seconds(1.0)
	await _compare("128 TRAZOS, PAPEL Y NOCHE", HEAVY, maxi(rounds - 1, 1), 2.0 * watch)
	_pattern.queue_free()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)

	_show(NORMAL)
	_app.get_node("UI").visible = true
	_app._start_anew() # Sin carpeta, no se guarda
	keeper.folder = works
	background.pixel_ratio = _paper.sharpness
	background.show_paper(_paper.paper, _paper.tint, Vector2.ZERO, true)
	for view: Node in _kept.get_children():
		view.queue_free()
	_app._stylus.set_process_unhandled_input(true)
	_meter.visible = true
	_meter.set_process(true)
	_tell("Ha tardado %.0f s" % ((Time.get_ticks_msec() - _started) * 0.001))
	_write()
	is_running = false
	finished.emit()


# --- Medir ------------------------------------------------------------------------


func _compare(title: String, cases: Array[Array], turns: int, time: float) -> void:
	for case in cases: # Una pasada sin medir: la primera vez que se usa un shader hay que compilarlo
		_show(NORMAL.merged(case[1], true))
		await _seconds(0.15, 3)
	var taken := {}
	for case in cases:
		taken[case[0]] = [] as Array[Taken]
	for turn in turns:
		var order := cases.duplicate()
		if turn % 2 == 1:
			order.reverse()
		for case: Array in order:
			_show(NORMAL.merged(case[1], true))
			await _seconds(SETTLE, SETTLE_FRAMES)
			taken[case[0]].append(await _take(time))
	var usual: Array[float] = []
	for name: String in taken:
		for one: Taken in taken[name]:
			usual.append(one.pattern)
	var steady := _middle(usual)
	_tell("")
	if steady > (1.0 + 2.0 * OFF) * _wanted:
		_tell("OJO: la GPU ha ido a %.0f %% de la velocidad de la calibración (patrón de %.1f ms en lugar de %.1f): los ms salen más altos" % [100.0 * _wanted / steady, steady, _wanted])
	_tell("%s (ms; %d vueltas; patrón, %.2f)" % [title, turns, steady])
	_tell("%s | añade al fotograma [de, a] | y a la GPU | sobre | fotograma | GPU | patrón" % "caso".rpad(42))
	for case in cases:
		var adds: Array[float] = []
		var drawn: Array[float] = []
		for turn in turns:
			adds.append(taken[case[0]][turn].frame - (taken[case[2]][turn].frame if case[2] != "" else 0.0))
			drawn.append(taken[case[0]][turn].gpu - (taken[case[2]][turn].gpu if case[2] != "" else 0.0))
		var each: Array = taken[case[0]]
		var patterns := _middle(each.map(func(one: Taken) -> float: return one.pattern))
		_tell("%s | %6.2f [%.2f, %.2f] | %6.2f | %s | %.2f | %.2f | %.2f%s" % [case[0].rpad(42), _middle(adds), adds.min(), adds.max(), _middle(drawn), case[2] if case[2] != "" else "-",
				_middle(each.map(func(one: Taken) -> float: return one.frame)), _middle(each.map(func(one: Taken) -> float: return one.gpu)), patterns,
				" !" if absf(patterns / maxf(steady, 0.01) - 1.0) > OFF else ""])


func _see_real() -> void:
	_tell("")
	_tell("COMO SE USA (con sincronía, sin patrón)")
	for case in REAL:
		_show(NORMAL.merged({paper = Papers.HILLS, bar = true}, true).merged(case[1], true))
		await _seconds(1.0) # Lo que tarda la GPU en elegir velocidad
		var one := await _take(2.5 * watch)
		_tell("%s | %3.0f fps | mediana %.1f ms, p95 %.1f | GPU %.1f | pantalla a %.0f Hz" % [case[0].rpad(42), one.fps, one.frame, one.worst, one.gpu, DisplayServer.screen_get_refresh_rate()])


func _take(time: float) -> Taken:
	var stages: Array[RID] = [get_tree().root.get_viewport_rid()]
	if _painting.background.is_night():
		stages.append(_painting.background.night_stage.get_viewport_rid())
	var frames: Array[float] = []
	var gpu: Array[float] = []
	var pattern: Array[float] = []
	var began := Time.get_ticks_usec()
	var last := began
	while last - began < time * 1.0e6 or frames.size() < 8:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		frames.append((now - last) * 0.001)
		last = now
		gpu.append(stages.reduce(func(sum: float, stage: RID) -> float: return sum + RenderingServer.viewport_get_measured_render_time_gpu(stage), 0.0))
		if is_instance_valid(_pattern):
			pattern.append(RenderingServer.viewport_get_measured_render_time_gpu(_pattern.get_viewport_rid()))
	var one := Taken.new()
	one.fps = 1.0e6 * frames.size() / (last - began)
	one.gpu = _middle(gpu)
	one.pattern = _middle(pattern)
	# De media, y no la mediana: sin sincronía, la cola de la pantalla puede repartir mal dos fotogramas seguidos.
	var sorted := frames.duplicate()
	sorted.sort()
	one.worst = sorted[floori(0.95 * (sorted.size() - 1))]
	one.frame = _middle(frames) if not is_instance_valid(_pattern) else _trimmed_mean(sorted)
	return one


## La media sin el 10 % de cada lado: un tirón del sistema no cuenta.
static func _trimmed_mean(sorted: Array[float]) -> float:
	var out := floori(0.1 * sorted.size())
	var kept := sorted.slice(out, sorted.size() - out)
	return kept.reduce(func(sum: float, one: float) -> float: return sum + one, 0.0) / kept.size()


static func _middle(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	@warning_ignore("integer_division")
	return sorted[sorted.size() / 2]


## Una carga fija, solo de cuentas, que ocupa la GPU siempre lo mismo.
func _add_pattern() -> void:
	_pattern = SubViewport.new()
	_pattern.size = Vector2i(PATTERN_SIDE, PATTERN_SIDE)
	_pattern.disable_3d = true
	_pattern.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var weight := ColorRect.new()
	weight.size = _pattern.size
	var paint := ShaderMaterial.new()
	paint.shader = Shader.new()
	paint.shader.code = "shader_type canvas_item; render_mode unshaded; uniform int laps = 200; void fragment() { float v = UV.x; for (int i = 0; i < laps; i++) { v = fract(sin(v * 12.9 + UV.y) * 43758.5); } COLOR = vec4(v); }"
	weight.material = paint
	_pattern.add_child(weight)
	add_child(_pattern)
	RenderingServer.viewport_set_measure_render_time(_pattern.get_viewport_rid(), true)
	paint.set_shader_parameter("laps", 1)
	_show(NORMAL.merged({count = MANY, ink = "lisa"}, true))
	await _seconds(0.7)
	_cpu = (await _take(1.0)).frame
	_show(NORMAL.merged({day = "no"}, true))
	_wanted = clampf(AHEAD * _cpu, PATTERN.x, PATTERN.y)
	var laps := 200
	for i in 4: # Al empezar, la GPU aún no va a tope
		paint.set_shader_parameter("laps", laps)
		await _seconds(0.7)
		var one := await _take(0.4)
		if one.pattern > 0.0:
			laps = clampi(roundi(laps * _wanted / one.pattern), 20, 200000)
	paint.set_shader_parameter("laps", laps)


func _seconds(time: float, frames := 1) -> void:
	var until := Time.get_ticks_usec() + time * 1.0e6
	var left := frames
	while left > 0 or Time.get_ticks_usec() < until:
		await get_tree().process_frame
		left -= 1


## Los pone el medidor: primero los de un dibujo normal y, hasta 128, los amontonados del 22a.
func _paint(count: int) -> void:
	while _painting.strokes.size() < count:
		if count == MANY:
			_meter.paint_few()
		else:
			_meter.fill_canvas()
		while _meter._to_paint > 0 or _meter._few_to_paint > 0:
			await get_tree().process_frame
	await get_tree().process_frame
	var before := 0 if count == MANY else MANY
	for i in range(before, _painting.strokes.size()):
		if not _painting.strokes[i].shades.is_empty():
			_real[_painting.strokes[i]] = true


# --- Quitar y poner ---------------------------------------------------------------


func _show(look: Dictionary) -> void:
	var background := _painting.background
	if background.pixel_ratio != look.sharpness:
		background.pixel_ratio = look.sharpness
	if background.paper != look.paper:
		background.show_paper(look.paper, 0, Vector2.ZERO, true)
	var day: ColorRect = background._day
	day.visible = look.day == "" and not background.is_covered
	_show_plain_day(day, look.day == "lisa")
	for i in _painting.strokes.size():
		var stroke := _painting.strokes[i]
		stroke.visible = i < look.count and (look.medium < 0 or stroke.medium == look.medium)
		if not stroke.visible:
			continue
		var ink := _painting.paints.ink(stroke.medium)
		stroke._ink.material = _plain_ink(ink) if look.ink == "lisa" else ink
		var halo: StrokeShades = stroke._halo
		halo.visible = look.shades == "todos" or look.shades == "reales" and _real.has(stroke)
		if not halo.visible:
			continue
		for piece: Array in [[[halo._wash], "agua"], [[halo._breeze], "brisa"], [halo._echoes, "eco"]]:
			for part: Node2D in piece[0]:
				if part != null:
					part.visible = piece[1] in look.pieces
	_app.get_node("UI").visible = look.bar
	_show_kept(look.kept)
	_scale_to(look.scale)


## La misma malla y la misma mezcla, sin calcular nada: lo que cuesta solo tocar esos píxeles.
func _plain_ink(ink: ShaderMaterial) -> ShaderMaterial:
	if not _plain_inks.has(ink):
		var code := ink.shader.code
		var paint: ShaderMaterial = ink.duplicate()
		paint.shader = Shader.new()
		paint.shader.code = code.substr(0, code.find("void fragment()")) + "void fragment() {\n\tCOLOR = vec4(%s);\n}\n" % ("1.0" if "blend_mul" in code else "0.0")
		_plain_inks[ink] = paint
	return _plain_inks[ink]


## Un solo color en el sitio de la hoja.
func _show_plain_day(day: ColorRect, wanted: bool) -> void:
	if wanted and not _plain_day.is_inside_tree():
		var paint := ShaderMaterial.new()
		paint.shader = Shader.new()
		paint.shader.code = "shader_type canvas_item; render_mode unshaded, blend_disabled; void fragment() { COLOR = vec4(0.93, 0.91, 0.86, 1.0); }"
		_plain_day.material = paint
		day.add_sibling(_plain_day)
	_plain_day.position = day.position
	_plain_day.size = day.size
	_plain_day.visible = wanted


## Una imagen con los trazos ya pintados, del tamaño de la pantalla: aquí da igual lo que lleve dentro, cuesta lo mismo.
func _show_kept(wanted: bool) -> void:
	if wanted and _kept.get_child_count() == 0:
		if not _kept.is_inside_tree():
			_kept.layer = 1
			add_child(_kept)
		var stage := SubViewport.new()
		stage.disable_3d = true
		stage.transparent_bg = true
		stage.size = get_window().size
		stage.render_target_update_mode = SubViewport.UPDATE_ONCE
		var spot := ColorRect.new()
		spot.size = 0.1 * stage.size
		spot.color = Color(0.2, 0.3, 0.5, 0.5)
		stage.add_child(spot)
		_kept.add_child(stage)
		var view := TextureRect.new()
		view.texture = stage.get_texture()
		view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		view.size = get_window().get_visible_rect().size
		_kept.add_child(view)
	_kept.visible = wanted


## La ventana entera a otra resolución, ampliada después a la pantalla. En la app no existe: es para saber qué daría. Lo que
## cambia va directamente al servidor de dibujo; para los nodos todo mide lo mismo.
func _scale_to(ratio: float) -> void:
	if ratio <= 0.0 and not _scaled:
		return
	var window := get_window()
	var stage := window.get_viewport_rid()
	var shown := window.get_visible_rect().size
	var full := Vector2(window.size) / shown
	var to := full if ratio <= 0.0 else Vector2(ratio, ratio)
	var pixels := Vector2i((shown * to).round())
	RenderingServer.viewport_set_size(stage, pixels.x, pixels.y)
	RenderingServer.viewport_set_global_canvas_transform(stage, Transform2D(0.0, to, 0.0, Vector2.ZERO))
	RenderingServer.viewport_attach_to_screen(stage, Rect2(Vector2.ZERO, window.size), window.get_window_id())
	_scaled = ratio > 0.0


# --- Contarlo ---------------------------------------------------------------------


func _tell(line: String) -> void:
	report.append(line)
	print("PERFIL ", line)


func path() -> String:
	return folder.path_join(FILE)


func _write() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var file := FileAccess.open(path(), FileAccess.WRITE)
	if file == null:
		_tell("No se ha podido escribir %s" % path())
		return
	file.store_string("\n".join(report) + "\n")
	print("PERFIL en ", ProjectSettings.globalize_path(path()))
