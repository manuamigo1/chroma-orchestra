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
var _size := Vector2.ONE # px del lienzo
var _detail := 1.0 # Píxeles de verdad por cada uno: más de 1 en el vídeo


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
	_day.material = _new_material(preload("res://shaders/canvas_day.gdshader"))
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
	get_viewport().size_changed.connect(_fit)
	_fit()
	_show_wave()


## Por dónde va lo que se mueve solo: nubes, reflejos y brasas.
func start_clock(seconds: float) -> void:
	_clock = seconds


func is_night() -> bool:
	return paper >= 0 and Papers.at(paper).night


## Lo que de verdad se ve ahora, a mitad de una transición: 0 de día, 1 de noche.
func darkness() -> float:
	return lerpf(_night_of(_slots[1 - _front]), _night_of(_slots[_front]), smoothstep(0.15, 0.65, wave))


## Viste el lienzo como propone un bioma, desde un punto de la pantalla; `at_once`, sin transición.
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
		sheet.material.set_shader_parameter("origin", origin / _size)
	_show_wave()


## La hoja de día, otra vez y para otra ventana sobre los mismos trazos (work_cover.gd).
func copy_day_sheet() -> ColorRect:
	var copy := ColorRect.new()
	copy.material = _day.material
	copy.size = _size
	copy.visible = _day.visible
	return copy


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
	_since_step += delta
	if _since_step < STEP:
		return
	_since_step = fmod(_since_step, STEP)
	for slot in _slots:
		if _night_of(slot) > 0.0 and (slot == _slots[_front] or wave < 1.0):
			slot.view.material.set_shader_parameter("clock", _clock)
			slot.view.material.set_shader_parameter("beat_pulse", pulse)
			slot.stage.render_target_update_mode = SubViewport.UPDATE_ONCE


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
	_day.visible = paper >= 0 and minf(night_before, night_after) < 1.0
	night_sheet.visible = any_night
	night_stage.render_target_update_mode = SubViewport.UPDATE_ALWAYS if any_night and not asleep else SubViewport.UPDATE_DISABLED


## Un fondo de día se pinta aquí, una vez. El de noche se seguirá calculando en update().
func _paint(slot: Slot) -> void:
	var shown := Papers.at(slot.paper)
	slot.stage.use_hdr_2d = shown.night # Con 8 bits, unos tonos tan oscuros saldrían a bandas
	slot.stage.size = Vector2i((_size * _detail * (NIGHT_DETAIL if shown.night else 1.0)).ceil())
	slot.view.size = slot.stage.size
	var paint := _new_material(load(shown.shader_path))
	if shown.night:
		paint.set_shader_parameter("clock", _clock)
		paint.set_shader_parameter("aspect", _size.x / _size.y)
		paint.set_shader_parameter("height", _size.y)
		for part: String in ["body", "shade", "sky_top", "sky_bottom"]:
			paint.set_shader_parameter(part, Papers.raw(slot.biome.get(part)))
	else:
		paint.set_shader_parameter("size", _size)
		paint.set_shader_parameter("tint", Papers.raw(Color(Papers.TINTS[slot.tint][1])))
		if slot.paper == Papers.HILLS:
			paint.set_shader_parameter("sky", load(HILLS[0]))
			paint.set_shader_parameter("land", load(HILLS[1]))
			_day.material.set_shader_parameter("clouds", load(CLOUDS))
	slot.view.material = paint
	slot.stage.render_target_update_mode = SubViewport.UPDATE_ONCE


func _fit() -> void:
	_size = get_viewport().get_visible_rect().size
	for sheet: ColorRect in [_day, _night, night_sheet]:
		sheet.size = _size
		sheet.material.set_shader_parameter("size", _size)
	var stage := get_viewport() as SubViewport
	_detail = stage.size.x / _size.x if stage != null else 1.0
	night_stage.size = Vector2i(_size.ceil()) if _detail == 1.0 else stage.size
	night_stage.size_2d_override = Vector2i.ZERO if _detail == 1.0 else Vector2i(_size.round())
	_lit.environment = environment if _detail == 1.0 else _spread_glow(_detail)
	landscape.resize(_size, _detail)
	for slot in _slots:
		if slot.paper >= 0:
			_paint(slot)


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
