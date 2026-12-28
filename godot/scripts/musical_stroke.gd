extends Node2D
## Trazo vectorial vinculado a una capa de audio, que puede compartir con otros. Se dibuja de dos maneras: como
## luz en la hoja de noche (stroke_deform.gdshader) y como pigmento en el papel (shaders/strokes/). Son dos
## cintas de triángulos sobre la misma spline, y los campos las deforman igual. El sonido no sabe cuántos dibujos
## hay: la capa (`layer_id`) es del trazo, y una copia visual no abriría otra.

const Palette := preload("res://scripts/stroke_palette.gd")
const StrokeGesture := preload("res://scripts/stroke_gesture.gd")
const Brushes := preload("res://scripts/brushes.gd")
const Shades := preload("res://scripts/shades.gd")
const StrokeShades := preload("res://scripts/stroke_shades.gd")
const Mirror := preload("res://scripts/mirror.gd")
const LandShape := preload("res://scripts/land_shape.gd")
const Bow := preload("res://scripts/bow.gd")

const SPACING := 8.0 # px entre puntos de la spline. Igual que en stroke_deform.gdshader
const MIN_LENGTH := 20.0 # px; más corto se considera un roce accidental
const MIN_INPUT_DISTANCE := 5.0
const STEADY_DISTANCE := 24.0 # Por debajo, el movimiento se suaviza contra el temblor
const PRESSURE_SMOOTHING := 0.55 # Por punto
# Caligrafía. La presión se reparte en dos: el grosor, que es lineal (el doble de presión, el doble de ancho) y
# llega al máximo en FULL_PRESSURE, sin tener que clavar el lápiz; y la carga, cuánto cubre, que aparece desde el
# primer roce y nunca baja de MIN_LOAD. El sonido no pasa por aquí: usa la presión tal cual.
const FULL_PRESSURE := 0.85
const LOAD_CURVE := 0.5
const MIN_LOAD := 0.16
const LIGHT_HALF_WIDTH := Vector2(1.3, 44.0) # De noche, del roce a fondo
const BRISTLES_HALF_WIDTH := Vector2(6.0, 40.0) # Lo mismo de un trazo de arco: rozando, unas pocas hebras sueltas; la presión las junta
const SILK_HALF_WIDTH := Vector2(7.0, 46.0) # y de uno de viola: un velo, que ya rozando se ve entero
const BREATH_HALF_WIDTH := Vector2(6.0, 42.0) # y de uno de clarinete: lo que puede abrirse su vaho. La línea apenas engorda
const BREATH_AT_REST := Vector2(0.38, 0.30) # Parte de ese ancho que se ve cuando calla, de noche y en papel: la línea y su difumino
const BREATH_LENGTH := 0.80 # px que puede tener de medio ancho por cada px hasta la punta más próxima: una nota corta no es más ancha que larga
const WHOLE_STEPS := 500.0 # Con los que viaja al shader lo que le falta a su cinta para tener todo el ancho. Como en ink.gdshaderinc
const LIGHT_REACH := 1.45 # Lo que sobresale la cinta de luz del cuerpo del trazo. Igual que REACH en stroke_deform.gdshader
const KEPT_APART := 0.995 # Dos secciones que se cruzarían se quedan justo antes de tocarse. También como en el shader
# En papel, según el material: carboncillo, acuarela, plumilla, lápiz, gotas, cerdas, gotas sueltas, que miden el radio, seda y vaho.
const INK_HALF_WIDTH: Array[Vector2] = [Vector2(1.2, 38.0), Vector2(1.4, 52.0), Vector2(0.7, 17.0), Vector2(0.9, 32.0), Vector2(1.4, 40.0), Vector2(5.0, 36.0), Vector2(4.0, 21.0), Vector2(6.0, 48.0), Vector2(5.0, 34.0)]
# Gotas sueltas: una por nota, más gorda cuanto más fuerte. Entre ellas no se pinta nada, pero el recorrido del lápiz se guarda: ahí
# brotan las notas que con otro acorde caen entre dos.
const DROP_RADIUS := Vector2(5.0, 24.0) # De noche, de la más floja a la más fuerte
const DROP_FLAG := 3.0 # Así reconocen los shaders los vértices de una gota, en CUSTOM0.w, con la fuerza sumada. Como en drops.gdshaderinc
const PULSE_FLAG := 5.0 # y los del pulso que la eriza al sonar
const DROP_STRETCH := 0.13 # Lo que se estira hacia donde iba el lápiz
const DOT_STRETCH := 0.03 # y, en un toque, hacia cualquier lado
const DROP_WAIST := 0.8 # Parte del radio a la que llega su lado más estrecho, en papel
const DROP_GRIP := 0.6 # Parte del radio: una nota que cae más lejos de su centro ya no es la suya
const LIFE := 3.6 # Lo que dura un pulso, en veces lo que tarda en caer. Como en drops.gdshaderinc
const FALL: Dictionary[int, float] = {2: 0.46, 4: 0.27} # s, arpa y celesta. También como allí
const LONGEST_PULSE := 1.95 # s: el de la nota más fuerte del arpa, con margen
# Las púas de cada una: de cuántas a cuántas, de su nota más grave a la más aguda (gesture_range, en gesture.h).
const SPIKES: Dictionary[int, Array] = {2: [3, 5, 43, 93], 4: [7, 10, 69, 100]}
const BY_HAND := -1.0 # En ring(), la vuelta que se ha tocado con el lápiz
const DOT := 3 # Puntos de un toque: con MIN_PIECE, la goma se lo lleva entero
# Puntas de pincel, en puntos de la spline: corta al entrar y larga al salir. Los trazos
# cortos las tienen más cortas. Son breves: lo que afina el trazo es la mano.
const ENTRY := Vector2(2.0, 5.0)
const EXIT := Vector2(3.0, 8.0)
const LIVE_TAIL := 22 # Puntos del final que se recalculan al alargarlo: por encima de EXIT y de lo que mira _reach_at()
const FULL_TIPS := 40 # Puntos desde los que las puntas ya no crecen
const TIP_HALF_WIDTH := 0.5 # Nunca cero: el shader saca la normal de este vector
const BEND_REACH := 5 # Puntos vecinos a los que alcanza una curva cerrada
const FOLD_REACH := 9 # Y los que se miran para que los dos brazos de un giro no se pisen: estos y
const FOLD_PER_WIDTH := 0.19 # tantos más por px de ancho. Sin pasar de lo que _rebuild() recalcula
const HALF_TURN := 3.3 # rad, con algo de margen
const PIN_LAG := 12.0 # px
const SEAM := 2.4 # px que se solapan los dos brazos: sin ellos asomaría el papel entre los triángulos
# px de aire alrededor de la tinta, por material: plumilla y gotas se salen más. Igual que pad_of() en ink.gdshaderinc.
const FAR := 1024.0 # px: más lejos no llega ninguna cinta. Igual que en ink.gdshaderinc
const FAN_STEP := 0.30 # rad entre dos secciones al girar: una esquina o una vuelta atrás quedan redondas
const FAN_TRAVEL := 0.35 # Del ancho del material, lo que avanza su grano por radián: sin ello haría anillos
const INK_PAD: Array[float] = [7.0, 6.0, 15.0, 6.0, 15.0, 6.0, 6.0, 6.0, 6.0]
const OVERFLOW := 200.0 # px que un campo puede sacar la cinta de su caja
const BODY := 0.7 # Del medio ancho, lo que está claramente pintado
const BRUSHED := 0.75 # Y lo que cuenta para un pincel de matices, que es más blando
const SPOT := 5 # Puntos de la mancha que deja un arco sin mover el lápiz
const SPOT_SLANT := -0.35 # rad: un poco inclinada, como la mano
const MIN_PIECE := 3 # Puntos: lo menos que deja la goma
const SPANS := 32 # En los que se reparte el recorrido para callar lo borrado: un bit cada uno
const CUT_TIP := 3.0 # Puntos en los que se cierra la cinta junto a un corte
const DRY_TIME := 0.9 # Constante de tiempo: la tinta se seca al levantar el lápiz

const FADE_OUT_TIME := 0.18
const ERASE_TIME := 0.35 # Con la goma se va más despacio
const RETURN_TIME := 0.25
const RECOLOR_TIME := 0.7
const FRESH_TIME := 0.6 # Constante de tiempo: recién pintado sigue encendido un poco
const REST_ACTIVITY := 0.6 # Sin capa o con la música parada
const HUSHED := 0.26 # Lo que se ve de un trazo con su instrumento callado
const GHOST := 0.3 # y de uno apagado: se tiene que encontrar para volver a encenderlo
const GHOST_TIME := 0.09 # Constante de tiempo
const DEEP_HUSH := 2.0 # Exponente de lo que se resiste a apagarse: la luz y la acuarela

# Sonido del trazo en reposo; los campos suman a partir de aquí. El filtro depende del
# instrumento: role_sound.gd.
const REST_REVERB := 0.15
const REST_EXPRESSION := 0.55
# Mientras se dibuja, la presión recorre este margen y abre el filtro de reposo a tope.
const LIVE_EXPRESSION := Vector2(0.25, 1.0)
const LIVE_TIME := 0.04 # Constantes de tiempo, en segundos
const PAN_TIME := 0.08
const SETTLE_TIME := 0.35
const BOW_RISE_TIME := 0.03 # El recorrido de un arco que suena solo: al apretar,
const BOW_FALL_TIME := 0.10 # al soltar
const BOW_LEAVE_TIME := 0.16 # y al pararse la música con el rastro a la vista
const NO_TRAIL := Vector4(-10000.0, -10000.0, -10000.0, -10000.0)
const LONG_AGO := 100.0 # Beats: ya no queda nada
const BOW_ACTIVITY := Vector2(0.30, 0.75) # La del trazo entero mientras suena, del roce a fondo
const BOW_ACTIVITY_TIME := Vector2(0.06, 0.45) # Al subir y al bajar
const BOW_CALM_TIME := Vector2(0.20, 0.90)

## Cuándo se rehace la cinta mientras se dibuja: con cada muestra del lápiz, una vez por paso o, a ciegas, nunca. Entonces
## solo se mide, porque de su ancho depende lo que se lleve la goma. El resultado es el mismo; repetir una grabación
## entera, mucho más barato.
enum Pace { LIVE, STEPS, BLIND }

var layer_id := -1 ## Capa del motor en la que suena; -1 = ninguna
var role := 0 ## El instrumento, en el orden de role_layers.h
var medium := 0 ## El material con el que se dibuja en papel
var pigment := 0 ## Cuál de los 15 de la caja (stroke_palette.gd)
var nib := Brushes.Nib.NORMAL ## La punta: solo cambia el ancho. Se pone antes de begin() o de remake()
var is_free := false ## Pintado a mano en una pieza que hace callar a su instrumento a ratos: mientras exista, no calla
var muted := false ## Apagado (mute): calla, pero conserva su sitio y su capa
var is_bowed := false ## Tocado a mano (bow.gd): un arco, que suena lo que dura el gesto, o gotas sueltas. Se pone antes de set_brush()
var is_plucked: bool: ## Son gotas sueltas
	get:
		return is_bowed and Brushes.plucks(role)
var drops := PackedFloat32Array() ## Las que ha pintado (Bow.DROP números cada una). Mientras se dibuja, las que van sonando
var bow := {} ## Su gesto. Vacío mientras se mide
var bow_slot := -1 ## Su sitio en el motor; -1 = ninguno
var struck := PackedFloat32Array() ## Las notas que ha pulsado el lápiz, tal como las da AudioBridge.list_plucks
var struck_for := 0.0 ## y los segundos que hace que se apoyó
var bow_mask := 0 ## Lo que sabe el motor de lo borrado; 0 = aún no tiene su gesto
var bow_down := INF ## El beat del reloj en el que se apoyó, si frotó la cuerda
var bow_up := -INF ## y en el que se levantó. La vuelta en la que se tocó ya ha sonado: espera a la siguiente
var so_far := {} ## El gesto de un soplo mientras se mide: lo que lleva hasta ahora (Bow.Hand.so_far)
var blown_for := INF ## Los beats que hace que el lápiz empezó a soplarlo; INF si no se ha tocado a mano
var opening := 0.0 ## Del filtro: 0 = reposo de su instrumento, 1 = tope
var expression := REST_EXPRESSION
var pan := 0.0 ## Donde está el trazo, en [-1, 1]; lo suaviza su capa
var spread := 0.0 ## Cuánto se abre alrededor de `pan`, en [0, 1]: solo con copias (mirror.gd)
var gesture: StrokeGesture ## Su forma, medida al terminarlo; antes, null
var points := PackedVector2Array()
var pressures := PackedFloat32Array()
var gone := PackedByteArray() ## Por punto, 1 si la goma se lo ha llevado. No se modifica: se sustituye
var shades: Array[PackedFloat32Array] = [] ## Cuánto lleva cada punto de cada matiz (shades.gd). Tampoco se modifica
var copies: Array[Transform2D] = [Transform2D.IDENTITY] ## Dónde se repite su dibujo (mirror.gd); él es el primero
var pace := Pace.LIVE ## Se pone antes de begin()
var canvas := Vector2.ZERO ## Las medidas del lienzo en el que se pinta, antes de begin(): de ellas dependen su paneo y su gesto
var mirror_center := Vector2.ZERO ## El de su simetría
var room := Vector2.ZERO ## Lo que se sale de la obra por cada lado, de lo que se veía al pintarlo (Painting.room)
var sends := Vector3.ZERO ## Lo que manda por ello a cada bus del motor, en [0, 1]

var _finished := false
var _ribbon_due := false
var _reshape_due := false
var _widths_due := false # Lo que queda ha cambiado y aún no se ha vuelto a medir
var _shades_due := false
var _unseen := false # Viene de una obra guardada y aún no tiene malla
var _flame := Color.WHITE
var _edge := Color.WHITE
var _recolor: Tween
var _fade: Tween
var _brightness := 1.0
var _look := 1.0 # Por el nivel de su instrumento
var _lit := 1.0 # 0 = apagado del todo
var grain := randf() ## Su grano: el mismo da siempre el mismo dibujo. Se pone antes de begin()
var _fresh := 1.0 # 1 mientras se dibuja
var _wet := 1.0
var _shown := Vector3(-1.0, 0.0, 0.0) # Actividad, chispa y ataque que ya conoce el shader
var _calm := -1.0 # La actividad en papel: la misma, sin sobresaltos
var _bow_glow := 0.0 # Un arco que suena solo: lo que aprieta ahora
var _bow_lit := 0.0 # cuánto se ve su rastro
var _bow_shown := false # y si el shader lo está pintando
var _bow_activity := REST_ACTIVITY # La actividad de un arco es suya, no de su capa
var _bow_calm := REST_ACTIVITY
var _drops_shown := -1 # Cuántas gotas tienen ya los dibujos
var _rung := [] # Las vueltas que enseñan sus pulsos (ring),
var _rung_arrays := [] # con qué malla
var _rung_scene := -1
var _rung_for := INF # s que hace que empezó la más reciente
var _rung_until := 0.0 # y a los que se apaga el último
var _rung_lit := 0.0 # Cuánto se ven
var _rings := false # y si los shaders los están pintando
var _pigment := Color.BLACK
var _bounds := Rect2()
var _control := Vector2.ZERO # Última posición de entrada aceptada, ya suavizada
var _last_pos := Vector2.ZERO
var _last_pressure := 0.0
var _peak := 0.0 # Lo más que se ha apretado
var _held := 0.0 # s que lleva apoyado
var _spot_shown := -1.0 # La presión de la mancha que se ve; -1 = ninguna

var _light := Node2D.new() # Los dos dibujos de la misma cinta
var _ink := Node2D.new()
var _halo := StrokeShades.new() # Los matices, debajo
var _materials: Array[ShaderMaterial] = []
var _mesh := ArrayMesh.new() # De noche
var _ink_mesh := ArrayMesh.new()
var _drop_mesh: ArrayMesh # Las gotas sueltas, la misma para las dos hojas; null si no las tiene
var _pulse_mesh: ArrayMesh # y sus pulsos, encima
var _vertices := PackedVector2Array()
var _uvs := PackedVector2Array() # x = longitud recorrida, y = distancia al eje, en píxeles
var _custom := PackedFloat32Array() # Por vértice: desplazamiento desde el eje (xy), curvatura, presión
var _beside := PackedFloat32Array() # Las secciones de antes y de después, dos ángulos cada una: hacia dónde queda y su normal
# La cinta de papel, por secciones: una por punto y varias, en abanico, donde el trazo gira de golpe.
var _ink_axis := PackedVector2Array() # Dos vértices por sección, los dos en el eje: el ancho lo pone el shader
var _ink_uvs := PackedVector2Array() # x = longitud recorrida, y = lado
var _ink_out := PackedFloat32Array() # Hacia dónde sale ese lado (xy); si está fijado a un pivote, distancia al eje y 1 o 2
var _ink_custom := PackedFloat32Array() # Medio ancho, carga, alcance de ese lado y avance hasta el pivote
var _ink_indices := PackedInt32Array()
var _sections := PackedInt32Array() # La primera sección de cada punto
var _travel := PackedFloat32Array() # Longitud recorrida en cada punto, con lo que suman los giros
var _light_widths := PackedFloat32Array() # Medio ancho en cada punto, de noche y en papel
var _ink_widths := PackedFloat32Array()
var _loads := PackedFloat32Array()
var _wholes := PackedFloat32Array() # Solo en un soplo: 0 en la punta de la cinta y 1 donde ya tiene todo su ancho
var _radii := PackedFloat32Array() # Radio de curvatura en cada punto
var _headings := PackedFloat32Array() # Rumbo de cada tramo, sin saltos de vuelta
var _indices := PackedInt32Array()


## Los materiales que comparten todos los trazos: luz, seco, acuarela y los de los matices (StrokeShades.Paint). Las
## capas de visibilidad dicen en qué hoja se ve cada dibujo.
func setup(materials: Array[ShaderMaterial], light_layer: int, ink_layer: int) -> void:
	_materials = materials
	visibility_layer = light_layer | ink_layer
	_halo.setup(materials.slice(3), light_layer, ink_layer)
	add_child(_halo)
	_light.material = materials[0]
	_light.visibility_layer = light_layer
	_ink.visibility_layer = ink_layer
	for part: Array in [[_light, _mesh], [_ink, _ink_mesh]]:
		var drawing: Node2D = part[0]
		var mesh: ArrayMesh = part[1]
		add_child(drawing)
		drawing.draw.connect(func() -> void:
				for each: ArrayMesh in [mesh, _drop_mesh, _pulse_mesh]:
					if each != null and each.get_surface_count() > 0:
						for copy in copies:
							drawing.draw_mesh(each, null, copy))


## Lo contrario de begin() y finish(): un trazo ya terminado, tal como se guardó (snapshot.gd). Lo que se dibuja espera a
## see(), porque en una obra llena es lo que más tarda; lo demás, también la goma, ya funciona.
func remake(where: PackedVector2Array, pressed: PackedFloat32Array, left: PackedByteArray, painted: Array[PackedFloat32Array], shape: StrokeGesture) -> void:
	points = where
	pressures = pressed
	gesture = shape
	drops = bow.get("drops", drops)
	_last_pos = points[-1]
	_finished = true
	_fresh = 0.0
	_wet = 0.0
	_tell(&"seed", grain)
	_ink.set_instance_shader_parameter(&"fresh", 0.0)
	show_activity(REST_ACTIVITY, 0.0, 0.0, REST_ACTIVITY)
	show_only(left)
	if not painted.is_empty():
		show_shades(painted)
	_measure(0)
	_unseen = true


## Le falta dibujarse.
func is_unseen() -> bool:
	return _unseen


func see() -> void:
	_unseen = false
	_reshape_due = true
	_shades_due = not shades.is_empty()


func begin(pos: Vector2, pressure: float) -> void:
	points.append(pos)
	pressures.append(pressure)
	_control = pos
	_last_pos = pos
	_last_pressure = pressure
	_place([pos])
	opening = pressure
	expression = lerpf(LIVE_EXPRESSION.x, LIVE_EXPRESSION.y, pressure)
	_tell(&"seed", grain)
	_ink.set_instance_shader_parameter(&"fresh", 1.0)
	show_activity(REST_ACTIVITY, 0.0, 0.0, REST_ACTIVITY)


## Repite el dibujo en simetría alrededor de `center`. Va antes de begin(): de ella depende dónde se oye.
func set_mirror(fold: int, center: Vector2) -> void:
	mirror_center = center
	copies = Mirror.copies(fold, center)
	_halo.show_copies(copies)
	_light.queue_redraw()
	_ink.queue_redraw()


## Cuáles de los campos del shader son los de su simetría (field_group.gd).
func set_fields(span: Vector2) -> void:
	_tell(&"field_span", span)


## Para unirse a una capa que ya suena: parte del reposo y no de golpe en la presión.
func start_from_rest() -> void:
	opening = 0.0
	expression = REST_EXPRESSION


## La herramienta decide el instrumento y el material; el pigmento, el color y sus notas.
func set_brush(brush: int, pigment_id: int, palette: PackedColorArray, ink: PackedColorArray) -> void:
	be_made_of(Brushes.role_of(brush, pigment_id), Brushes.BY_HAND[brush] if is_bowed else Brushes.MEDIUM[brush], pigment_id, palette, ink)


func be_made_of(role_id: int, medium_id: int, pigment_id: int, palette: PackedColorArray, ink: PackedColorArray) -> void:
	role = role_id
	medium = medium_id
	pigment = pigment_id
	_ink.material = _materials[2 if Brushes.is_wash(medium) else 1]
	_ink.set_instance_shader_parameter(&"medium", float(medium))
	if medium == Brushes.BRISTLES:
		_light.set_instance_shader_parameter(&"bristles", 1.0)
	elif medium == Brushes.LOOSE:
		_light.set_instance_shader_parameter(&"bristles", 2.0)
	elif medium == Brushes.SILK:
		_light.set_instance_shader_parameter(&"bristles", 3.0)
	elif medium == Brushes.BREATH:
		_light.set_instance_shader_parameter(&"bristles", 4.0)
	_halo.tell_ink(&"medium", float(medium))
	wear(palette, ink)


## Estos colores, de golpe.
func wear(palette: PackedColorArray, ink: PackedColorArray) -> void:
	if _recolor != null:
		_recolor.kill()
	_show_colors(palette[pigment], Palette.edge(palette, pigment), ink[pigment])


## Qué notas prefiere su color: 1 tierras, 2 cuerpo, 3 luces (Tone, en gesture.h).
func tone() -> int:
	return Palette.row_of(pigment) + 1


## Qué tramos de su recorrido siguen pintados, uno por bit y en el sentido en que se dibujó. Un tramo calla
## cuando no queda ni un punto suyo. Los de un trazo de arco son de su duración.
func mask() -> int:
	if not _finished or not gone.has(1):
		return 0xFFFFFFFF
	if is_bowed:
		return Bow.mask(bow, gone)
	var bits := 0
	var last := points.size() - 1
	for span in SPANS:
		var from := ceili(float(span * last) / SPANS)
		var to := floori(float((span + 1) * last) / SPANS)
		if from > to: # Un trazo corto tiene menos puntos que tramos: cuenta el más próximo
			from = roundi((span + 0.5) * last / SPANS)
			to = from
		for i in range(from, to + 1):
			if not gone[i]:
				bits |= 1 << span
				break
	return bits


## Pasa poco a poco a los colores de otra escena, tras `delay` segundos.
func recolor(palette: PackedColorArray, ink: PackedColorArray, delay: float) -> void:
	if _recolor != null:
		_recolor.kill() # Otra escena entró antes de terminar: sigue desde donde esté
	var from_flame := _flame
	var from_edge := _edge
	var from_pigment := _pigment
	var to_flame := palette[pigment]
	var to_edge := Palette.edge(palette, pigment)
	_recolor = _new_tween()
	_recolor.tween_method(func(t: float) -> void:
			_show_colors(from_flame.lerp(to_flame, t), from_edge.lerp(to_edge, t), from_pigment.lerp(ink[pigment], t)),
			0.0, 1.0, RECOLOR_TIME).set_delay(delay).set_trans(Tween.TRANS_SINE)


## Los cambios de color y los fundidos avanzan con animate(), no por su cuenta: así van a la par que la obra, en
## directo o a paso fijo.
func _new_tween() -> Tween:
	var tween := create_tween()
	tween.pause()
	return tween


func animate(delta: float) -> void:
	if _ribbon_due and pace == Pace.STEPS:
		_ribbon_due = false
		_rebuild()
	for tween: Tween in [_recolor, _fade]:
		if tween != null and tween.is_valid():
			tween.custom_step(delta)


## Lleva el sonido hacia su destino: el lápiz mientras se dibuja, el reposo después.
func update_sound(delta: float) -> void:
	if _lit != float(not muted):
		_lit = move_toward(lerpf(_lit, float(not muted), 1.0 - exp(-delta / GHOST_TIME)), float(not muted), 0.004)
		_show_brightness(_brightness)
	var settle := 1.0 - exp(-delta / (SETTLE_TIME if _finished else LIVE_TIME))
	if _finished:
		_fresh *= exp(-delta / FRESH_TIME)
		if _wet > 0.0:
			_wet = _wet * exp(-delta / DRY_TIME) if _wet > 0.01 else 0.0
			_ink.set_instance_shader_parameter(&"fresh", _wet)
		opening = lerpf(opening, 0.0, settle)
		expression = lerpf(expression, REST_EXPRESSION, settle)
	else:
		opening = lerpf(opening, _last_pressure, settle)
		expression = lerpf(expression,
				lerpf(LIVE_EXPRESSION.x, LIVE_EXPRESSION.y, _last_pressure), settle)


## Lo que toca su capa: actividad en [0, 1], chispa del último ataque y cuál ha sido. `calm` es la actividad
## que se ve en papel, más pausada. La tinta bajo el lápiz está siempre encendida.
func show_activity(activity: float, spark: float, strike: float, calm: float) -> void:
	var now := Vector3(maxf(activity, _fresh) * _lit, spark * _lit, strike)
	calm *= _lit
	if absf(now.x - _shown.x) > 0.004:
		_shown.x = now.x
		_light.set_instance_shader_parameter(&"activity", now.x)
		_halo.tell_light(&"activity", now.x)
	if absf(calm - _calm) > 0.004:
		_calm = calm
		_ink.set_instance_shader_parameter(&"activity", calm)
		_halo.tell_ink(&"activity", calm)
	if absf(now.y - _shown.y) > 0.004:
		_shown.y = now.y
		_tell(&"spark", now.y)
	if now.z != _shown.z:
		_shown.z = now.z
		_tell(&"strike", now.z)


## Un arco que suena solo se recorre: el lápiz que lo pintó vuelve a pasar, con su fuerza, y su rastro se apaga detrás.
## `beat`, los que hace que le tocó empezar (Bow.since_start); `sounds`, si el motor lo está tocando o acaba de hacerlo. `before`
## es su vuelta anterior, si aún se ve: los beats que hace que empezó y los que duró. `by_hand`: `beat` es del propio lápiz, que se ve
## también en pausa.
func follow_bow(delta: float, beat: float, sounds: bool, before: Vector2, playing: bool, by_hand := false) -> void:
	var path := _path()
	var length := Bow.length(path)
	var runs := playing or by_hand
	var drying := before.x < before.y + Bow.INK_AGES[-1]
	if not sounds and drying: # Lo que calla no se recorre, pero la otra acaba de secarse
		beat = INF
	var rubbing := sounds and runs and (beat < length or not _finished)
	var pen := Bow.pen_at(path, beat) if rubbing else Vector2.ZERO
	var target := pen.y if rubbing and (not _finished or by_hand or Bow.is_open(path, bow_mask, beat)) else 0.0
	_bow_glow = lerpf(_bow_glow, target, 1.0 - exp(-delta / (BOW_RISE_TIME if target > _bow_glow else BOW_FALL_TIME)))
	var trailing := beat < length + Bow.INK_AGES[-1]
	var seen := 1.0 if (sounds and trailing or drying) and runs else 0.0
	_bow_lit = lerpf(_bow_lit, seen, 1.0 - exp(-delta / (BOW_RISE_TIME if seen > 0.0 else BOW_LEAVE_TIME)))

	var active := lerpf(BOW_ACTIVITY.x, BOW_ACTIVITY.y, target) if target > 0.0 else 0.0
	if not playing:
		active = maxf(active, REST_ACTIVITY)
	_bow_activity = lerpf(_bow_activity, active, 1.0 - exp(-delta / (BOW_ACTIVITY_TIME.x if active > _bow_activity else BOW_ACTIVITY_TIME.y)))
	_bow_calm = lerpf(_bow_calm, _bow_activity, 1.0 - exp(-delta / (BOW_CALM_TIME.x if _bow_activity > _bow_calm else BOW_CALM_TIME.y)))
	show_activity(_bow_activity, 0.0, 0.0, _bow_calm)

	if _unseen or pace == Pace.BLIND:
		return
	var shows := _bow_lit > 0.004 and (trailing or drying) and not _travel.is_empty()
	if shows:
		_show_trail(&"trail", beat, length)
		_show_trail(&"trail_before", before.x, before.y)
	if shows or _bow_shown:
		var pass_by := Vector4(_bow_glow, clampf(beat - length, 0.0, LONG_AGO), _bow_lit, clampf(before.x - before.y, 0.0, LONG_AGO)) if shows else Vector4.ZERO
		_light.set_instance_shader_parameter(&"passing", pass_by)
		_tell_ink(&"passing", pass_by)
	_bow_shown = shows


## Por dónde iba el lápiz en una vuelta que empezó hace `beat` beats y duró `lasted`; infinito si no la hay.
func _show_trail(parameter: StringName, beat: float, lasted: float) -> void:
	if beat == INF:
		_light.set_instance_shader_parameter(parameter, NO_TRAIL)
		_tell_ink(parameter, NO_TRAIL)
		return
	var light := Vector4()
	var ink := Vector4()
	var path := _path()
	var blown := medium == Brushes.BREATH
	var ages := Bow.BREATH_AGES if blown else (Bow.SILK_AGES if medium == Brushes.SILK else Bow.LIGHT_AGES)
	var ink_ages := Bow.BREATH_INK_AGES if blown else Bow.INK_AGES
	for k in ages.size():
		light[k] = SPACING * Bow.pen_at(path, minf(beat - ages[k], lasted)).x
		ink[k] = _travel_at(Bow.pen_at(path, minf(beat - ink_ages[k], lasted)).x)
	if blown:
		light = Bow.run_up(light, beat, ages)
		ink = Bow.run_up(ink, beat, ink_ages)
	_light.set_instance_shader_parameter(parameter, light)
	_tell_ink(parameter, ink)


## Por dónde se recorre: su gesto o, mientras se mide, lo que lleva. Con el lápiz quieto lo que se ve es la mancha que va a dejar
## (hold), y se recorre entera, como hará después.
func _path() -> Dictionary:
	if not bow.is_empty():
		return bow
	return Bow.spread_over(so_far, SPOT - 1) if _spot_shown >= 0.0 else so_far


func _tell_ink(parameter: StringName, value: Variant) -> void:
	_ink.set_instance_shader_parameter(parameter, value)
	_halo.tell_ink(parameter, value)


## La longitud recorrida en papel hasta ese sitio de la cinta, que cuenta también lo que suman los giros.
func _travel_at(place: float) -> float:
	var i := clampi(int(place), 0, _travel.size() - 1)
	return lerpf(_travel[i], _travel[mini(i + 1, _travel.size() - 1)], clampf(place - i, 0.0, 1.0))


## Lo que se le deja oír a su instrumento (balance_sheet.gd): si calla, el trazo queda como un recuerdo.
func show_volume(volume: float) -> void:
	var look := lerpf(HUSHED, 1.0, pow(clampf(volume, 0.0, 1.0), 0.7))
	if absf(look - _look) > 0.003 or look == 1.0 and _look != 1.0:
		_look = look
		_show_brightness(_brightness)


## Apaga el trazo o lo enciende: queda como un fantasma, sin actividad. Con `at_once`, sin transición.
func mute(on: bool, at_once := false) -> void:
	muted = on
	if at_once:
		_lit = float(not on)
		_show_brightness(_brightness)


## Se va y se libera.
func fade_out() -> void:
	_fade_to(0.0, FADE_OUT_TIME)
	_fade.tween_callback(queue_free)


## Se va, pero se guarda por si Deshacer o Rehacer lo recuperan.
func erase(time := ERASE_TIME) -> void:
	_fade_to(0.0, time)
	_fade.tween_callback(hide)


## Vuelve tras erase(), con los colores de la escena que suena ahora.
func restore(palette: PackedColorArray, ink: PackedColorArray) -> void:
	wear(palette, ink)
	show()
	_fade_to(1.0, RETURN_TIME)


func _fade_to(level: float, time: float) -> void:
	if _fade != null:
		_fade.kill()
	_fade = _new_tween()
	_fade.tween_method(func(value: float) -> void:
			_show_brightness(value), _brightness, level, time)


## La luz pasa de blanco y la acuarela tiñe por capas: para que se note que bajan, tienen que bajar mucho más.
func _show_brightness(value: float) -> void:
	_brightness = value
	var look := minf(_look, lerpf(GHOST, 1.0, _lit))
	var light := value * pow(look, DEEP_HUSH)
	var tint := light if Brushes.is_wash(medium) else value * look
	_light.set_instance_shader_parameter(&"brightness", light)
	_halo.tell_light(&"brightness", light)
	_ink.set_instance_shader_parameter(&"brightness", tint)
	_halo.tell_ink(&"brightness", tint)


func extend_to(pos: Vector2, pressure: float) -> void:
	_last_pos = pos
	_place([pos])
	_last_pressure = pressure
	_peak = maxf(_peak, pressure)
	if points.size() == 1:
		pressures[0] = pressure # La pulsación no trae presión real; el movimiento sí
	var distance := _control.distance_to(pos)
	if distance < MIN_INPUT_DISTANCE:
		return
	_spot_shown = -1.0 # La cinta se rehace encima
	# Bézier cuadrática entre puntos medios: tangente continua y casi sin retraso.
	var next := _control.lerp(pos, clampf(distance / STEADY_DISTANCE, 0.4, 1.0))
	var from := points[-1]
	var to := (_control + next) * 0.5
	var steps := ceili((from.distance_to(_control) + _control.distance_to(to)) / 2.0)
	for i in range(1, steps + 1):
		var t := float(i) / steps
		_walk_to(from.lerp(_control, t).lerp(_control.lerp(to, t), t), pressure)
	_control = next
	if pace == Pace.LIVE:
		_rebuild()
	else:
		_ribbon_due = true


## El lápiz se levanta. Con `spot`, un arco que no se ha movido deja su mancha en lugar de ser un roce. Unas gotas sueltas valen
## siempre: ya han sonado.
func finish(spot := false) -> void:
	_walk_to(_control, _last_pressure)
	_walk_to(_last_pos, _last_pressure)
	if is_plucked:
		if points.size() < DOT:
			_lay_dot()
			bow = Bow.spread_over(bow, points.size() - 1)
		drops = bow.drops
	elif spot and not is_long_enough():
		_lay_spot()
		bow = Bow.spread_over(bow, points.size() - 1)
	_ribbon_due = false
	if pace == Pace.BLIND:
		_measure(0)
	else:
		_rebuild()
	_finished = true
	gone.resize(points.size())
	if is_plucked:
		_show_drops(true)
	_bounds = Rect2(points[0], Vector2.ZERO)
	for point in points:
		_bounds = _bounds.expand(point)
	_place(points)
	gesture = StrokeGesture.measure(points, canvas)


## El lápiz sigue apoyado. Un arco suena aunque no se mueva, así que tiene que verse: enseña ya la mancha que va a dejar.
func hold(delta: float) -> void:
	_held += delta
	if is_plucked:
		_show_drops()
		return
	var shown := snappedf(_peak, 0.04)
	if not is_bowed or _held < Bow.QUIET_TIME or pace == Pace.BLIND or shown == _spot_shown or is_long_enough():
		return
	_spot_shown = shown
	var real := [points, pressures]
	_lay_spot()
	_rebuild()
	points = real[0]
	pressures = real[1]
	_forget_mesh() # Se ve, pero si el lápiz echa a andar la cinta empieza de cero


## Una pincelada mínima, centrada en el lápiz, con lo más que se haya apretado.
func _lay_spot() -> void:
	var toward := _last_pos - points[0]
	var way := toward.normalized() if toward.length() > 4.0 else Vector2.from_angle(SPOT_SLANT)
	var middle := 0.5 * (points[0] + _last_pos)
	var pressure := _peak if _peak > 0.0 else pressures[0]
	points = PackedVector2Array()
	pressures = PackedFloat32Array()
	for i in SPOT:
		points.append(middle + SPACING * (i - 0.5 * (SPOT - 1)) * way)
		pressures.append(pressure)
	_forget_mesh()


## Un toque: la gota, justo donde se apoyó el lápiz. Si en tan poco sitio ha cruzado otra cuerda, una a cada lado.
func _lay_dot() -> void:
	var toward := _last_pos - points[0]
	var way := toward.normalized() if toward.length() > 1.0 else Vector2.from_angle(SPOT_SLANT)
	var middle := points[0] if bow.drops.size() <= Bow.DROP else 0.5 * (points[0] + _last_pos)
	var pressure := maxf(_peak, pressures[0])
	points = PackedVector2Array()
	pressures = PackedFloat32Array()
	@warning_ignore("integer_division")
	for i in DOT:
		points.append(middle + SPACING * (i - DOT / 2) * way)
		pressures.append(pressure)
	_loads.clear() # Se mide desde el principio


func _forget_mesh() -> void:
	_vertices.clear()
	_indices.clear()
	_sections.clear()


## Por dónde va el lápiz a lo largo de la cinta, en puntos.
func reach() -> float:
	return points.size() - 1 + points[-1].distance_to(_last_pos) / SPACING


## Lo que oye un arco con el lápiz en `pos`: su altura en el lienzo, de 0 abajo a 1 arriba, y su paneo. Con copias sigue siendo
## una sola voz, en el centro.
func bow_at(pos: Vector2) -> Vector2:
	return Vector2(clampf(1.0 - pos.y / canvas.y, 0.0, 1.0), _pan_at(pos.x) if copies.size() == 1 else 0.0)


func center() -> Vector2:
	return _bounds.get_center()


## Lo que se sale de una obra de `size` por el lado que más, con sus copias y sin contar lo que quede fuera de `seen`.
func room_in(seen: Rect2, size: Vector2) -> Vector2:
	var most := Vector2.ZERO
	if Rect2(Vector2.ZERO, size).encloses(seen):
		return most
	for i: int in _drops_left() if is_plucked else PackedInt32Array(range(points.size())):
		var at := _drop_at(i) if is_plucked else points[i]
		var reach := maxf(drop_radius(i, false), drop_radius(i, true)) if is_plucked else maxf(half_width_at(i, false), half_width_at(i, true))
		for copy in copies:
			most = most.max(LandShape.overhang(Rect2(copy * at, Vector2.ZERO).grow(reach), seen, size))
	return most


func is_long_enough() -> bool:
	return is_plucked or (points.size() - 1) * SPACING + points[-1].distance_to(_last_pos) >= MIN_LENGTH


## Distancia mínima al trazo en reposo, la misma referencia que usa el shader. Más allá
## de `reach` no hace falta precisión y devuelve INF.
func distance_to(pos: Vector2, reach := INF) -> float:
	if _finished and reach < INF and not _bounds.grow(reach).has_point(pos):
		return INF
	var nearest := INF
	for i in range(1, points.size()):
		if _is_cut(i):
			continue
		var closest := Geometry2D.get_closest_point_to_segment(pos, points[i - 1], points[i])
		nearest = minf(nearest, pos.distance_squared_to(closest))
	return sqrt(nearest)


## Como distance_to(), pero desde la copia más cercana.
func nearest_to(pos: Vector2, reach := INF) -> float:
	var nearest := INF
	for copy in copies:
		nearest = minf(nearest, distance_to(copy * pos, minf(reach, nearest)))
	return nearest


## Lo que le falta a `pos` para tocar la cinta que se ve, o una de sus gotas, en cualquiera de sus copias: 0 o menos, encima de ella.
## INF si no llega a `reach`. Lo borrado no cuenta.
func gap_to(pos: Vector2, reach: float, in_ink: bool) -> float:
	var widest := INK_HALF_WIDTH[medium].y if in_ink else LIGHT_HALF_WIDTH.y
	var nearest := INF
	var touches := _touches(pos, widest + reach)
	if not touches.is_empty():
		_know_widths()
	for at in touches:
		for i in range(1, 0 if is_plucked else points.size()):
			if not _is_cut(i):
				var closest := Geometry2D.get_closest_point_to_segment(at, points[i - 1], points[i])
				nearest = minf(nearest, at.distance_to(closest) - BODY * maxf(half_width_at(i - 1, in_ink), half_width_at(i, in_ink)))
		for i in _drops_left():
			nearest = minf(nearest, at.distance_to(_drop_at(i)) - drop_radius(i, in_ink))
	return nearest if nearest < reach else INF


## Dónde caería el lápiz sobre el trazo original si toca una copia: los sitios a menos de `margin` de él. Las copias son
## un grupo, así que deshacer cada una da otra de ellas.
func _touches(pos: Vector2, margin: float) -> PackedVector2Array:
	var box := _bounds.grow(margin)
	var found := PackedVector2Array()
	for copy in copies:
		var at := copy * pos
		if box.has_point(at):
			found.append(at)
	return found


## Borra el trozo de trazo que toca la goma en `pos`, en cualquiera de sus copias, de lado a lado: cuenta la cinta que
## se ve, no solo su eje.
## Devuelve si ha quitado algo. Lo borrado es una marca por punto: el trazo conserva su sitio y su capa.
func cut(pos: Vector2, radius: float, in_ink: bool) -> bool:
	var widest := INK_HALF_WIDTH[medium].y if in_ink else LIGHT_HALF_WIDTH.y
	var touches := _touches(pos, 1.2 * widest + radius)
	if points.size() < 2 or touches.is_empty():
		return false
	_know_widths()
	var left: PackedByteArray # Una copia: quien guardó la anterior para Deshacer la conserva intacta
	for at in touches:
		for i in 0 if is_plucked else points.size():
			var to := at - points[i]
			if gone[i] or absf(to.x) + absf(to.y) > 1.5 * (radius + widest):
				continue
			var along := Vector2.from_angle(_headings[mini(i, _headings.size() - 1)])
			if absf(to.dot(along)) <= radius and absf(to.cross(along)) <= radius + BODY * half_width_at(i, in_ink):
				if left.is_empty():
					left = gone.duplicate()
				left[i] = 1
		for i in _drops_left(): # Una gota se va entera en cuanto la toca, y con ella su nota
			if at.distance_to(_drop_at(i)) <= radius + BODY * drop_radius(i, in_ink):
				if left.is_empty():
					left = gone.duplicate()
				_take_drop(i, left)
	if left.is_empty():
		return false
	if not is_plucked:
		_drop_crumbs(left)
	elif not range(0, drops.size(), Bow.DROP).any(func(i: int) -> bool: return not left[Bow.drop_point(drops[i + 1], left.size())]):
		left.fill(1) # Un recorrido sin gotas no es nada
	show_only(left)
	return true


# --- Gotas sueltas -------------------------------------------------------------------


## Las que se ven, por su sitio en `drops`: mientras se dibuja, aquellas a las que ya ha llegado el lápiz; después, las que
## conservan su punto.
func _drops_left() -> PackedInt32Array:
	var left := PackedInt32Array()
	var until := reach() + 0.01 if not _finished and not drops.is_empty() else 0.0
	for i in range(0, drops.size(), Bow.DROP):
		if not gone[Bow.drop_point(drops[i + 1], gone.size())] if _finished else (i == 0 or drops[i + 1] <= until):
			left.append(i)
	return left


func _drop_at(i: int) -> Vector2:
	return _point_at(drops[i + 1])


func _point_at(place: float) -> Vector2:
	place = clampf(place, 0.0, points.size() - 1)
	var before := int(place)
	return points[before].lerp(points[mini(before + 1, points.size() - 1)], place - before)


## La fuerza de la nota, dentro de lo que deja la punta: a cualquiera suena igual.
func drop_radius(i: int, in_ink: bool) -> float:
	return _radius_of(drops[i + 2], in_ink)


func _radius_of(strength: float, in_ink: bool) -> float:
	var span := Brushes.NIBS[nib]
	var room := INK_HALF_WIDTH[Brushes.LOOSE] if in_ink else DROP_RADIUS
	return lerpf(room.x, room.y, lerpf(span.x, span.y, strength))


## Marca en `left` lo que se lleva una gota: toda su parte del recorrido. Ahí ya no se ve nada, así que con otro acorde tampoco
## puede sonar.
func _take_drop(i: int, left: PackedByteArray) -> void:
	for k in _part_of(i):
		left[k] = 1


## Los puntos del recorrido que tiene más cerca que las demás.
func _part_of(i: int) -> PackedInt32Array:
	var last := points.size() - 1
	var own := Bow.drop_point(drops[i + 1], points.size())
	var from := 0
	var to := last
	if i > 0: # Dos muy juntas: ninguna se lleva el sitio de la otra
		from = maxi(ceili(0.5 * (drops[i + 1 - Bow.DROP] + drops[i + 1])), Bow.drop_point(drops[i + 1 - Bow.DROP], points.size()) + 1)
	if i + Bow.DROP < drops.size():
		to = mini(floori(0.5 * (drops[i + 1] + drops[i + 1 + Bow.DROP])), Bow.drop_point(drops[i + 1 + Bow.DROP], points.size()) - 1)
	return PackedInt32Array(range(mini(from, own), maxi(to, own) + 1))


## Un toque no tiene recorrido: es solo su gota.
func _is_dot() -> bool:
	return points.size() <= DOT


## Rehace su dibujo si han cambiado las que se ven.
func _show_drops(always := false) -> void:
	if not is_plucked or pace == Pace.BLIND or _unseen:
		return
	var left := _drops_left()
	if left.size() == _drops_shown and not (_finished and always):
		return
	_drops_shown = left.size()
	_rung = [] # Las que se están erizando, también
	if _drop_mesh == null:
		_drop_mesh = ArrayMesh.new()
	_fill_drops(_drop_mesh, _drop_arrays(left))


func _fill_drops(mesh: ArrayMesh, arrays: Array) -> void:
	mesh.clear_surfaces()
	if not arrays[Mesh.ARRAY_VERTEX].is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
				Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
				| Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
		mesh.custom_aabb = mesh.get_aabb().grow(OVERFLOW)
	_light.queue_redraw()
	_ink.queue_redraw()


## Las gotas en reposo.
func _drop_arrays(left: PackedInt32Array) -> Array:
	var arrays := _no_drops()
	for i in left:
		_add_drop(arrays, drops[i + 1], drops[i + 2], _chance_of(i), DROP_FLAG)
	return arrays


## El azar de una gota, en (0, 1]. Su pulso lo repite: así tienen la misma forma.
func _chance_of(i: int) -> float:
	return 0.01 + 0.99 * fposmod(sin(12.9898 * (i + 1) + 78.233 * grain) * 43758.5453, 1.0)


static func _no_drops() -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector2Array() # El centro, en los cuatro vértices: el shader abre el cuadro, que viaja entero
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array() # Qué esquina es
	arrays[Mesh.ARRAY_CUSTOM0] = PackedFloat32Array() # Radio de noche y en papel, hacia dónde iba el lápiz, y DROP_FLAG o PULSE_FLAG más la fuerza
	arrays[Mesh.ARRAY_CUSTOM1] = PackedFloat32Array() # De un pulso, a los cuántos segundos empieza y sus púas; el azar y lo que se estira
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array()
	return arrays


func _add_drop(arrays: Array, place: float, strength: float, chance: float, flag: float, from := 0.0, spikes := 0) -> void:
	var at := _point_at(place)
	var toward := fposmod(chance * 91.0, 1.0) * TAU
	var stretch := DOT_STRETCH
	if not _is_dot():
		var middle := clampi(int(place), 0, points.size() - 1)
		toward = (points[mini(middle + 2, points.size() - 1)] - points[maxi(middle - 1, 0)]).angle()
		stretch = DROP_STRETCH
	var first := PackedFloat32Array([_radius_of(strength, false), _radius_of(strength, true), toward, flag + strength])
	var second := PackedFloat32Array([from, spikes, chance, stretch])
	var start: int = arrays[Mesh.ARRAY_VERTEX].size()
	for corner: Vector2 in [Vector2(-1.0, -1.0), Vector2(1.0, -1.0), Vector2(-1.0, 1.0), Vector2(1.0, 1.0)]:
		arrays[Mesh.ARRAY_VERTEX].append(at)
		arrays[Mesh.ARRAY_TEX_UV].append(corner)
		arrays[Mesh.ARRAY_CUSTOM0].append_array(first)
		arrays[Mesh.ARRAY_CUSTOM1].append_array(second)
	arrays[Mesh.ARRAY_INDEX].append_array(PackedInt32Array([start, start + 1, start + 2, start + 1, start + 3, start + 2]))


## Sus gotas se erizan cuando suena su nota. `turns`, las vueltas que aún se ven, de la más reciente a la más antigua: [cuál es, los
## segundos que hace que empezó]. `notes_of` da las notas de una (AudioBridge.list_plucks); `spb`, los segundos de un beat; `lit`, cuánto
## se tienen que ver. `flows`: el tiempo no ha dado un salto desde el paso anterior.
func ring(delta: float, turns: Array, notes_of: Callable, scene: int, spb: float, lit: float, flows: bool) -> void:
	_rung_lit = 1.0 if turns.any(func(turn: Array) -> bool: return turn[0] == BY_HAND) else lerpf(_rung_lit, lit, 1.0 - exp(-delta / (BOW_RISE_TIME if lit > _rung_lit else BOW_LEAVE_TIME)))
	if not turns.is_empty():
		var now := turns.map(func(turn: Array) -> float: return turn[0])
		now.append_array([scene, bow_mask, struck.size(), spb])
		if now != _rung:
			_rebuild_pulses(turns, notes_of, spb, _rung_for + delta if flows and scene != _rung_scene else INF)
			_rung = now
			_rung_scene = scene
		_rung_for = turns[0][1]
	elif flows: # Entra otra escena: lo que aún suena de la anterior acaba a su paso
		_rung_for += delta
	else:
		_rung_for = INF
	var rings := _rung_for < _rung_until and _rung_lit * _lit > 0.004
	if rings or _rings:
		var chime := Vector2(_rung_for, _rung_lit * _lit) if rings else Vector2.ZERO
		_light.set_instance_shader_parameter(&"chime", chime)
		_ink.set_instance_shader_parameter(&"chime", chime)
	_rings = rings


## Un cuadro por nota. `gone_by`: los segundos que llevaba lo que quedase de la escena anterior; INF si no hay nada que conservar.
func _rebuild_pulses(turns: Array, notes_of: Callable, spb: float, gone_by: float) -> void:
	var arrays := _no_drops()
	_rung_until = 0.0
	var keeps := gone_by < LONGEST_PULSE + Bow.length(bow) * spb and not _rung_arrays.is_empty() if not bow.is_empty() else false
	for turn: Array in turns:
		if keeps and turn[0] == BY_HAND and BY_HAND in _rung: # Va con lo que se conserva
			continue
		var notes: PackedFloat32Array = notes_of.call(turn[0])
		var taken := PackedInt32Array()
		@warning_ignore("integer_division")
		var count := notes.size() / 4
		for k in count:
			var place := notes[4 * k + 1]
			var strength := notes[4 * k + 2]
			var from: float = notes[4 * k] * spb - (turn[1] - turns[0][1])
			var life := LIFE * FALL[role] * lerpf(0.85, 1.15, strength)
			if from + life <= 0.0 or not _finished and place > reach() + 0.01:
				continue
			var i := _drop_of(place, float(k) / maxi(count - 1, 1), taken)
			var chance := _chance_of(i if i >= 0 else 1000 + k)
			if i >= 0:
				taken.append(i)
				place = drops[i + 1]
				strength = drops[i + 2]
			if _finished and gone[Bow.drop_point(place, gone.size())]: # Donde ya no se ve nada, nada se eriza
				continue
			_add_drop(arrays, place, strength, chance, PULSE_FLAG, from, spikes_of(role, notes[4 * k + 3]))
			_rung_until = maxf(_rung_until, from + life)
	if keeps:
		_keep_pulses(arrays, gone_by - turns[0][1])
	var same := not _rung_arrays.is_empty() and range(Mesh.ARRAY_MAX).all(func(part: int) -> bool: return arrays[part] == _rung_arrays[part])
	_rung_arrays = arrays
	if same: # Casi siempre vuelve igual
		return
	if _pulse_mesh == null:
		_pulse_mesh = ArrayMesh.new()
	_fill_drops(_pulse_mesh, arrays)


## Añade los pulsos que ya había, que empezaron `earlier` segundos antes de lo que dicen.
func _keep_pulses(arrays: Array, earlier: float) -> void:
	var start: int = arrays[Mesh.ARRAY_VERTEX].size()
	var second: PackedFloat32Array = _rung_arrays[Mesh.ARRAY_CUSTOM1].duplicate()
	for vertex in range(0, second.size(), 4):
		second[vertex] -= earlier
		_rung_until = maxf(_rung_until, second[vertex] + LONGEST_PULSE)
	for part: int in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_CUSTOM0]:
		arrays[part].append_array(_rung_arrays[part])
	arrays[Mesh.ARRAY_CUSTOM1].append_array(second)
	for index: int in _rung_arrays[Mesh.ARRAY_INDEX]:
		arrays[Mesh.ARRAY_INDEX].append(start + index)


## La gota que eriza una nota pulsada en `place`; -1 si cae entre dos, que con otro acorde las cuerdas son otras. Las de un toque van
## por orden, y `part` es el suyo, en [0, 1].
func _drop_of(place: float, part: float, taken: PackedInt32Array) -> int:
	if drops.is_empty():
		return -1
	if _is_dot():
		@warning_ignore("integer_division")
		return Bow.DROP * roundi(part * (drops.size() / Bow.DROP - 1))
	var found := -1
	var nearest := INF
	for i in range(0, drops.size(), Bow.DROP):
		var away := absf(drops[i + 1] - place)
		if away < nearest and i not in taken:
			nearest = away
			found = i
	return found if found >= 0 and SPACING * nearest <= DROP_GRIP * drop_radius(found, true) else -1


static func spikes_of(role_id: int, midi: float) -> int:
	var span: Array = SPIKES[role_id]
	return clampi(span[0] + int((span[1] - span[0] + 1) * (midi - span[2]) / (span[3] - span[2] + 1)), span[0], span[1])


## Pinta un matiz en la parte del trazo que toca el pincel. La presión pone el tope, así que repasar no lo suma.
## Devuelve si ha cambiado algo.
func paint_shade(kind: int, pos: Vector2, radius: float, pressure: float, in_ink: bool) -> bool:
	var top := Shades.strength_at(pressure, FULL_PRESSURE)
	return _change_shade(kind, pos, radius, in_ink, func(value: float, away: float) -> float:
			return maxf(value, top * smoothstep(1.05, 0.45, away)))


## Lo contrario: la goma, con un pincel de matices en la mano. El trazo se queda.
func lift_shade(kind: int, pos: Vector2, radius: float, in_ink: bool) -> bool:
	if shades.is_empty():
		return false
	return _change_shade(kind, pos, radius, in_ink, func(value: float, away: float) -> float:
			value *= smoothstep(0.55, 1.05, away)
			return value if value > 0.05 else 0.0)


## `change` recibe lo que lleva un punto y a qué distancia está del pincel (1 = en su borde).
func _change_shade(kind: int, pos: Vector2, radius: float, in_ink: bool, change: Callable) -> bool:
	var widest := INK_HALF_WIDTH[medium].y if in_ink else LIGHT_HALF_WIDTH.y
	var touches := _touches(pos, 1.2 * widest + radius)
	if points.size() < 2 or touches.is_empty():
		return false
	_know_widths()
	var changed: PackedFloat32Array # Una copia, como en cut()
	for i in _drops_left() if is_plucked else PackedInt32Array(): # Una gota lo toma entera, y entre ellas no hay nada que mojar
		var away := INF
		for at in touches:
			away = minf(away, at.distance_to(_drop_at(i)))
		var reach := radius + BRUSHED * drop_radius(i, in_ink)
		var before := _shade(kind)[Bow.drop_point(drops[i + 1], points.size())]
		var after: float = change.call(before, away / reach) if away < reach else before
		if absf(after - before) > 0.004:
			if changed.is_empty():
				changed = _shade(kind).duplicate()
			for k in _part_of(i):
				changed[k] = after
	for i in 0 if is_plucked else points.size():
		var away := INF
		for at in touches: # Junto a un eje el pincel toca dos copias: cuenta la más cercana, no las dos
			away = minf(away, at.distance_to(points[i]))
		if gone[i] or away > radius + widest:
			continue
		var reach := radius + BRUSHED * half_width_at(i, in_ink)
		if away >= reach:
			continue
		var before := shades[kind][i] if not shades.is_empty() else 0.0
		var after: float = change.call(before, away / reach)
		if absf(after - before) > 0.004:
			if changed.is_empty():
				changed = _shade(kind).duplicate()
			changed[i] = after
	if changed.is_empty():
		return false
	var all := shades.duplicate()
	if all.is_empty():
		for other in Shades.COUNT:
			all.append(_shade(other))
	all[kind] = changed
	show_shades(all)
	return true


## Lo que lleva cada punto de un matiz, también si no se ha pintado ninguno.
func _shade(kind: int) -> PackedFloat32Array:
	if not shades.is_empty():
		return shades[kind]
	var none := PackedFloat32Array()
	none.resize(points.size())
	return none


## Lleva estos matices; vacío, ninguno.
func show_shades(values: Array[PackedFloat32Array]) -> void:
	shades = values
	_measure_sends()
	_shades_due = true


## Lo pintado, en proporción a lo que queda del trazo: un matiz a medias se oye a medias.
func _measure_sends() -> void:
	sends = Vector3.ZERO
	if is_plucked:
		var left := _drops_left()
		for kind in shades.size():
			var each := Array(left).map(func(i: int) -> float: return shades[kind][Bow.drop_point(drops[i + 1], points.size())])
			sends[kind] = pow(each.reduce(func(sum: float, value: float) -> float: return sum + value, 0.0) / maxi(left.size(), 1), Shades.SEND_CURVE)
		return
	for kind in shades.size():
		var sum := 0.0
		for i in points.size():
			if not gone[i]:
				sum += shades[kind][i]
		sends[kind] = pow(sum / maxi(points_left(), 1), Shades.SEND_CURVE)


func _rebuild_shades() -> void:
	_shades_due = false
	if is_gone() or _sections.is_empty() and not is_plucked:
		return
	var none := shades.is_empty()
	var painted: Array[PackedFloat32Array] = []
	for kind in Shades.COUNT:
		painted.append(_shade(kind))
	if is_plucked:
		_shade_drops(painted)
		return
	var until_cut := _until_cut()
	_halo.rebuild_halo(false, points, _seen_widths(false), _loads, until_cut, painted)
	_halo.rebuild_halo(true, points, _seen_widths(true), _loads, until_cut, painted)
	if none or painted[Shades.ECHO].count(0.0) == points.size():
		_halo.rebuild_echo([], Vector2.ZERO)
		return
	var amounts := PackedColorArray()
	amounts.resize(_ink_axis.size())
	for i in points.size():
		var amount := Color(1.0, 1.0, 1.0, painted[Shades.ECHO][i] * smoothstep(0.0, 5.0, until_cut[i]))
		for vertex in range(2 * _sections[i], 2 * _sections[i + 1] if i + 1 < points.size() else amounts.size()):
			amounts[vertex] = amount
	var arrays := _ink_arrays()
	arrays[Mesh.ARRAY_COLOR] = amounts
	_halo.rebuild_echo(arrays, StrokeShades.echo_step(points, _seen_widths(true), gone))


## Los matices de unas gotas sueltas: cada una lleva los suyos alrededor, y entre ellas no hay nada.
func _shade_drops(painted: Array[PackedFloat32Array]) -> void:
	var left := _drops_left()
	var where := PackedVector2Array()
	var radii: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()] # De noche y en papel: no son redondas, y el agua llega hasta donde más se encogen
	var whole_radii := PackedFloat32Array()
	var loads := PackedFloat32Array()
	var until_cut := PackedFloat32Array()
	var amounts: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
	var echoes := PackedColorArray()
	for i in left: # Un tramo sin apenas largo y, detrás, un corte que la separa de la siguiente
		var at := _drop_at(i)
		var point := Bow.drop_point(drops[i + 1], points.size())
		where.append_array(PackedVector2Array([at, at + Vector2(0.01, 0.0), at]))
		until_cut.append_array(PackedFloat32Array([INF, INF, 0.0]))
		for k in 3:
			radii[0].append(drop_radius(i, false))
			radii[1].append(DROP_WAIST * drop_radius(i, true))
			whole_radii.append(drop_radius(i, true))
			loads.append(lerpf(0.35, 1.0, drops[i + 2]))
			for kind in Shades.COUNT:
				amounts[kind].append(painted[kind][point])
		for k in 4:
			echoes.append(Color(1.0, 1.0, 1.0, painted[Shades.ECHO][point]))
	_halo.rebuild_halo(false, where, radii[0], loads, until_cut, amounts)
	_halo.rebuild_halo(true, where, radii[1], loads, until_cut, amounts)
	if amounts[Shades.ECHO].count(0.0) == amounts[Shades.ECHO].size():
		_halo.rebuild_echo([], Vector2.ZERO)
		return
	var arrays := _drop_arrays(left)
	arrays[Mesh.ARRAY_COLOR] = echoes
	var whole := PackedByteArray()
	whole.resize(where.size())
	_halo.rebuild_echo(arrays, StrokeShades.echo_step(where, whole_radii, whole))


## Un resto de un par de puntos no es un trazo: es una mota.
func _drop_crumbs(left: PackedByteArray) -> void:
	var from := 0
	for i in left.size() + 1:
		if i < left.size() and not left[i]:
			continue
		if i - from < MIN_PIECE:
			for k in range(from, i):
				left[k] = 1
		from = i + 1


## Deja a la vista solo los puntos sin marcar en `left`.
func show_only(left: PackedByteArray) -> void:
	gone = left
	if is_gone():
		return # Se queda como estaba mientras se desvanece
	var kept := PackedVector2Array()
	for i in points.size():
		if gone[i]:
			continue
		_bounds = _bounds.expand(points[i]) if not kept.is_empty() else Rect2(points[i], Vector2.ZERO)
		kept.append(points[i])
	_place(kept)
	_measure_sends()
	_widths_due = true
	_reshape_due = true


## Junto a un corte la cinta es más fina, y de eso depende lo que se lleve la goma en el siguiente toque. Se mide antes de
## cada uno, sin esperar a tidy(): si no, borrar dependería de cuántas muestras del lápiz caen en cada fotograma.
func _know_widths() -> void:
	if _widths_due and not is_gone():
		_widths_due = false
		_measure(0)


## Rehace lo que se ve tras la goma y los matices. Una vez por fotograma, por muchas muestras que lleguen del lápiz.
func tidy() -> void:
	if pace == Pace.BLIND:
		_know_widths()
		_reshape_due = false
		_shades_due = false
		return
	if _unseen:
		_know_widths() # La goma ha pasado antes de que se viera
		_reshape_due = false
		return
	if _reshape_due:
		_reshape()
	if _shades_due:
		_rebuild_shades()


func is_gone() -> bool:
	return points_left() == 0


func points_left() -> int:
	return points.size() - gone.count(1)


func _reshape() -> void:
	_reshape_due = false
	if is_gone():
		return
	_widths_due = false # Se miden al rehacer la malla
	_forget_mesh()
	_rebuild()
	_show_drops(true)


## ¿Falta el tramo que llega al punto `i`?
func _is_cut(i: int) -> bool:
	return _finished and (gone[i] or gone[maxi(i - 1, 0)])


## Hasta dónde se ve, en reposo. En un soplo, la cinta es mucho más ancha: deja sitio al vaho.
func half_width_at(i: int, in_ink: bool) -> float:
	return (_ink_widths[i] if in_ink else _light_widths[i]) * _part_seen(in_ink)


func _part_seen(in_ink: bool) -> float:
	return (BREATH_AT_REST.y if in_ink else BREATH_AT_REST.x) if medium == Brushes.BREATH else 1.0


## Lo mismo, de todos los puntos.
func _seen_widths(in_ink: bool) -> PackedFloat32Array:
	var widths := _ink_widths if in_ink else _light_widths
	if medium != Brushes.BREATH:
		return widths
	var seen := widths.duplicate()
	for i in seen.size():
		seen[i] *= _part_seen(in_ink)
	return seen


func _tell(parameter: StringName, value: Variant) -> void:
	_light.set_instance_shader_parameter(parameter, value)
	_ink.set_instance_shader_parameter(parameter, value)
	_halo.tell_light(parameter, value)
	_halo.tell_ink(parameter, value)


func _show_colors(flame: Color, edge: Color, ink: Color) -> void:
	_flame = flame
	_edge = edge
	_pigment = ink
	_light.set_instance_shader_parameter(&"flame_color", flame)
	_light.set_instance_shader_parameter(&"edge_color", edge)
	_ink.set_instance_shader_parameter(&"pigment", ink)
	_halo.tell_light(&"flame_color", flame)
	_halo.tell_ink(&"pigment", ink)


## Dónde se oye lo que hay en `where`. Un trazo con copias es simétrico: suena centrado y se abre hasta donde
## se ven ellas.
func _place(where: PackedVector2Array) -> void:
	if copies.size() == 1:
		var sum := 0.0
		for point in where:
			sum += point.x
		pan = _pan_at(sum / where.size())
		return
	var reach := 0.0
	var count := 0
	@warning_ignore("integer_division")
	for i in range(0, where.size(), 1 + where.size() / 32): # Con unas cuantas muestras basta
		for copy in copies:
			reach += absf(_pan_at((copy * where[i]).x))
			count += 1
	pan = 0.0
	spread = Mirror.spread_at(reach / count)


func _pan_at(x: float) -> float:
	return clampf(2.0 * x / canvas.x - 1.0, -1.0, 1.0)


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
	if is_plucked: # No lleva cinta
		var known := _loads.size() if not _finished and _loads.size() <= count else 0
		_measure(maxi(known - LIVE_TAIL, 0) if known >= FULL_TIPS else 0, maxi(known - 1, 0))
		_show_drops()
		if not shades.is_empty():
			_rebuild_shades()
		return
	_vertices.resize(count * 2)
	_uvs.resize(count * 2)
	_custom.resize(count * 8)
	_beside.resize(count * 8)
	_radii.resize(count)
	# Mientras las puntas crecen cambia la cinta entera, que aún es corta.
	var first := maxi(built - LIVE_TAIL, 0) if built >= FULL_TIPS else 0
	_measure(first, maxi(built - 1, 0))
	for i in range(first, count):
		_radii[i] = _radius_at(i)
	for i in range(first, count):
		var normal := Vector2.from_angle(_heading_at(i)).orthogonal()
		var half_width := _light_widths[i]
		# Cerca de una curva cerrada la cinta solo cabe si se estrecha poco a poco.
		var room := INF
		for j in range(maxi(i - BEND_REACH, 0), mini(i + BEND_REACH + 1, count)):
			room = minf(room, _radii[j] + 0.8 * SPACING * absi(i - j))
		for edge in 2:
			var side := -1.0 if edge == 0 else 1.0
			var offset := normal * half_width * side
			var vertex := 2 * i + edge
			_vertices[vertex] = points[i] + offset
			# Del segundo, el shader solo lee el signo; en un soplo, además, lo entera que está ahí la cinta.
			_uvs[vertex] = Vector2(i * SPACING, side * (1.0 + _wholes[i] if medium == Brushes.BREATH else half_width))
			_custom[4 * vertex] = offset.x
			_custom[4 * vertex + 1] = offset.y
			_custom[4 * vertex + 2] = 1.0 / room
			_custom[4 * vertex + 3] = _loads[i]
	_meet_neighbours(first)
	_indices.resize(6 * maxi(first - 1, 0)) # Como en _rebuild_ink()
	var edges := _light_edges(maxi(first - 1, 0))
	for i in range(maxi(first, 1), count):
		var before := edges
		edges = _light_edges(i)
		if not _is_cut(i):
			_indices.append_array(_split(2 * (i - 1), before[0], before[1], edges[0], edges[1]))

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _vertices
	arrays[Mesh.ARRAY_TEX_UV] = _uvs
	arrays[Mesh.ARRAY_CUSTOM0] = _custom
	arrays[Mesh.ARRAY_CUSTOM1] = _beside
	arrays[Mesh.ARRAY_INDEX] = _indices
	_mesh.clear_surfaces()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
			| Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
	_mesh.custom_aabb = _mesh.get_aabb().grow(OVERFLOW) # Los campos la mueven en la GPU
	_light.queue_redraw()
	_rebuild_ink(first)
	if not shades.is_empty():
		_rebuild_shades()


## El rumbo, el ancho y la carga desde el punto `first`: todo lo que hay que saber del trazo sin llegar a dibujarlo. Antes
## de `turned`, el rumbo ya se conocía.
func _measure(first: int, turned := first) -> void:
	var count := points.size()
	if count < 2:
		return
	_light_widths.resize(count)
	_ink_widths.resize(count)
	_loads.resize(count)
	_headings.resize(count - 1)
	var tips := minf(float(count) / FULL_TIPS, 1.0)
	var entry := lerpf(ENTRY.x, ENTRY.y, tips)
	var exit := lerpf(EXIT.x, EXIT.y, tips)
	for i in range(turned, count - 1):
		var heading := (points[i + 1] - points[i]).angle()
		_headings[i] = heading if i == 0 else _headings[i - 1] + angle_difference(_headings[i - 1], heading)
	var cut_open := gone.has(1)
	var until_cut := _until_cut() if cut_open else PackedFloat32Array()
	var ink := INK_HALF_WIDTH[medium]
	var span := Brushes.NIBS[nib]
	var blown := medium == Brushes.BREATH
	if blown:
		_wholes.resize(count)
	var light := BREATH_HALF_WIDTH if blown else SILK_HALF_WIDTH if medium == Brushes.SILK else (BRISTLES_HALF_WIDTH if is_bowed else LIGHT_HALF_WIDTH)
	for i in range(first, count):
		var into := pow(minf((i + 0.3) / entry, 1.0), 0.6)
		var away := pow(minf((count - 1 - i) / exit, 1.0), 0.6)
		if medium == Brushes.SILK: # Un velo tiene las puntas redondas y sin quiebro
			into = 1.0 - pow(1.0 - minf((i + 0.3) / entry, 1.0), 2.2)
			away = 1.0 - pow(1.0 - minf((count - 1 - i) / exit, 1.0), 2.2)
		if blown: # También, y a cero justo en la punta
			into = 1.0 - pow(1.0 - minf(i / entry, 1.0), 2.2)
			away = 1.0 - pow(1.0 - minf((count - 1 - i) / exit, 1.0), 2.2)
		# El pulso de la mano: nunca dos tramos exactamente iguales.
		var hand := 1.0 + 0.04 * sin(i * 0.21 + grain * 9.0) + 0.03 * sin(i * 0.57 + grain * 31.0)
		var end := into * away * (pow(minf(until_cut[i] / CUT_TIP, 1.0), 0.6) if cut_open else 1.0)
		if blown:
			if cut_open:
				end = into * away * (1.0 - pow(1.0 - clampf((until_cut[i] - 1.0) / CUT_TIP, 0.0, 1.0), 2.2))
			_wholes[i] = end
		var width := lerpf(span.x, span.y, minf(pressures[i] / FULL_PRESSURE, 1.0)) * hand * end
		var tip := end if is_bowed else 0.45 + 0.55 * end # El hilo más fino llega casi entero hasta la punta; las cerdas se juntan en ella
		_light_widths[i] = maxf(light.x * tip + (light.y - light.x) * width, TIP_HALF_WIDTH)
		_ink_widths[i] = ink.x * tip + (ink.y - ink.x) * width
		if blown:
			var to_tip := 0.5 * (count - 1)
			if cut_open:
				to_tip = minf(to_tip, maxf(until_cut[i] - 1.0, 0.0))
			var most := (BREATH_LENGTH * SPACING * to_tip + 5.0) * end
			_light_widths[i] = clampf(_light_widths[i], TIP_HALF_WIDTH, maxf(most, TIP_HALF_WIDTH))
			_ink_widths[i] = clampf(_ink_widths[i], 0.02, maxf(most, 0.02))
		_loads[i] = (MIN_LOAD + (1.0 - MIN_LOAD) * pow(pressures[i], LOAD_CURVE)) * lerpf(0.85, 1.0, end)


## Cada sección de la cinta de luz conoce a las dos de al lado, para que el shader no las deje cruzarse. En las puntas, la
## que falta es ella misma.
func _meet_neighbours(first: int) -> void:
	var last := points.size() - 1
	for i in range(first, last + 1):
		for way in 2:
			var j := clampi(i + 2 * way - 1, 0, last)
			var toward := (points[j] - points[i]).angle()
			var normal := (_vertices[2 * j + 1] - points[j]).angle()
			for vertex: int in [2 * i, 2 * i + 1]:
				_beside[4 * vertex + 2 * way] = toward
				_beside[4 * vertex + 2 * way + 1] = normal


## Los dos bordes de la cinta de luz en una sección, en reposo: lo mismo que calcula el shader.
func _light_edges(section: int) -> PackedVector2Array:
	var vertex := 2 * section + 1
	var side := _vertices[vertex] - points[section]
	var out := side.normalized()
	var reach := LIGHT_REACH * side.length() * pow(1.0 + pow(1.1 * side.length() * _custom[4 * vertex + 2], 4.0), -0.25)
	var room := Vector2(reach, reach)
	for k: int in [4 * vertex, 4 * vertex + 2]:
		var step := SPACING * Vector2.from_angle(_beside[k])
		var next_out := Vector2.from_angle(_beside[k + 1])
		var turn := out.cross(next_out)
		if absf(turn) < 1e-5:
			continue
		var at := step.cross(next_out) / turn # Dónde se cortan las dos, medido desde el eje de cada una
		if absf(at) < reach and absf(step.cross(out) / turn) < reach:
			var edge := 0 if at < 0.0 else 1
			room[edge] = minf(room[edge], KEPT_APART * absf(at))
	return PackedVector2Array([points[section] - out * room[0], points[section] + out * room[1]])


## Puntos que hay de cada uno al corte más próximo.
func _until_cut() -> PackedFloat32Array:
	var distances := PackedFloat32Array()
	distances.resize(points.size())
	var last := INF
	for i in points.size():
		last = 0.0 if gone[i] else last + 1.0
		distances[i] = last
	last = INF
	for i in range(points.size() - 1, -1, -1):
		last = 0.0 if gone[i] else last + 1.0
		distances[i] = minf(distances[i], last)
	return distances


## La cinta de papel desde el punto `first`. Lo anterior se queda como está.
func _rebuild_ink(first: int) -> void:
	var count := points.size()
	var kept := _sections[first] if first < _sections.size() else 0
	_ink_axis.resize(2 * kept)
	_ink_uvs.resize(2 * kept)
	_ink_out.resize(8 * kept)
	_ink_custom.resize(8 * kept)
	_ink_indices.resize(6 * maxi(kept - 1, 0)) # Solo se borra lo terminado, y entonces se rehace entera
	_sections.resize(count)
	_travel.resize(count)
	for i in range(first, count):
		var before := _headings[maxi(i - 1, 0)]
		var turn := _headings[mini(i, count - 2)] - before
		var extra := FAN_TRAVEL * INK_HALF_WIDTH[medium].y * absf(turn)
		_sections[i] = 0 if i == 0 else _ink_axis.size() >> 1
		_travel[i] = 0.0 if i == 0 else _travel[i - 1] + SPACING
		if absf(turn) <= FAN_STEP:
			_add_section(i, before + 0.5 * turn, _travel[i])
			_hold_pivot(0)
			_hold_pivot(1)
			if not _is_cut(i):
				_join()
			continue
		# Un giro brusco: el lado de dentro se queda en un punto y el de fuera da la vuelta en abanico.
		var inner := 1 if turn < 0.0 else 0
		var side := -1.0 if inner == 0 else 1.0
		var toward := Vector2.from_angle(before + 0.5 * turn).orthogonal() * side
		var corner := maxf(cos(0.5 * turn), 0.001)
		var room := minf(_reach_at(i, toward, INF), (1.45 * _ink_widths[i] + INK_PAD[medium]) / corner)
		var steps := ceili(absf(turn) / FAN_STEP)
		for step in steps + 1:
			var t := float(step) / steps
			_add_section(i, before + t * turn, _travel[i] + t * extra)
			if step == 0:
				_pin(inner, points[i] + toward * room, side * room * corner, _travel[i] + 0.5 * extra)
				_hold_pivot(inner, true)
			else:
				_pin_to_last(inner)
			_hold_pivot(1 - inner)
			if not (gone[i] if step > 0 and _finished else _is_cut(i)):
				_join()
		_travel[i] += extra

	var arrays := _ink_arrays()
	_ink_mesh.clear_surfaces()
	_ink_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
			| Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
	_ink_mesh.custom_aabb = _ink_mesh.get_aabb().grow(OVERFLOW)
	_ink.queue_redraw()


func _ink_arrays() -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _ink_axis
	arrays[Mesh.ARRAY_TEX_UV] = _ink_uvs
	arrays[Mesh.ARRAY_CUSTOM0] = _ink_out
	arrays[Mesh.ARRAY_CUSTOM1] = _ink_custom
	arrays[Mesh.ARRAY_INDEX] = _ink_indices
	return arrays


func _add_section(i: int, heading: float, travel: float) -> void:
	var normal := Vector2.from_angle(heading).orthogonal()
	var furthest := 1.45 * _ink_widths[i] + 16.0
	var reach := [_reach_at(i, -normal, furthest), _reach_at(i, normal, furthest)]
	for edge in 2:
		var side := -1.0 if edge == 0 else 1.0
		var out := normal * side
		_ink_axis.append(points[i])
		_ink_uvs.append(Vector2(travel, side * (1.0 + reach[1 - edge] / FAR))) # El signo es el lado; el resto, hasta dónde llega el otro
		_ink_out.append_array(PackedFloat32Array([out.x, out.y, 0.0, 0.0]))
		# En un soplo, la carga lleva además lo entera que está ahí la cinta.
		var carried := _loads[i] + (2.0 * roundf(WHOLE_STEPS * _wholes[i]) if medium == Brushes.BREATH else 0.0)
		_ink_custom.append_array(PackedFloat32Array([_ink_widths[i], carried, reach[edge], 0.0]))


## Une la última sección con la anterior.
func _join() -> void:
	var section := (_ink_axis.size() >> 1) - 1
	if section < 1:
		return
	var a := 2 * (section - 1)
	_ink_indices.append_array(_split(a, _ink_edge(section - 1, 0), _ink_edge(section - 1, 1), _ink_edge(section, 0), _ink_edge(section, 1)))


## Los dos triángulos del tramo que empieza en el vértice `a`, por la diagonal que no deja ninguno del revés.
static func _split(a: int, left: Vector2, right: Vector2, next_left: Vector2, next_right: Vector2) -> PackedInt32Array:
	var one := minf((right - left).cross(next_left - left), (next_right - right).cross(next_left - right))
	var other := minf((right - left).cross(next_right - left), (next_right - left).cross(next_left - left))
	if one >= minf(other, 0.0):
		return PackedInt32Array([a, a + 1, a + 2, a + 1, a + 3, a + 2])
	return PackedInt32Array([a, a + 1, a + 3, a, a + 3, a + 2])


## Rumbo en un punto, suavizado con sus vecinos: al volver sobre sí mismo, el trazo gira en abanico y la punta
## del giro queda redonda.
func _heading_at(i: int) -> float:
	var sum := 0.0
	var weight := 0.0
	for j in range(maxi(i - 2, 0), mini(i + 2, _headings.size())):
		var near := 1.0 if j == i or j == i - 1 else 0.5
		sum += near * _headings[j]
		weight += near
	return sum / weight


## Hasta dónde puede llegar la cinta desde el punto `i` hacia `out` sin pasar a estar más cerca de otra parte
## del trazo: los dos brazos de un giro cerrado se tocan justo en medio, sin pliegue y sin dejar hueco. Más
## lejos, o girada más de media vuelta, la otra parte es ya otra pasada, y las pasadas sí se superponen.
func _reach_at(i: int, out: Vector2, furthest: float) -> float:
	var reach := furthest
	var fold := mini(FOLD_REACH + int(FOLD_PER_WIDTH * 1.45 * _ink_widths[i]), 20)
	var last := _headings.size() - 1
	var heading := _headings[mini(i, last)]
	for way: int in [-1, 1]:
		for step in range(1, fold + 1):
			var j := i + way * step
			if j < 0 or j > last + 1 or absf(_headings[mini(j, last)] - heading) > HALF_TURN:
				break
			var to := points[j] - points[i]
			var ahead := to.dot(out)
			if ahead > 0.01:
				var loose := 1.0 - pow(step / (fold + 1.0), 4.0)
				reach = minf(reach, to.length_squared() / (2.0 * ahead * loose) + SEAM)
	return reach


## Dentro de un giro cerrado el borde de la cinta retrocedería, y con él un triángulo del revés que pinta dos
## veces. En su lugar, la última sección se queda en el pivote de la anterior hasta que el trazo lo rebasa.
func _hold_pivot(edge: int, turning := false) -> void:
	var section := (_ink_axis.size() >> 1) - 1
	if section < 1:
		return
	var side := -1.0 if edge == 0 else 1.0
	var before := _ink_edge(section - 1, edge)
	var step := _ink_edge(section, edge) - before
	var out := Vector2(_ink_out[4 * (2 * section + edge)], _ink_out[4 * (2 * section + edge) + 1])
	if turning: # La esquina de un giro brusco puede quedar más adentro: basta con que no vaya hacia atrás
		if step.dot(out.orthogonal() * -side) < 0.0:
			_pin_to_last(edge)
	elif (side * step.cross(_ink_axis[2 * section] - before) < 0.0
			or side * step.cross(_ink_axis[2 * section - 2] - before) < 0.0):
		_pin_to_last(edge)


func _pin_to_last(edge: int) -> void:
	var last := _ink_axis.size() - 4 + edge # El vértice de ese lado en la penúltima sección
	var across := _ink_out[4 * last + 2]
	if _ink_out[4 * last + 3] == 0.0:
		across = (-1.0 if edge == 0 else 1.0) * _ink_reach(last)
	_pin(edge, _ink_edge(last >> 1, edge), across, _ink_uvs[last].x)


## Fija un lado de la última sección en un punto, con las coordenadas del grano que tiene ahí. No se alejan de
## las de su sección: al soltarse del pivote, el salto haría un escalón en el borde de fuera.
func _pin(edge: int, at: Vector2, across: float, travel: float) -> void:
	var vertex := _ink_axis.size() - 2 + edge
	var out := Vector2(_ink_out[4 * vertex], _ink_out[4 * vertex + 1])
	var arm := at - _ink_axis[vertex]
	_ink_uvs[vertex].x = clampf(travel, _ink_uvs[vertex].x - PIN_LAG, _ink_uvs[vertex].x + PIN_LAG)
	_ink_uvs[vertex ^ 1].y = signf(_ink_uvs[vertex ^ 1].y) # El otro lado ya no tiene costura enfrente
	_ink_out[4 * vertex + 2] = across
	# Si el centro del giro queda casi dentro de la mancha, el agua se junta y lo llena (2).
	_ink_out[4 * vertex + 3] = 2.0 if absf(across) < 1.4 * _ink_custom[4 * vertex] else 1.0
	_ink_custom[4 * vertex + 2] = arm.dot(out)
	_ink_custom[4 * vertex + 3] = arm.dot(out.orthogonal() * (1.0 if edge == 0 else -1.0))


## Dónde acaba la cinta de papel en una sección, por el lado `edge`: lo mismo que calcula el shader.
func _ink_edge(section: int, edge: int) -> Vector2:
	var vertex := 2 * section + edge
	var out := Vector2(_ink_out[4 * vertex], _ink_out[4 * vertex + 1])
	return (_ink_axis[vertex] + out * _ink_reach(vertex)
			+ out.orthogonal() * (1.0 if edge == 0 else -1.0) * _ink_custom[4 * vertex + 3])


func _ink_reach(vertex: int) -> float:
	var reach := _ink_custom[4 * vertex + 2]
	return reach if _ink_out[4 * vertex + 3] > 0.0 else minf(1.45 * _ink_custom[4 * vertex] + INK_PAD[medium], reach)


func _radius_at(i: int) -> float:
	if i == 0 or i == points.size() - 1:
		return INF
	var turn := absf((points[i] - points[i - 1]).angle_to(points[i + 1] - points[i]))
	return SPACING / maxf(turn, 1e-4)
