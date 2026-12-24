extends Node2D
## Trazo vectorial vinculado a una capa de audio, que puede compartir con otros. Se dibuja como una cinta de
## triángulos que deforma y colorea stroke_deform.gdshader.

const Palette := preload("res://scripts/stroke_palette.gd")
const ForceField := preload("res://scripts/force_field.gd")
const StrokeGesture := preload("res://scripts/stroke_gesture.gd")

const SPACING := 8.0 # px entre puntos de la spline
const MIN_LENGTH := 20.0 # px; más corto se considera un roce accidental
const MIN_INPUT_DISTANCE := 5.0
const STEADY_DISTANCE := 24.0 # Por debajo, el movimiento se suaviza contra el temblor
const PRESSURE_SMOOTHING := 0.34 # Por punto
# Caligrafía: de un hilo a una pincelada ancha, según la presión.
const MIN_HALF_WIDTH := 2.4
const MAX_HALF_WIDTH := 35.0
const PRESSURE_CURVE := 1.2
# Puntas de pincel, en puntos de la spline: corta al entrar y larga al salir. Los trazos
# cortos las tienen más cortas.
const ENTRY := Vector2(3.0, 12.0)
const EXIT := Vector2(4.0, 21.0)
const FULL_TIPS := 40 # Puntos desde los que las puntas ya no crecen
const TIP_HALF_WIDTH := 0.5 # Nunca cero: el shader saca la normal de este vector
const BEND_REACH := 5 # Puntos vecinos a los que alcanza una curva cerrada

const FADE_OUT_TIME := 0.18
const ERASE_TIME := 0.35 # Con la goma se va más despacio
const RETURN_TIME := 0.25
const RECOLOR_TIME := 0.7
const FRESH_TIME := 0.6 # Constante de tiempo: recién pintado sigue encendido un poco
const REST_ACTIVITY := 0.6 # Sin capa o con la música parada

# Sonido del trazo en reposo; los campos suman a partir de aquí. El filtro depende del
# instrumento: role_sound.gd.
const REST_REVERB := 0.15
const REST_EXPRESSION := 0.55
# Mientras se dibuja, la presión recorre este margen y abre el filtro de reposo a tope.
const LIVE_EXPRESSION := Vector2(0.25, 1.0)
const LIVE_TIME := 0.04 # Constantes de tiempo, en segundos
const PAN_TIME := 0.08
const SETTLE_TIME := 0.35

var layer_id := -1 ## Capa del motor en la que suena; -1 = ninguna
var pattern_id := 0
var opening := 0.0 ## Del filtro: 0 = reposo de su instrumento, 1 = tope
var expression := REST_EXPRESSION
var pan := 0.0 ## Donde está el trazo, en [-1, 1]; lo suaviza su capa
var vortex_influence := 0.0 ## 0 mientras se dibuja, para que la tinta siga al lápiz
var gesture: StrokeGesture ## Su forma, medida al terminarlo; antes, null
var points := PackedVector2Array()
var pressures := PackedFloat32Array()

var _finished := false
var _flame := Color.WHITE
var _edge := Color.WHITE
var _recolor: Tween
var _fade: Tween
var _brightness := 1.0
var _seed := randf()
var _fresh := 1.0 # 1 mientras se dibuja
var _shown := Vector3(-1.0, 0.0, 0.0) # Actividad, chispa y ataque que ya conoce el shader
var _bounds := Rect2()
# Distancia a cada campo: solo se recalcula cuando el campo se mueve.
var _field_positions := PackedVector2Array()
var _field_distances := PackedFloat32Array()
var _control := Vector2.ZERO # Última posición de entrada aceptada, ya suavizada
var _last_pos := Vector2.ZERO
var _last_pressure := 0.0

var _mesh := ArrayMesh.new()
var _vertices := PackedVector2Array()
var _uvs := PackedVector2Array() # x = longitud recorrida, y = distancia al eje, en píxeles
var _custom := PackedFloat32Array() # Por vértice: desplazamiento desde el eje (xy), curvatura, presión
var _radii := PackedFloat32Array() # Radio de curvatura en cada punto
var _indices := PackedInt32Array()


func begin(pos: Vector2, pressure: float) -> void:
	points.append(pos)
	pressures.append(pressure)
	_control = pos
	_last_pos = pos
	_last_pressure = pressure
	pan = _pan_at(pos.x)
	opening = pressure
	expression = lerpf(LIVE_EXPRESSION.x, LIVE_EXPRESSION.y, pressure)
	set_instance_shader_parameter(&"vortex_influence", 0.0)
	set_instance_shader_parameter(&"seed", _seed)
	show_activity(REST_ACTIVITY, 0.0, 0.0)


## Para unirse a una capa que ya suena: parte del reposo y no de golpe en la presión.
func start_from_rest() -> void:
	opening = 0.0
	expression = REST_EXPRESSION


## Cambia el color de toda la cinta.
func set_pattern(id: int, palette: PackedColorArray) -> void:
	pattern_id = id
	_show_colors(palette[id], Palette.edge(palette, id))


## Pasa poco a poco a los colores de otra escena, tras `delay` segundos.
func recolor(palette: PackedColorArray, delay: float) -> void:
	if _recolor != null:
		_recolor.kill() # Otra escena entró antes de terminar: sigue desde donde esté
	var from_flame := _flame
	var from_edge := _edge
	var to_flame := palette[pattern_id]
	var to_edge := Palette.edge(palette, pattern_id)
	_recolor = create_tween()
	_recolor.tween_method(func(t: float) -> void:
			_show_colors(from_flame.lerp(to_flame, t), from_edge.lerp(to_edge, t)),
			0.0, 1.0, RECOLOR_TIME).set_delay(delay).set_trans(Tween.TRANS_SINE)


## Lleva el sonido hacia su destino: el lápiz mientras se dibuja, el reposo después.
## Al terminar, también deja entrar poco a poco a los remolinos.
func update_sound(delta: float) -> void:
	var settle := 1.0 - exp(-delta / (SETTLE_TIME if _finished else LIVE_TIME))
	if _finished:
		_fresh *= exp(-delta / FRESH_TIME)
		opening = lerpf(opening, 0.0, settle)
		expression = lerpf(expression, REST_EXPRESSION, settle)
		if vortex_influence < 1.0:
			vortex_influence = minf(lerpf(vortex_influence, 1.01, settle), 1.0)
			set_instance_shader_parameter(&"vortex_influence", vortex_influence)
	else:
		opening = lerpf(opening, _last_pressure, settle)
		expression = lerpf(expression,
				lerpf(LIVE_EXPRESSION.x, LIVE_EXPRESSION.y, _last_pressure), settle)


## Lo que toca su capa: actividad en [0, 1], chispa del último ataque y cuál ha sido. La tinta
## bajo el lápiz está siempre encendida.
func show_activity(activity: float, spark: float, strike: float) -> void:
	var now := Vector3(maxf(activity, _fresh), spark, strike)
	if absf(now.x - _shown.x) > 0.004:
		_shown.x = now.x
		set_instance_shader_parameter(&"activity", now.x)
	if absf(now.y - _shown.y) > 0.004:
		_shown.y = now.y
		set_instance_shader_parameter(&"spark", now.y)
	if now.z != _shown.z:
		_shown.z = now.z
		set_instance_shader_parameter(&"strike", now.z)


## Se apaga y se libera.
func fade_out() -> void:
	_fade_to(0.0, FADE_OUT_TIME)
	_fade.tween_callback(queue_free)


## Se apaga, pero se guarda por si Deshacer lo recupera.
func erase() -> void:
	_fade_to(0.0, ERASE_TIME)
	_fade.tween_callback(hide)


## Vuelve tras erase(), con los colores de la escena que suena ahora.
func restore(palette: PackedColorArray) -> void:
	if _recolor != null:
		_recolor.kill()
	set_pattern(pattern_id, palette)
	show()
	_fade_to(1.0, RETURN_TIME)


func _fade_to(level: float, time: float) -> void:
	if _fade != null:
		_fade.kill()
	_fade = create_tween()
	_fade.tween_method(func(value: float) -> void:
			_brightness = value
			set_instance_shader_parameter(&"brightness", value), _brightness, level, time)


func extend_to(pos: Vector2, pressure: float) -> void:
	_last_pos = pos
	pan = _pan_at(pos.x)
	_last_pressure = pressure
	if points.size() == 1:
		pressures[0] = pressure # La pulsación no trae presión real; el movimiento sí
	var distance := _control.distance_to(pos)
	if distance < MIN_INPUT_DISTANCE:
		return
	# Bézier cuadrática entre puntos medios: tangente continua y casi sin retraso.
	var next := _control.lerp(pos, clampf(distance / STEADY_DISTANCE, 0.4, 1.0))
	var from := points[-1]
	var to := (_control + next) * 0.5
	var steps := ceili((from.distance_to(_control) + _control.distance_to(to)) / 2.0)
	for i in range(1, steps + 1):
		var t := float(i) / steps
		_walk_to(from.lerp(_control, t).lerp(_control.lerp(to, t), t), pressure)
	_control = next
	_rebuild()


func finish() -> void:
	_walk_to(_control, _last_pressure)
	_walk_to(_last_pos, _last_pressure)
	_rebuild()
	_finished = true
	var sum := 0.0
	_bounds = Rect2(points[0], Vector2.ZERO)
	for point in points:
		sum += point.x
		_bounds = _bounds.expand(point)
	pan = _pan_at(sum / points.size())
	gesture = StrokeGesture.measure(points, get_viewport_rect().size)
	_field_positions.resize(ForceField.MAX_FIELDS)
	_field_positions.fill(Vector2.INF)
	_field_distances.resize(ForceField.MAX_FIELDS)


func center() -> Vector2:
	return _bounds.get_center()


func is_long_enough() -> bool:
	return (points.size() - 1) * SPACING + points[-1].distance_to(_last_pos) >= MIN_LENGTH


## Distancia mínima al trazo en reposo, la misma referencia que usa el shader. Más allá
## de `reach` no hace falta precisión y devuelve INF.
func distance_to(pos: Vector2, reach := INF) -> float:
	if _finished and reach < INF and not _bounds.grow(reach).has_point(pos):
		return INF
	var nearest := INF
	for i in range(1, points.size()):
		var closest := Geometry2D.get_closest_point_to_segment(pos, points[i - 1], points[i])
		nearest = minf(nearest, pos.distance_squared_to(closest))
	return sqrt(nearest)


## Lo mismo para el campo que ocupa el índice `slot`, de alcance `reach`. Con muchos trazos,
## los remolinos quietos no cuestan nada.
func distance_to_field(slot: int, pos: Vector2, reach: float) -> float:
	if not _finished:
		return distance_to(pos, reach)
	if not _bounds.grow(reach).has_point(pos):
		return INF
	if _field_positions[slot] != pos:
		_field_positions[slot] = pos
		_field_distances[slot] = distance_to(pos)
	return _field_distances[slot]


func _draw() -> void:
	if _mesh.get_surface_count() > 0:
		draw_mesh(_mesh, null)


func _show_colors(flame: Color, edge: Color) -> void:
	_flame = flame
	_edge = edge
	set_instance_shader_parameter(&"flame_color", flame)
	set_instance_shader_parameter(&"edge_color", edge)


func _pan_at(x: float) -> float:
	return clampf(2.0 * x / get_viewport_rect().size.x - 1.0, -1.0, 1.0)


func _walk_to(target: Vector2, pressure: float) -> void:
	var distance := points[-1].distance_to(target)
	while distance >= SPACING:
		points.append(points[-1].move_toward(target, SPACING))
		pressures.append(lerpf(pressures[-1], pressure, PRESSURE_SMOOTHING))
		distance -= SPACING


## Recalcula solo el final de la cinta: lo anterior a la punta ya no cambia.
func _rebuild() -> void:
	var count := points.size()
	@warning_ignore("integer_division")
	var built := _vertices.size() / 2
	if count < 2 or count == built:
		return
	_vertices.resize(count * 2)
	_uvs.resize(count * 2)
	_custom.resize(count * 8)
	_radii.resize(count)
	var tips := minf(float(count) / FULL_TIPS, 1.0)
	var entry := lerpf(ENTRY.x, ENTRY.y, tips)
	var exit := lerpf(EXIT.x, EXIT.y, tips)
	# Mientras las puntas crecen cambia la cinta entera, que aún es corta.
	var first := maxi(built - ceili(EXIT.y) - 1, 0) if built >= FULL_TIPS else 0
	for i in range(first, count):
		_radii[i] = _radius_at(i)
	for i in range(first, count):
		var tangent := points[mini(i + 1, count - 1)] - points[maxi(i - 1, 0)]
		if tangent.length_squared() < 1.0: # El trazo vuelve sobre sí mismo
			tangent = points[i] - points[i - 1]
		var normal := tangent.normalized().orthogonal()
		var into := pow(minf((i + 0.3) / entry, 1.0), 0.75)
		var away := pow(minf((count - 1 - i) / exit, 1.0), 0.85)
		# El pulso de la mano: nunca dos tramos exactamente iguales.
		var hand := 1.0 + 0.10 * sin(i * 0.21 + _seed * 9.0) + 0.06 * sin(i * 0.57 + _seed * 31.0)
		var half_width := maxf(lerpf(MIN_HALF_WIDTH, MAX_HALF_WIDTH, pow(pressures[i], PRESSURE_CURVE))
				* hand * into * away, TIP_HALF_WIDTH)
		# Cerca de una curva cerrada la cinta solo cabe si se estrecha poco a poco.
		var room := INF
		for j in range(maxi(i - BEND_REACH, 0), mini(i + BEND_REACH + 1, count)):
			room = minf(room, _radii[j] + 0.8 * SPACING * absi(i - j))
		for edge in 2:
			var side := -1.0 if edge == 0 else 1.0
			var offset := normal * half_width * side
			var vertex := 2 * i + edge
			_vertices[vertex] = points[i] + offset
			_uvs[vertex] = Vector2(i * SPACING, side * half_width)
			_custom[4 * vertex] = offset.x
			_custom[4 * vertex + 1] = offset.y
			_custom[4 * vertex + 2] = 1.0 / room
			_custom[4 * vertex + 3] = pressures[i] * lerpf(0.75, 1.0, minf(into, away))
	for i in range(maxi(built, 1), count):
		var a := 2 * (i - 1)
		_indices.append_array(PackedInt32Array([a, a + 1, a + 2, a + 1, a + 3, a + 2]))

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _vertices
	arrays[Mesh.ARRAY_TEX_UV] = _uvs
	arrays[Mesh.ARRAY_CUSTOM0] = _custom
	arrays[Mesh.ARRAY_INDEX] = _indices
	_mesh.clear_surfaces()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	queue_redraw()


func _radius_at(i: int) -> float:
	if i == 0 or i == points.size() - 1:
		return INF
	var turn := absf((points[i] - points[i - 1]).angle_to(points[i + 1] - points[i]))
	return SPACING / maxf(turn, 1e-4)
