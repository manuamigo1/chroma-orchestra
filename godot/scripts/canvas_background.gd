extends CanvasLayer
## El fondo y las dos pieles del lienzo, detrás de los trazos. Cada fondo (papers.gd) es de día o de noche:
##
##   Día:   se pinta una vez a resolución de pantalla y se guarda; en cada fotograma solo se desliza un
##          poco (canvas_day.gdshader). No pasa por el Bloom ni por el tono de película.
##   Noche: se calcula a baja resolución, menos veces por segundo que la pantalla. Se ve en una hoja aparte
##          (`night_sheet`), con su propio Environment, que tapa el papel; los trazos se dibujan en ella como luz.
##
## Entre un fondo y otro, el nuevo se extiende como agua. Los trazos no se mueven: solo cambian de piel.
## Antes de elegir no hay nada: la portada lo tapa todo.

const SceneLibrary := preload("res://scripts/scene_library.gd")
const Papers := preload("res://scripts/papers.gd")
const Landscape := preload("res://scripts/landscape.gd")
const ShaderVariants := preload("res://scripts/shader_variants.gd")
const DAY_SHEET := preload("res://shaders/canvas_day.gdshader")

const INK_LAYER := 1 ## Capas de visibilidad: lo que se ve en papel
const LIGHT_LAYER := 2 ## y lo que se ve en la hoja de noche
# La 4 es la de lo que ayuda a pintar pero no es de la obra, el cursor y las guías: no sale en su miniatura.

const NIGHT_DETAIL := 0.6 # Resolución de los fondos de noche respecto a la pantalla
const STEP := 1.0 / 36.0 # s entre dos cálculos: se mueven tan despacio que no se nota
const WAVE_TIME := 1.8 # s que tarda el nuevo en ocupar la pantalla
const HURRY := 3.0 # Con otro esperando, el que entra se da prisa
const HOUR_TIME := 1.4 # s que tarda la luz en cambiar de hora: unos 2 beats
const HILLS := ["res://art/papers/hills_sky.webp", "res://art/papers/hills_land.webp"]
const CLOUDS := "res://art/papers/hills_clouds.webp"

## La hoja de noche ha pasado a taparlo todo, o ha dejado de hacerlo: lo de papel no hace falta pintarlo mientras tanto. Llega
## antes de que se dibuje el fotograma en el que cambia.
signal paper_covered(covered: bool)

@export var environment: Environment ## El de la noche: tono de película y Bloom

## Un fondo a la vista: el que entra o el que se va.
class Slot:
	var biome: SceneLibrary.Biome
	var paper := -1
	var tint := 0
	var stage := SubViewport.new()
	var view := ColorRect.new()

var biome: SceneLibrary.Biome ## El último que se ha pedido vestir
var paper := -1 ## El fondo que se ve, o el que está entrando
var tint := 0 ## Color de la hoja en «Papel»: un índice de Papers.TINTS
var wave := 1.0 ## Avance de la entrada, en [0, 1]
var section := 0 ## La que suena: en la B, el mismo sitio se ve a otra hora. Los trazos no cambian
var hour := 0.0 ## La luz, de 0 (la A) a 1 (la B)
var asleep := false: ## No se ve: que no gaste
	set(value):
		asleep = value
		if is_node_ready():
			_show_wave()
var is_covered := false ## Lo último que ha dicho paper_covered
var landscape := Landscape.new()
var night_stage := SubViewport.new() ## El mundo de noche, con su Bloom
var night_sheet := ColorRect.new() ## Lo enseña por encima del papel; va en el lienzo, tras los trazos

var _matter := Vector4.ZERO
var _matter_before := Vector4.ZERO
var _next := [] # Llegó otro antes de terminar de entrar el actual: [bioma, fondo, color, origen]
var _clock := randf_range(0.0, 600.0)
var _since_step := 0.0
var _slots: Array[Slot] = [Slot.new(), Slot.new()]
var _front := 0
var _day := ColorRect.new()
var _night := ColorRect.new()
var _lit := WorldEnvironment.new()
var _view := Rect2(Vector2.ZERO, Vector2.ONE) # Lo que se ve, en unidades de la obra (Painting.view). El fondo lo llena entero
var _pixels := Vector2i.ONE # Los de verdad
## Píxeles por unidad de la ventana en las hojas del lienzo vivo. Con la ventana ampliada (tablet.gd) pueden ser más de uno.
var pixel_ratio := 1.0:
	set(value):
		pixel_ratio = value
		if not _fitted.is_empty():
			fit.callv(_fitted)
var _fitted := [] # Lo último que se le pidió a fit()
var _detail := 1.0 # y cuántos por cada unidad: así el grano y el Bloom crecen y encogen con la obra


func _ready() -> void:
	add_child(landscape)
	for slot in _slots:
		slot.stage.disable_3d = true
		slot.stage.gui_disable_input = true
		slot.stage.transparent_bg = true # El alfa dice dónde hay cielo
		slot.stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
		slot.view.color = Color.BLACK
		slot.stage.add_child(slot.view)
		add_child(slot.stage)
	_day.material = _new_material(DAY_SHEET)
	_day.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_day)

	night_stage.disable_3d = true
	night_stage.own_world_3d = true # El Environment es del mundo 3D: compartido, teñiría también el papel
	night_stage.use_hdr_2d = true
	night_stage.gui_disable_input = true
	night_stage.canvas_cull_mask = LIGHT_LAYER
	night_stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(night_stage)
	night_stage.size_2d_override_stretch = true
	_lit.environment = environment
	night_stage.add_child(_lit)
	var behind := CanvasLayer.new()
	behind.layer = -1
	night_stage.add_child(behind)
	_night.material = _new_material(preload("res://shaders/backgrounds/background_mix.gdshader"))
	_night.visibility_layer = LIGHT_LAYER
	behind.add_child(_night)

	night_sheet.material = _new_material(preload("res://shaders/night_sheet.gdshader"))
	night_sheet.material.set_shader_parameter("stage", night_stage.get_texture())
	night_sheet.mouse_filter = Control.MOUSE_FILTER_IGNORE
	get_viewport().canvas_cull_mask &= ~LIGHT_LAYER
	night_stage.world_2d = get_viewport().find_world_2d() # Los mismos trazos, vistos con otros ojos
	fit()
	_show_wave()


## Por dónde va lo que se mueve solo: nubes, reflejos y brasas.
func start_clock(seconds: float) -> void:
	_clock = seconds


func is_night() -> bool:
	return paper >= 0 and Papers.at(paper).night


## Lo que de verdad se ve ahora, a mitad de una transición: 0 de día, 1 de noche.
func darkness() -> float:
	return lerpf(_night_of(_slots[1 - _front]), _night_of(_slots[_front]), smoothstep(0.15, 0.65, wave))


## Viste el lienzo como propone un bioma, desde un punto de la obra; `at_once`, sin transición.
func show_biome(shown: SceneLibrary.Biome, origin := Vector2.ZERO, at_once := false) -> void:
	_show(shown, shown.paper, tint, origin, at_once)


## Otro fondo para el mismo bioma.
func show_paper(id: int, new_tint: int, origin := Vector2.ZERO, at_once := false) -> void:
	_show(biome, id, new_tint, origin, at_once)


func _show(shown: SceneLibrary.Biome, id: int, new_tint: int, origin: Vector2, at_once: bool) -> void:
	biome = shown
	if wave < 1.0 and not at_once:
		_next = [shown, id, new_tint, origin]
		return
	_next = []
	var same_paint := shown == _slots[_front].biome or id < Papers.PETALS # Solo «Pétalos» cambia con el bioma
	if id == paper and same_paint and (id != Papers.SHEET or new_tint == tint):
		_matter_before = matter()
		_matter = shown.matter
		_slots[_front].biome = shown
		return
	var first := paper < 0
	_matter_before = _matter if not first else shown.matter
	_matter = shown.matter
	paper = id
	tint = new_tint
	_front = 1 - _front
	wave = 1.0 if at_once or first else 0.0
	var slot := _slots[_front]
	slot.biome = shown
	slot.paper = id
	slot.tint = new_tint
	_paint(slot)
	landscape.dress(id)
	for sheet: ColorRect in [_day, _night, night_sheet]:
		sheet.material.set_shader_parameter("origin", (origin - _view.position) / _view.size)
	_show_wave()


## La hoja de día, otra vez y para otra ventana sobre los mismos trazos (work_cover.gd). En unidades de la obra.
func copy_day_sheet() -> ColorRect:
	var copy := ColorRect.new()
	copy.material = _day.material
	copy.position = _view.position
	copy.size = _view.size
	copy.visible = _day.visible
	return copy


## El mismo fondo que otro, a la misma hora y con su paisaje, para verlo desde más lejos. Se llama ya en el árbol.
func be_like(other: CanvasLayer) -> void:
	_clock = other._clock
	section = other.section
	hour = other.hour
	landscape.share(other.landscape.shapes)
	show_biome(other.biome, Vector2.ZERO, true)
	show_paper(other.paper, other.tint, Vector2.ZERO, true)


## De qué están hechos los trazos en este bioma (Biome.matter); acompaña a la transición.
func matter() -> Vector4:
	return _matter_before.lerp(_matter, smoothstep(0.0, 1.0, wave))


func update(delta: float, pulse: float) -> void:
	landscape.update(wave < 1.0)
	if paper < 0:
		return
	_clock += delta
	if wave < 1.0:
		wave = minf(wave + delta * (HURRY if not _next.is_empty() else 1.0) / WAVE_TIME, 1.0)
		_show_wave()
		if wave == 1.0 and not _next.is_empty():
			var next := _next
			_show(next[0], next[1], next[2], next[3], false)
	hour = move_toward(hour, float(section), delta / HOUR_TIME)
	for sheet in [_day, _night]:
		sheet.material.set_shader_parameter("clock", _clock)
		sheet.material.set_shader_parameter("hour", smoothstep(0.0, 1.0, hour))
		sheet.material.set_shader_parameter("live", 1.0 if landscape.is_live() else 0.0)
	_choose_day_sheet()
	_since_step += delta
	if _since_step < STEP:
		return
	_since_step = fmod(_since_step, STEP)
	for slot in _slots:
		if _night_of(slot) > 0.0 and (slot == _slots[_front] or wave < 1.0):
			slot.view.material.set_shader_parameter("clock", _clock)
			slot.view.material.set_shader_parameter("beat_pulse", pulse)
			slot.stage.render_target_update_mode = SubViewport.UPDATE_ONCE


## De día, casi siempre basta con leer el fondo que hay: la transición y la forma en curso tienen su propio shader.
func _choose_day_sheet() -> void:
	var still := wave == 1.0 and not landscape.is_live()
	_day.material.set_shader_parameter("has_land", 1.0 if landscape.has_painted() else 0.0)
	var shader := ShaderVariants.of(DAY_SHEET, "STILL", int(still))
	if _day.material.shader != shader:
		_day.material.shader = shader


func _night_of(slot: Slot) -> float:
	return 1.0 if slot.paper >= 0 and Papers.at(slot.paper).night else 0.0


## Qué hojas hacen falta y qué parte de la ola ve cada una. La que no se ve no cuesta nada.
func _show_wave() -> void:
	var before := _slots[1 - _front]
	var after := _slots[_front]
	var night_before := _night_of(before) if wave < 1.0 else _night_of(after)
	var night_after := _night_of(after)
	for sheet: ColorRect in [_day, _night, night_sheet]:
		var paint: ShaderMaterial = sheet.material
		paint.set_shader_parameter("wave", wave)
		if sheet == night_sheet:
			paint.set_shader_parameter("night_before", night_before)
			paint.set_shader_parameter("night_after", night_after)
			continue
		var mine := 1.0 if sheet == _night else 0.0
		paint.set_shader_parameter("shown", 1.0 if night_before == night_after else (2.0 if night_after == mine else 0.0))
		paint.set_shader_parameter("before", before.stage.get_texture())
		paint.set_shader_parameter("after", after.stage.get_texture())
		paint.set_shader_parameter("land_before", landscape.texture(false))
		paint.set_shader_parameter("land_after", landscape.texture(true))
		paint.set_shader_parameter("land_live", landscape.live_texture())
	for part: Array in [["before", before], ["after", after]]:
		var shown := Papers.at(maxi(part[1].paper, 0))
		_day.material.set_shader_parameter("air_" + part[0], shown.air)
		_day.material.set_shader_parameter("veil_" + part[0], Papers.raw(shown.veil))
	var any_night := maxf(night_before, night_after) > 0.0
	var covered := paper >= 0 and minf(night_before, night_after) == 1.0
	_day.visible = paper >= 0 and not covered
	if covered != is_covered:
		is_covered = covered
		paper_covered.emit(covered)
	night_sheet.visible = any_night
	_choose_day_sheet()
	night_stage.render_target_update_mode = SubViewport.UPDATE_ALWAYS if any_night and not asleep else SubViewport.UPDATE_DISABLED


## Un fondo de día se pinta aquí, una vez. El de noche se seguirá calculando en update().
func _paint(slot: Slot) -> void:
	var shown := Papers.at(slot.paper)
	slot.stage.use_hdr_2d = shown.night # Con 8 bits, unos tonos tan oscuros saldrían a bandas
	slot.stage.size = Vector2i((Vector2(_pixels) * (NIGHT_DETAIL if shown.night else 1.0)).ceil())
	slot.view.size = slot.stage.size
	var paint := _new_material(load(shown.shader_path))
	if shown.night:
		paint.set_shader_parameter("clock", _clock)
		paint.set_shader_parameter("aspect", _view.size.x / _view.size.y)
		paint.set_shader_parameter("height", _view.size.y)
		for part: String in ["body", "shade", "sky_top", "sky_bottom"]:
			paint.set_shader_parameter(part, Papers.raw(slot.biome.get(part)))
	else:
		paint.set_shader_parameter("size", _view.size)
		paint.set_shader_parameter("tint", Papers.raw(Color(Papers.TINTS[slot.tint][1])))
		if slot.paper == Papers.HILLS:
			paint.set_shader_parameter("sky", load(HILLS[0]))
			paint.set_shader_parameter("land", load(HILLS[1]))
			_day.material.set_shader_parameter("clouds", load(CLOUDS))
	slot.view.material = paint
	slot.stage.render_target_update_mode = SubViewport.UPDATE_ONCE


## Ocupa toda la ventana. `canvas`, `view` y `to` son los de la obra (Painting.fit): `to` la lleva a la ventana.
func fit(canvas := Vector2.ZERO, view := Rect2(), to := Transform2D.IDENTITY) -> void:
	_fitted = [canvas, view, to]
	var window := get_viewport().get_visible_rect().size
	if view.size == Vector2.ZERO:
		view.size = window
		canvas = window
	var stage := get_viewport() as SubViewport # En el vídeo, cada unidad de la ventana son varios píxeles
	var is_scaled := stage != null or pixel_ratio != 1.0
	_pixels = stage.size if stage != null else Vector2i((window * pixel_ratio).ceil())
	_view = view
	_detail = (_pixels.x if is_scaled else window.x) / view.size.x
	_day.size = window
	_night.size = window
	night_sheet.position = view.position # Va en el lienzo, que ya está encajado
	night_sheet.size = view.size
	for sheet: ColorRect in [_day, _night, night_sheet]:
		sheet.material.set_shader_parameter("size", view.size)
	night_stage.size = _pixels
	night_stage.size_2d_override = Vector2i.ZERO if not is_scaled or Vector2(_pixels) == window else Vector2i(window.round())
	night_stage.canvas_transform = to
	_lit.environment = environment if _detail == 1.0 else _spread_glow(_detail)
	landscape.fit(canvas, view, _pixels)
	for slot in _slots:
		if slot.paper >= 0:
			_paint(slot)


func pixels() -> Vector2i:
	return _pixels


## El mismo Bloom con más píxeles: cada nivel abarca el doble que el anterior, así que se corre lo que haga falta.
func _spread_glow(detail: float) -> Environment:
	var spread: Environment = environment.duplicate()
	var shift := log(detail) / log(2.0)
	for level in 7:
		var from := level - shift
		var low := floori(from)
		var share := from - low
		var weight := 0.0
		for part: Array in [[low, 1.0 - share], [low + 1, share]]:
			if part[0] >= 0 and part[0] < 7:
				weight += part[1] * environment.get_glow_level(part[0])
		spread.set_glow_level(level, weight)
	return spread


static func _new_material(shader: Shader) -> ShaderMaterial:
	var paint := ShaderMaterial.new()
	paint.shader = shader
	Papers.dress_noise(paint)
	return paint
