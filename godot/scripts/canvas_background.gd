extends CanvasLayer
## Fondo vivo del bioma, detrás de los trazos. Cada bioma tiene su shader en
## shaders/backgrounds/, que se calcula a baja resolución y menos veces por segundo que la
## pantalla; background_mix lo amplía y añade el grano. Antes de elegir bioma no hay nada: negro.

const SceneLibrary := preload("res://scripts/scene_library.gd")

const DETAIL := 0.5 # Resolución de los biomas respecto a la pantalla
const STEP := 1.0 / 36.0 # s entre dos cálculos: se mueven tan despacio que no se nota
const WAVE_TIME := 2.6 # s que tarda el nuevo en ocupar la pantalla
const HURRY := 3.0 # Con otro esperando, el que entra se da prisa

var biome: SceneLibrary.Biome ## El que se ve, o el que está entrando
var wave := 1.0 ## Avance de la entrada, en [0, 1]

var _matter := Vector4.ZERO
var _matter_before := Vector4.ZERO
var _next: SceneLibrary.Biome # Llegó otro antes de terminar de entrar el actual
var _next_origin := Vector2.ZERO
var _clock := randf_range(0.0, 600.0)
var _since_step := 0.0
var _front := 0 # Cuál de los dos lienzos es el del bioma actual

var _stages: Array[SubViewport] = []
var _views: Array[ColorRect] = []
var _mix := ColorRect.new()
var _size := Vector2.ONE # px


func _ready() -> void:
	for i in 2:
		var stage := SubViewport.new()
		stage.disable_3d = true
		stage.use_hdr_2d = true # Con 8 bits, unos tonos tan oscuros saldrían a bandas
		stage.gui_disable_input = true
		stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(stage)
		var view := ColorRect.new()
		view.color = Color.BLACK
		stage.add_child(view)
		_stages.append(stage)
		_views.append(view)
	_mix.set_anchors_preset(Control.PRESET_FULL_RECT)
	_mix.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mix.material = ShaderMaterial.new()
	_mix.material.shader = preload("res://shaders/backgrounds/background_mix.gdshader")
	add_child(_mix)
	get_viewport().size_changed.connect(_fit)
	_fit()


## Trae el fondo de un bioma desde un punto de la pantalla; `at_once`, sin transición.
func show_biome(shown: SceneLibrary.Biome, origin := Vector2.ZERO, at_once := false) -> void:
	if wave < 1.0 and not at_once:
		_next = shown if shown != biome else null
		_next_origin = origin
		return
	if shown == biome:
		return
	_next = null
	_matter_before = _matter if biome != null else shown.matter
	_matter = shown.matter
	biome = shown
	wave = 1.0 if at_once else 0.0
	_front = 1 - _front
	_dress(_views[_front], shown)
	_mix.material.set_shader_parameter("before", _stages[1 - _front].get_texture())
	_mix.material.set_shader_parameter("after", _stages[_front].get_texture())
	_mix.material.set_shader_parameter("origin", origin / _size)
	_mix.material.set_shader_parameter("wave", wave)
	_render()


## De qué están hechos los trazos en este bioma (Biome.matter); acompaña a la transición.
func matter() -> Vector4:
	return _matter_before.lerp(_matter, smoothstep(0.0, 1.0, wave))


func update(delta: float, pulse: float) -> void:
	if biome == null:
		return
	_clock += delta
	if wave < 1.0:
		wave = minf(wave + delta * (HURRY if _next != null else 1.0) / WAVE_TIME, 1.0)
		_mix.material.set_shader_parameter("wave", wave)
		if wave == 1.0 and _next != null:
			show_biome(_next, _next_origin)
	_since_step += delta
	if _since_step < STEP:
		return
	_since_step = fmod(_since_step, STEP)
	for view in _views:
		if view.material != null:
			view.material.set_shader_parameter("clock", _clock)
			view.material.set_shader_parameter("beat_pulse", pulse)
	_render()


## El que ya no se ve no se calcula.
func _render() -> void:
	_stages[_front].render_target_update_mode = SubViewport.UPDATE_ONCE
	if wave < 1.0:
		_stages[1 - _front].render_target_update_mode = SubViewport.UPDATE_ONCE


func _dress(view: ColorRect, shown: SceneLibrary.Biome) -> void:
	var paint := ShaderMaterial.new()
	paint.shader = shown.background
	paint.set_shader_parameter("clock", _clock)
	paint.set_shader_parameter("aspect", _size.x / _size.y)
	for part: String in ["body", "shade", "sky_top", "sky_bottom"]:
		var color: Color = shown.get(part)
		paint.set_shader_parameter(part, Vector3(color.r, color.g, color.b))
	view.material = paint


func _fit() -> void:
	_size = get_viewport().get_visible_rect().size
	_mix.material.set_shader_parameter("size", _size)
	for i in 2:
		_stages[i].size = Vector2i((_size * DETAIL).ceil())
		_views[i].size = _stages[i].size
		if _views[i].material != null:
			_views[i].material.set_shader_parameter("aspect", _size.x / _size.y)
	if biome != null:
		_render()
