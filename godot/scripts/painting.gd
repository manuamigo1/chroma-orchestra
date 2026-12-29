extends Node2D
## La obra: los trazos con sus capas de sonido, el paisaje, el fondo y todo lo que se les puede hacer. No sabe quién la
## pinta: el lápiz (main_canvas.gd) o una grabación (tape.gd), que llaman a las mismas órdenes. Tampoco tiene barra, ni
## cursor, ni lee la entrada.
##
## Su tiempo es el que le dan. En cada paso, quien la lleva llama a advance() y después a show_sound() con lo que ha
## durado, sea el fotograma de la pantalla o un paso fijo: nada de aquí mira el reloj del sistema ni TIME. La música la
## cuenta `audio`: el puente en el lienzo vivo, o cualquier cosa que responda igual.
##
## Tiene su propio tamaño (`canvas`), y todo lo que recibe y guarda va en esas unidades. En una ventana de otras medidas se
## encaja entera y centrada (fit); lo que sobra a los lados también es lienzo.

const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const Mirror := preload("res://scripts/mirror.gd")
const AudioLayer := preload("res://scripts/audio_layer.gd")
const LayerPool := preload("res://scripts/layer_pool.gd")
const RoleSound := preload("res://scripts/role_sound.gd")
const ForceField := preload("res://scripts/force_field.gd")
const FieldGroup := preload("res://scripts/field_group.gd")
const ManualForceField := preload("res://scripts/manual_force_field.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const CanvasBackground := preload("res://scripts/canvas_background.gd")
const Papers := preload("res://scripts/papers.gd")
const Landscape := preload("res://scripts/landscape.gd")
const LandShape := preload("res://scripts/land_shape.gd")
const Brushes := preload("res://scripts/brushes.gd")
const Tape := preload("res://scripts/tape.gd")
const Bow := preload("res://scripts/bow.gd")

const MAX_STROKES := 128
const MAX_RIBBONS := 256 # Contando las copias de los simétricos: 32 trazos a 8x. Largos y a fondo, más no caben en un fotograma
const MAX_BOWS := 128 # Trazos tocados a mano, arcos y gotas sueltas: los sitios que tiene el motor (kMaxBowStrokes)
const STOPPED_TIME := 0.12 # s sin que avance la pieza: ya no suena, como en la cola. El reloj va a saltos de un bloque de audio
const PLUCK_LATE := 0.15 # s que puede tardar en sonar la última nota de un barrido, con margen: salen en abanico
const JOIN_DISTANCE := 0.24 # Del ancho de pantalla: más cerca, comparten capa
const MAX_ERASED := 128 # Trazos y formas borrados que se guardan para Deshacer
const ERASE_STEP := 16.0 # px entre dos toques de la goma
const TAP_DISTANCE := 8.0 # px: con la goma, menos es un toque suelto
const SHADE_STEP := 8.0 # px entre dos toques de un pincel de matices
const SHAPE_PAUSE := 48.0 # px que avanza la goma entre dos formas del paisaje: se solapan mucho
const SWELL_BEATS := 2.0 # Lo que tarda la tinta en respirar una vez
const PULSE_DECAY := 4.0 # Por beat
const WAVE_TIME := 0.45 # s que tarda el color de una escena en cruzar la pantalla
const CLOCK_TURN := 3600.0 # s: a partir de aquí el ruido de los shaders perdería precisión
const SEE_BUDGET := 6.0 # ms por paso en dibujar los trazos de una obra recién abierta: van apareciendo
const REPLAY_CLOCK := 100.0 # s: por dónde empieza el reloj del fondo de una repetición. Siempre el mismo
const TAP_REACH := 12.0 # px alrededor de un trazo en los que un toque también es suyo: los hay de un hilo
const SAME_ZOOM := 1.0e-5 # Menos que esto entre dos escalas es solo redondeo

enum LandCatch { NONE, LINES, SHAPES }

signal changed ## Hay otro número de trazos, de formas o de cosas que deshacer
signal discarded(stroke: MusicalStroke) ## Era un roce
signal erased_whole(at: Vector2) ## La goma se ha llevado algo entero

## Una pasada de la goma. Deshacer la revierte entera.
class Erasure:
	var strokes: Array[MusicalStroke] = [] # En el orden en que se borraron
	var layers: Array[AudioLayer] = [] # La de cada uno; null si no sonaba
	var places := PackedInt32Array() # Su sitio entre los trazos del lienzo
	var turns := PackedInt32Array() # Su sitio en la capa; el 0 es el ancla
	var shapes: Array[LandShape] = [] # Las del paisaje, también en orden
	var shape_places := PackedInt32Array()
	var cuts := {} # Trazo -> cómo estaba antes de la pasada (MusicalStroke.gone)
	var line_cuts := {} # Lo mismo de las líneas de Grafito (GraphiteLine.gone)

	func has_music() -> bool:
		return not strokes.is_empty() or not cuts.is_empty()

	func has_land() -> bool:
		return not shapes.is_empty() or not line_cuts.is_empty()

	## Sin nada que devolver, salvo los cortes.
	func empty() -> void:
		strokes.clear()
		layers.clear()
		places.clear()
		turns.clear()
		shapes.clear()
		shape_places.clear()


## Una pasada de un matiz, puesto o quitado: cómo estaba antes cada trazo que toca (MusicalStroke.shades).
class Shading:
	var before := {}

## Un toque que apaga o enciende un trazo, con los de su capa: cómo estaba cada uno de los que cambian (MusicalStroke.muted).
class Muting:
	var before := {}

## Algo que Deshacer ha retirado. Mientras espera a Rehacer no suena ni ocupa capa: solo es un nodo oculto.
class Undone:
	var entry: Object ## Lo que había en el historial
	var taken: Erasure ## Si era un trazo o una forma, con qué capa y en qué sitio devolverlo
	var after := {} ## Si era una pasada: trazo o línea -> cómo lo había dejado (gone, MusicalStroke.shades o muted)

@export var stroke_material: ShaderMaterial ## De noche
@export var dry_material: ShaderMaterial ## En papel: todos menos la acuarela
@export var water_material: ShaderMaterial
@export var shade_materials: Array[ShaderMaterial] ## En el orden de StrokeShades.Paint

# Sin tipo concreto, para que los tests puedan sustituir el puente.
var audio: Node ## Lo pone quien la lleva, antes del primer paso
var tape: Tape ## Donde queda grabado lo que se hace; null, en ningún sitio
var home: SceneLibrary.Biome ## Los colores mientras no se haya vestido de ninguno
var playing := true
## Cómo se rehacen los trazos en curso. Todo menos LIVE es una repetición: el fondo empieza siempre igual y no se suelta
## nada de lo borrado, para poder volver atrás (rewind). Con BLIND, además, no se ve. Se pone antes de entrar en el árbol.
var pace := MusicalStroke.Pace.LIVE
var levels := PackedFloat32Array([1.0, 1.0, 1.0, 1.0, 1.0]) ## Los de Equilibrio, por papel: se ven en los trazos

var canvas := Vector2.ZERO ## El tamaño de la obra. Lo fija el primer gesto; antes, es el de la ventana
var room := Vector2.ZERO ## Lo que hace falta ver además a cada lado, igual en los dos: lo más que se sale algo de lo que hay
var view := Rect2() ## Lo que se ve en la ventana, en unidades de la obra: `canvas` y los márgenes
var zoom := 1.0 ## Lo que mide en la ventana una unidad de la obra
var _corner := Vector2.ZERO # Dónde cae en la ventana la esquina de `canvas`
var _placed := [] # Las medidas con las que se encajó por última vez: ventana y obra
var _fit_due := false # Lo que hay ha cambiado: puede necesitar otro margen, o ninguno

var strokes: Array[MusicalStroke] = [] ## Terminados, del más antiguo al más reciente
var drawing: MusicalStroke ## El que se está pintando
# Lo que puede revertir Deshacer: trazos, formas, pasadas de la goma y de los matices, y apagar o encender. Un trazo borrado
# conserva su sitio, porque la pasada que lo recupera está siempre después.
var history := []
var undone: Array[Undone] = [] ## Lo que puede devolver Rehacer; al final, lo primero que vuelve
var pool := LayerPool.new()
var sent_shapes := {} # layer_id -> lo último que conoce el motor (AudioLayer.shape)
var _free_roles := PackedInt32Array() # Los que no esperan a sus tramos, según sabe el motor
var sent_masks := {} # Y de su máscara; las que faltan están enteras
var sent_muted := {} # Las capas que tiene apagadas
var bows: Array[MusicalStroke] = [] ## Los tocados a mano, arcos y gotas sueltas, por su sitio en el motor; null, libre
var materials: Array[ShaderMaterial] = [] ## Todo lo que pinta trazos

var field := ManualForceField.new() ## El empuje
var field_groups: Array[FieldGroup] = [FieldGroup.new()] # Uno por simetría en uso; el primero, sin copias
var _fields: Array[ForceField] = [field]
var _push := [false, Vector2.ZERO, 0.0, 0.0] # Apoyado, dónde, presión y velocidad

var erasing := false ## El contacto en curso borra
var erasure: Erasure # Lo que lleva borrado
var _erasing_land := false # y es el paisaje
var _land_catch := LandCatch.NONE # y se queda con lo primero que toque de él
var _eraser_pos := Vector2.ZERO
var _eraser_radius := 0.0
var _eraser_path := 0.0
var _since_shape := INF # px desde la última forma borrada

var shading: Shading ## El contacto en curso pone un matiz
var _lifting := false # o lo quita
var _shade := 0
var _shade_pos := Vector2.ZERO

var _sound_due := false # El trazo en curso sonará en cuanto el reloj eche a andar
var _hand: Bow.Hand # Mide el arco que se está pintando; null si no es de arco o si ya viene medido, en una repetición
var _bow_is_down := false # y frota la cuerda del motor
var _hand_scene := -1 # La escena que sonaba al apoyarlo
var _hand_settles := false # Con la música en marcha: unas gotas sueltas se acercan al pulso
var moment := 0.0 ## En una repetición, el beat de lo que se está repitiendo (reel.gd): el reloj ya puede ir por delante
var _last_place := {} # Por dónde iba la pieza en el paso anterior (get_section_place)
var _last_beat := 0.0 # el reloj
var _stopped := 0.0 # s que lleva sin moverse de ahí
var _seconds := 0.0 # Lo que ha avanzado: el TIME de sus shaders

@onready var background: CanvasBackground = $Background
@onready var landscape: Landscape = background.landscape
@onready var _halo: Sprite2D = $Halo
@onready var _halo_ink: Sprite2D = $HaloInk


func _ready() -> void:
	bows.resize(MAX_BOWS)
	if pace != MusicalStroke.Pace.LIVE:
		background.start_clock(REPLAY_CLOCK)
		background.asleep = pace == MusicalStroke.Pace.BLIND
	# Cada obra, con los suyos: puede haber dos a la vez, en momentos distintos.
	stroke_material = stroke_material.duplicate()
	dry_material = dry_material.duplicate()
	water_material = water_material.duplicate()
	shade_materials.assign(shade_materials.map(func(paint: ShaderMaterial) -> ShaderMaterial: return paint.duplicate()))
	$NightSheet.add_child(background.night_sheet)
	background.paper_covered.connect(_cover_ink)
	materials.assign([stroke_material, dry_material, water_material] + shade_materials)
	for paint in materials:
		Papers.dress_noise(paint)
	changed.connect(func() -> void: _fit_due = true)
	get_viewport().size_changed.connect(fit)
	fit()


## Con la noche entera, la tinta y sus matices quedan debajo de la hoja nocturna: la ventana se los salta de una vez, y la hoja
## los sigue viendo como luz. Durante una transición hacen falta las dos pieles.
func _cover_ink(covered: bool) -> void:
	var seen := 0 if covered else CanvasBackground.INK_LAYER
	$Strokes.visibility_layer = CanvasBackground.LIGHT_LAYER | seen
	_halo_ink.visibility_layer = seen


# --- El sitio ------------------------------------------------------------------------


## Encaja la obra en su ventana, sea la de la app o la de un vídeo: entera, con lo que se haya pintado en los márgenes, centrada
## y sin deformar. Mientras no hay nada pintado ni nada que pueda volver, la obra mide lo que la ventana. Una repetición no
## decide nada: tiene las medidas que le den (frame).
func fit() -> void:
	_fit_due = false
	if pace == MusicalStroke.Pace.LIVE:
		if is_blank() and history.is_empty() and undone.is_empty():
			canvas = Vector2.ZERO
		room = Vector2.ZERO
		for stroke in strokes:
			room = room.max(stroke.room)
		for shape in landscape.shapes:
			room = room.max(shape.room)
	_place()


## Las medidas de la obra que se va a poner aquí, antes de lo primero que se pinte.
func frame(size: Vector2, margin := Vector2.ZERO) -> void:
	canvas = size
	room = margin
	_place()


func _place() -> void:
	var window := get_viewport_rect().size
	if minf(window.x, window.y) < 1.0: # Minimizada
		return
	if canvas == Vector2.ZERO:
		canvas = window
	var scale_to := zoom_for(canvas, room, window)
	var corner := 0.5 * (window - scale_to * canvas)
	if scale_to == 1.0:
		corner = corner.floor() # Píxel a píxel
	if _placed == [window, canvas] and absf(scale_to - zoom) < SAME_ZOOM * zoom and corner.distance_to(_corner) < 0.05:
		return
	_placed = [window, canvas]
	zoom = scale_to
	_corner = corner
	view = Rect2(-corner / zoom, window / zoom)
	var to := Transform2D(Vector2(zoom, 0.0), Vector2(0.0, zoom), corner)
	get_viewport().canvas_transform = to # Las CanvasLayer, como la barra, no se enteran
	background.fit(canvas, view, to)


## La escala con la que una obra, con sus márgenes, cabe entera en una ventana.
static func zoom_for(size: Vector2, margin: Vector2, window: Vector2) -> float:
	var whole := size + 2.0 * margin
	var fitted := minf(window.x / whole.x, window.y / whole.y)
	return 1.0 if absf(fitted - 1.0) < SAME_ZOOM else fitted


## De la ventana a la obra, sin recortar: los márgenes también son lienzo.
func from_window(pos: Vector2) -> Vector2:
	return (pos - _corner) / zoom


func to_window(pos: Vector2) -> Vector2:
	return pos * zoom + _corner


# --- El tiempo ----------------------------------------------------------------------


## Un paso de lo que suena y de lo que se mueve con ello, que ha durado `delta` segundos.
func advance(delta: float) -> void:
	if tape != null:
		tape.advance(delta, audio.get_clock_beat(), playing)
		if _push[0]:
			tape.push(_push[1], _push[2], _push[3])
		else:
			tape.end_push()
	if _hand != null and _hand.wait(delta): # Quieto, el lápiz no avisa; pero sigue ahí, y la cinta no debe tomarlo por un rato muerto
		extend_to(_hand.pos, _hand.pressure)
	if _hand != null and drawing.is_plucked: # Van saliendo según suenan
		drawing.drops = _drops_of(drawing, _hand.so_far())
	if _fit_due and not (is_drawing() or erasing or shading != null or _push[0]): # Con el lápiz apoyado, nada se mueve de sitio
		fit()
	tidy()
	field.update(delta, _push[0], _push[1], _push[2], _push[3])
	for stroke: MusicalStroke in $Strokes.get_children(): # También los que se están yendo
		stroke.animate(delta)
	for stroke in strokes:
		stroke.update_sound(delta)
	if drawing != null:
		drawing.update_sound(delta)
		drawing.hold(delta)
	if _sound_due and audio.get_clock_beat() > 0.0:
		_sound_due = false
		if drawing != null and drawing.layer_id < 0:
			_sound_drawing()
	var heard: PackedFloat32Array = audio.get_layer_levels()
	for layer in pool.layers:
		_update_layer(layer, delta)
		layer.volume = levels[layer.role]
		layer.show_level(delta, heard[layer.id], playing)
	_follow_bows(delta)
	background.section = audio.get_section()


## Los trazos se rehacen con lo que les han hecho desde la última vez.
func tidy() -> void:
	var began := Time.get_ticks_usec()
	for stroke: MusicalStroke in $Strokes.get_children():
		if stroke.is_unseen() and Time.get_ticks_usec() - began < 1000.0 * SEE_BUDGET:
			stroke.see()
		stroke.tidy()


## Aún quedan trazos de una obra recién abierta por dibujar.
func is_appearing() -> bool:
	return strokes.any(func(stroke: MusicalStroke) -> bool: return stroke.is_unseen())


## Lo pone todo a la vista tal como suena ahora. Devuelve el pulso del compás, en [0, 1].
func show_sound(delta: float) -> float:
	var beat: float = audio.get_clock_beat()
	var pulse := exp(-PULSE_DECAY * fposmod(beat, 1.0)) if playing else 0.0
	_seconds = fmod(_seconds + delta, CLOCK_TURN)
	stroke_material.set_shader_parameter("beat_pulse", pulse)
	background.update(delta, pulse)
	stroke_material.set_shader_parameter("matter", background.matter())
	var turn := fposmod(beat / SWELL_BEATS, 1.0)
	for paint in materials:
		paint.set_shader_parameter("seconds", _seconds)
		paint.set_shader_parameter("swell", 0.5 - 0.5 * cos(TAU * turn))
		paint.set_shader_parameter("turn", turn)
		paint.set_shader_parameter("beat", fposmod(beat, 1024.5)) # Un múltiplo del paso del Eco: no pierde precisión ni da saltos
		paint.set_shader_parameter("softness", background.matter().x)
	upload_fields()

	_halo.position = field.position + field.drag
	_halo.modulate.a = field.strength
	_halo.visible = field.strength > 0.0
	_halo_ink.position = _halo.position
	_halo_ink.modulate = Color(0.30, 0.22, 0.42, 0.45 * field.strength)
	_halo_ink.visible = _halo.visible
	return pulse


## Desde el próximo paso, el lápiz empuja ahí; con `down` a false, suelta.
func push(down: bool, pos := Vector2.ZERO, pressure := 0.0, speed := 0.0) -> void:
	_push = [down, pos, pressure, speed]


## Se queda como está, sin verse y sin gastar nada, hasta que se le vuelva a dar paso.
func sleep(on: bool) -> void:
	visible = not on
	background.visible = not on
	background.asleep = on


# --- Color y fondo --------------------------------------------------------------------


## El bioma del que van vestidos el lienzo y los trazos.
func dressed() -> SceneLibrary.Biome:
	return background.biome if background.biome != null else home


func show_biome(biome: SceneLibrary.Biome, origin: Vector2, at_once := false) -> void:
	background.show_biome(biome, origin, at_once)
	if tape != null:
		tape.dress(biome, origin)


## Los trazos, que siguen vivos, toman los colores del bioma en una ola que sale de `origin`.
func recolor(biome: SceneLibrary.Biome, origin: Vector2, at_once := false) -> void:
	if at_once:
		for stroke in strokes + ([drawing] if drawing != null else []):
			stroke.wear(biome.palette, biome.ink)
		return
	for stroke in strokes:
		stroke.recolor(biome.palette, biome.ink, WAVE_TIME * stroke.center().distance_to(origin) / canvas.x)
	if drawing != null:
		drawing.recolor(biome.palette, biome.ink, 0.0)


## Otro fondo para el mismo bioma: la música no se entera.
func show_paper(id: int, tint: int, origin: Vector2, at_once := false) -> void:
	background.show_paper(id, tint, origin, at_once)
	if tape != null:
		tape.change_paper(id, tint, origin)


# --- Pintar -----------------------------------------------------------------------------


func has_music() -> bool:
	return not strokes.is_empty() or drawing != null


func has_land() -> bool:
	return not landscape.shapes.is_empty() or landscape.sketch != null


func is_blank() -> bool:
	return not has_music() and not has_land()


## Empieza un trazo, todavía sin sonido. False si no caben más. `grain` es su azar: el mismo da el mismo dibujo. `center`
## es el de su simetría: el de la obra. `free`: su instrumento deja de esperar a los tramos de la pieza (_send_cues). Con el
## `touch` de arco o de gotas sueltas, `bow` es su gesto si ya está medido; si no, se mide ahora (bow.gd).
func begin_stroke(brush: int, pigment: int, nib: Brushes.Nib, fold: int, pos: Vector2, pressure: float, grain := randf(),
		center := 0.5 * canvas, free := false, touch := Brushes.Touch.LOOP, bow := {}) -> bool:
	if strokes.size() >= MAX_STROKES or ribbons() + fold > MAX_RIBBONS:
		return false
	var bowed := touch != Brushes.Touch.LOOP
	if bowed and (bows.count(null) == 0 or not pool.has_room_for_bow(Brushes.role_of(brush, pigment))):
		return false
	if tape != null:
		var settings := {brush = brush, pigment = pigment, nib = nib, fold = fold, grain = grain, center = center}
		if free:
			settings.free = true
		if bowed:
			settings.touch = touch
		tape.begin(Tape.Kind.STROKE, is_blank(), settings)
		tape.sample(pos, pressure)
	drawing = _new_stroke(grain, fold, center, 2.0 * center) # Si la ventana ha cambiado desde entonces, al repetirlo sale igual
	drawing.nib = nib
	drawing.is_free = free
	drawing.is_bowed = bowed
	drawing.bow = bow
	drawing.set_brush(brush, pigment, dressed().palette, dressed().ink)
	drawing.drops = bow.get("drops", PackedFloat32Array())
	drawing.begin(pos, pressure)
	if bowed and bow.is_empty():
		var at := drawing.bow_at(pos)
		var strike: float = audio.get_pluck_feel().wait if drawing.is_plucked else 0.0
		_hand = Bow.Hand.new(audio.get_section_place(), tape.bpm if tape != null else 120.0, pos, pressure, at.x, at.y, strike)
		_hand_scene = audio.get_active_scene()
		_hand_settles = playing
	return true


func _new_stroke(grain: float, fold: int, center: Vector2, painted_on: Vector2) -> MusicalStroke:
	var stroke := MusicalStroke.new()
	stroke.grain = grain
	stroke.pace = pace
	stroke.canvas = painted_on
	stroke.setup(materials, CanvasBackground.LIGHT_LAYER, CanvasBackground.INK_LAYER)
	$Strokes.add_child(stroke)
	stroke.set_mirror(fold, center)
	stroke.set_fields(field_group(fold, center).span())
	return stroke


## El trazo en curso empieza a sonar ya o, con `wait`, en cuanto el reloj eche a andar; un arco no lo necesita. Si no, sonará al
## terminarlo.
func sound_drawing(wait := false) -> void:
	_sound_due = wait and not drawing.is_bowed
	if not _sound_due:
		_sound_drawing()


func _sound_drawing() -> void:
	if tape != null:
		tape.mark_sound()
	_start_sound(drawing)
	changed.emit()


## Empieza una forma del paisaje. False si no caben más. `sorted`: con el cielo y las colinas detrás de lo demás. Las tomas de
## antes no lo llevan, y tampoco «La gran ola», con su bruma sobre el Fuji: ahí cada forma va encima de las anteriores.
func begin_shape(tool: LandShape.Tool, color: int, nib: Brushes.Nib, fold: int, pos: Vector2, pressure: float, grain := randf(),
		center := 0.5 * canvas, sorted := false) -> bool:
	var blank := is_blank()
	if not landscape.begin(tool, color, nib, pos, pressure, Mirror.copies(fold, center), grain, sorted):
		return false
	if tape != null:
		var settings := {tool = tool, color = color, nib = nib, fold = fold, grain = grain, center = center}
		if sorted:
			settings.sorted = true
		tape.begin(Tape.Kind.SHAPE, blank, settings)
		tape.sample(pos, pressure)
	return true


func is_drawing() -> bool:
	return drawing != null or landscape.sketch != null


## Alarga lo que se esté pintando: el trazo o la forma.
func extend_to(pos: Vector2, pressure: float) -> void:
	if tape != null:
		tape.sample(pos, pressure)
	if landscape.sketch != null:
		landscape.extend_to(pos, pressure)
	else:
		drawing.extend_to(pos, pressure)
		if _hand != null:
			var at := drawing.bow_at(pos)
			_hand.move(pos, pressure, at.x, at.y, drawing.reach())
			if _bow_is_down:
				audio.move_bow(at.x, pressure, at.y)


func finish_drawing() -> void:
	if landscape.sketch != null:
		var shape := landscape.finish()
		if shape != null:
			shape.room = shape.room_in(view, canvas)
			_remember(shape)
		_close_take(shape)
		changed.emit()
	if drawing == null:
		return
	var stroke := drawing
	drawing = null
	_sound_due = false
	var held := true # Lo que se repite ya se sabe que era un trazo
	var rubbed := _bow_is_down
	var settles := false
	if _hand != null:
		var at := stroke.bow_at(_hand.pos)
		held = _hand.seconds >= Bow.QUIET_TIME
		stroke.bow = _hand.finish(at.x, at.y)
		if stroke.is_plucked: # Se pintan las que han sonado; al volver, el gesto va más cerca del pulso
			stroke.bow.drops = _drops_of(stroke, stroke.bow)
			settles = _hand_settles
			if settles:
				stroke.bow.beat = audio.settle_pluck(stroke.bow.beat)
	_let_go_of_bow()
	stroke.finish(stroke.is_bowed and held)
	if not stroke.is_long_enough():
		_close_take(null)
		discard(stroke)
		changed.emit()
		return
	if stroke.is_bowed and tape != null:
		tape.keep_bow(stroke.bow, rubbed and settles)
	stroke.room = stroke.room_in(view, canvas)
	strokes.append(stroke)
	_remember(stroke)
	if stroke.layer_id < 0:
		if tape != null:
			tape.mark_sound()
		_start_sound(stroke)
	_close_take(stroke)
	var layer := pool.by_id(stroke.layer_id)
	if layer != null:
		if stroke.is_bowed:
			if rubbed and (playing or pace != MusicalStroke.Pace.LIVE): # En pausa no: al dar a Play suena desde su principio
				stroke.bow_up = _now()
			_put_bow(stroke)
		else:
			layer.settle(stroke)
		_send_gestures()
	changed.emit()


## Lo que se estuviera pintando no era un trazo.
func cancel_drawing() -> void:
	if is_drawing():
		_close_take(null)
	if drawing != null:
		var stroke := drawing
		drawing = null
		_sound_due = false
		_let_go_of_bow()
		discard(stroke)
	landscape.cancel()


## Lo grabado de este contacto vale si ha dejado algo que se pueda deshacer.
func _close_take(result: Object) -> void:
	if tape != null:
		tape.close(result)


# --- Trazos y capas ---------------------------------------------------------------------


## Los campos que siente un trazo con esas copias.
func field_group(fold: int, center: Vector2) -> FieldGroup:
	if fold < 2:
		return field_groups[0]
	var last := field_groups[-1]
	var same: FieldGroup = null
	for group in field_groups:
		if group.fold == fold:
			same = group
			if group.center == center:
				return group
	var first := last.first + last.fold
	if first + fold > ForceField.MAX_FIELDS: # Solo en obras antiguas, pintadas en ventanas de varios tamaños
		return same if same != null else field_groups[0]
	field_groups.append(FieldGroup.new(fold, center, first))
	field_groups[-1].follow(field)
	return field_groups[-1]


## Las cintas que hay a la vista: cada trazo cuenta con sus copias.
func ribbons() -> int:
	var count := 0
	for stroke in strokes:
		count += stroke.copies.size()
	return count


## Une el trazo a la capa cercana de su papel o le abre una nueva. Decide el punto donde
## empezó, lo único que se sabe al apoyar el lápiz.
func _start_sound(stroke: MusicalStroke) -> void:
	if stroke.is_bowed:
		_start_bow(stroke)
		return
	var role := stroke.role
	var reach := JOIN_DISTANCE * stroke.canvas.x
	var layer := pool.find(role, stroke.points[0], reach)
	_send_cues(stroke)
	if layer != null:
		stroke.start_from_rest()
		var asleep := layer.is_muted() # Lo nuevo nace encendido: suena él, y los demás siguen apagados
		layer.join(stroke)
		if asleep:
			layer.place()
			_send_gestures()
		audio.touch_layer(layer.id)
	else:
		layer = pool.open(role)
		if not _add_layer(layer, stroke.pan):
			pool.layers.erase(layer)
			return
		layer.start_with(stroke)
	_send_masks() # Un trazo nuevo está entero: lo callado de su capa vuelve
	_update_layer(layer, 0.0)


## Un arco entra en la capa de todos los de su papel, y unas gotas sueltas, en la de las suyas. Mientras se dibuja lo mueve la mano; su gesto llega al terminarlo (_put_bow).
func _start_bow(stroke: MusicalStroke) -> void:
	var layer := pool.bow_layer(stroke.role)
	if layer != null:
		layer.join(stroke)
	else:
		layer = pool.open_bow(stroke.role)
		if layer == null:
			return
		if not _add_layer(layer, 0.0):
			pool.layers.erase(layer)
			return
		layer.start_with(stroke)
	_take_bow_place(stroke)
	if stroke == drawing:
		var at := stroke.bow_at(_hand.pos if _hand != null else stroke.points[0])
		_bow_is_down = true
		stroke.bow_down = _now()
		audio.lower_bow(stroke.bow_slot, layer.id, stroke.tone(), at.x, _hand.pressure if _hand != null else stroke.pressures[0], at.y)
		stroke.struck_for = 0.0
		stroke.blown_for = 0.0
		if stroke.is_plucked and pace == MusicalStroke.Pace.STEPS: # El gesto ya se sabe entero, y sus notas también
			stroke.struck = _notes_of(stroke, audio.get_section_place().scene, stroke.bow)
	_update_layer(layer, 0.0)


func _take_bow_place(stroke: MusicalStroke) -> void:
	stroke.bow_slot = bows.find(null)
	stroke.bow_mask = 0
	if stroke.bow_slot >= 0:
		bows[stroke.bow_slot] = stroke


## Deja el gesto en su beat: desde ahora vuelve cada 1, 2 o 4 compases, y unas gotas sueltas, cada 4 (Bow.cycle).
func _put_bow(stroke: MusicalStroke) -> void:
	if stroke.bow_slot < 0:
		_take_bow_place(stroke)
	if stroke.bow_slot >= 0:
		var mask := stroke.mask()
		if audio.set_bow(stroke.bow_slot, stroke.layer_id, stroke.bow.section, stroke.bow.beat, stroke.tone(), stroke.bow.points, mask, stroke.muted):
			stroke.bow_mask = mask


## Las gotas del gesto que se está dibujando, tal como las toca el motor en el sitio en el que se ha tocado.
func _drops_of(stroke: MusicalStroke, bow: Dictionary) -> PackedFloat32Array:
	stroke.struck = _notes_of(stroke, _hand_scene, bow)
	return Bow.drops_of(bow, stroke.struck)


## Las notas de un gesto en la vuelta que empezó en el beat `start` de la escena; sin él, donde se tocó.
func _notes_of(stroke: MusicalStroke, scene: int, bow: Dictionary, mask := 0xFFFFFFFF, start := -1.0) -> PackedFloat32Array:
	return audio.list_plucks(scene, stroke.role, bow.section, bow.beat, stroke.tone(), bow.points, mask, start)


## El lápiz deja la cuerda, y ya no hay nada que medir.
func _let_go_of_bow() -> void:
	if _bow_is_down:
		audio.lift_bow()
	_bow_is_down = false
	_hand = null


func _now() -> float:
	return audio.get_clock_beat() if pace == MusicalStroke.Pace.LIVE else moment


## Lo que suena solo se ve: cada arco se recorre por donde fue el lápiz, y cada gota se eriza con su nota. Todo sale del sitio de la
## pieza en este instante y no de lo que pasó en los anteriores: por eso vale lo mismo en directo, saltando por la tira o en el vídeo.
func _follow_bows(delta: float) -> void:
	if pace == MusicalStroke.Pace.BLIND:
		return
	var placed: Array[MusicalStroke] = []
	var loose: Array[MusicalStroke] = []
	for stroke in strokes:
		if stroke.is_bowed:
			(loose if stroke.is_plucked else placed).append(stroke)
	if drawing != null and drawing.is_plucked:
		loose.append(drawing)
	var blowing := _bow_is_down and drawing != null and drawing.medium == Brushes.BREATH
	if placed.is_empty() and loose.is_empty() and not blowing:
		return
	var place: Dictionary = audio.get_section_place()
	var now: float = audio.get_clock_beat()
	_stopped = _stopped + delta if place == _last_place else 0.0
	_last_place = place
	var is_running := playing and _stopped < STOPPED_TIME
	if not placed.is_empty():
		_follow_rubbed(placed, delta, place, now, is_running)
	if blowing: # El vaho sale ya bajo el lápiz. Lo que se repite trae su gesto entero; en directo, lo que lleva
		if _hand != null:
			drawing.so_far = _hand.so_far()
		drawing.blown_for = Bow.length(drawing.so_far) if _hand != null else now - drawing.bow_down
		drawing.follow_bow(delta, drawing.blown_for, true, Vector2(INF, 0.0), is_running, pace == MusicalStroke.Pace.LIVE)
	var flows := pace == MusicalStroke.Pace.LIVE or now >= _last_beat and now - _last_beat < 0.5 # Si no, se ha saltado por la tira
	_last_beat = now
	for stroke in loose:
		if not stroke.is_unseen():
			_follow_plucked(stroke, delta, place, now, is_running, flows)


## Las vueltas de unas gotas sueltas que aún se ven, y la que se tocó a mano. Esa, en directo, va a su paso: suena también en pausa.
func _follow_plucked(stroke: MusicalStroke, delta: float, place: Dictionary, now: float, is_running: bool, flows: bool) -> void:
	var spb: float = 60.0 / place.bpm
	var live := pace == MusicalStroke.Pace.LIVE
	var turns := []
	var by_hand := []
	if not stroke.struck.is_empty():
		stroke.struck_for = stroke.struck_for + delta if live else (now - stroke.bow_down) * spb
		if stroke.struck_for >= 0.0 and stroke.struck_for < stroke.struck[-4] * spb + MusicalStroke.LONGEST_PULSE:
			by_hand = [MusicalStroke.BY_HAND, stroke.struck_for]
	if stroke.bow_mask != 0 and place.scene >= 0 and (is_running or by_hand.is_empty() or not live): # En pausa su tiempo no corre, y el de la mano sí
		for since in _passes_of(stroke, now, place.piece, Bow.length(stroke.bow) + (MusicalStroke.LONGEST_PULSE + PLUCK_LATE) / spb):
			turns.append([snappedf(place.piece[0] - since, 0.001), since * spb])
	if not by_hand.is_empty():
		turns.append(by_hand)
	stroke.ring(delta, turns, func(start: float) -> PackedFloat32Array:
			return stroke.struck if start == MusicalStroke.BY_HAND else _notes_of(stroke, place.scene, stroke.bow, stroke.bow_mask, start),
			place.scene, spb, float(is_running), flows)


func _follow_rubbed(placed: Array[MusicalStroke], delta: float, place: Dictionary, now: float, is_running: bool) -> void:
	var seen: Array[PackedFloat64Array] = [] # Las vueltas de cada uno que aún se ven
	var oldest := INF
	for stroke in placed:
		seen.append(_passes_of(stroke, now, place.piece, Bow.length(stroke.bow) + Bow.INK_AGES[-1]))
		if not seen[-1].is_empty():
			oldest = minf(oldest, now - seen[-1][-1])
	var silenced: Dictionary[Vector2i, bool] = {}
	for role in Bow.AT_ONCE:
		silenced.merge(_let_go_by_engine(placed, role, now, place.piece, oldest))
	for i in placed.size():
		var beats := seen[i][0] if not seen[i].is_empty() else INF
		var before := Vector2(INF, 0.0) # La vuelta anterior, que sigue secándose, y lo que llegó a durar
		if seen[i].size() > 1 and not silenced.has(Vector2i(i, 1)):
			before = Vector2(seen[i][1], minf(Bow.length(placed[i].bow), seen[i][1] - seen[i][0]))
		var sounds := not silenced.has(Vector2i(i, 0))
		var by_hand := false
		if placed[i].medium == Brushes.BREATH: # Lo que se sopló a mano también se apaga detrás del lápiz
			var stroke := placed[i]
			stroke.blown_for = stroke.blown_for + delta * place.bpm / 60.0 if pace == MusicalStroke.Pace.LIVE else now - stroke.bow_down
			var paused := pace == MusicalStroke.Pace.LIVE and not is_running # Entonces va a su paso, y solo
			if not stroke.muted and stroke.blown_for >= 0.0 and stroke.blown_for < Bow.length(stroke.bow) + Bow.INK_AGES[-1] + (3.0 if paused else 0.0):
				if beats == INF or paused:
					beats = stroke.blown_for
					before = Vector2(INF, 0.0)
					sounds = true
					by_hand = paused
				elif before.x == INF:
					before = Vector2(stroke.blown_for, Bow.length(stroke.bow))
		placed[i].follow_bow(delta, beats, sounds, before, is_running, by_hand)


## Las vueltas que ha tocado el motor en los últimos `back` beats, de la más reciente a la más antigua: la que se frotó a mano no
## cuenta. Igual que `lifted` en Engine::follow_bows(). Unas gotas apagadas siguen contando: se van apagando con su trazo.
func _passes_of(stroke: MusicalStroke, now: float, piece: PackedFloat64Array, back: float) -> PackedFloat64Array:
	if stroke.bow_mask == 0 or stroke.muted and not stroke.is_plucked:
		return PackedFloat64Array()
	var list := Bow.since_start(stroke.bow, piece, back, stroke.is_plucked)
	var by_hand := stroke.bow_down + Bow.cycle(stroke.bow, stroke.is_plucked) - Bow.OVERRUN
	if not stroke.is_plucked or stroke.bow_up == -INF:
		by_hand = minf(stroke.bow_up, by_hand)
	while not list.is_empty() and now - list[-1] < by_hand:
		list.remove_at(list.size() - 1)
	return list


## Las vueltas de los arcos de un instrumento que han callado porque ya no cabían (Bow.let_go): el sitio del trazo en `placed` y
## cuántas hace. Cada instrumento tiene su límite y no le quita sitio al otro. `oldest` es cuándo empezó la primera de las que se ven.
func _let_go_by_engine(placed: Array[MusicalStroke], role: int, now: float, piece: PackedFloat64Array, oldest: float) -> Dictionary[Vector2i, bool]:
	var silenced: Dictionary[Vector2i, bool] = {}
	var room := Bow.AT_ONCE[role]
	var rubbing := _bow_is_down and drawing != null and drawing.role == role
	if oldest == INF or placed.size() + int(rubbing) <= room:
		return silenced
	var voices := [] # [desde, sitio en el motor, hasta, cuál]
	for i in placed.size():
		var stroke: MusicalStroke = placed[i]
		if stroke.role != role:
			continue
		var list := _passes_of(stroke, now, piece, now - oldest)
		var until := INF
		for k in list.size():
			voices.append([now - list[k], stroke.bow_slot, minf(now - list[k] + Bow.length(stroke.bow), until), Vector2i(i, k)])
			until = now - list[k]
		if stroke.bow_up > oldest and stroke.bow_down <= now: # Lo que se tocó a mano también ocupó su voz
			voices.append([stroke.bow_down, stroke.bow_slot, stroke.bow_up, Vector2i(i, -1)])
	if rubbing:
		voices.append([drawing.bow_down, drawing.bow_slot, INF, Vector2i(-1, -1)])
	if voices.size() <= room:
		return silenced
	voices.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or a[0] == b[0] and a[1] < b[1])
	var spans: Array[Vector2] = []
	for voice: Array in voices:
		spans.append(Vector2(voice[0], voice[2]))
	var by_hand := PackedInt32Array(range(voices.size()).filter(func(i: int) -> bool: return voices[i][3].y < 0))
	for i in Bow.let_go(spans, room, by_hand):
		silenced[voices[i][3]] = true
	return silenced


## Abre la capa en el motor, apagada con `muted`. False si no puede.
func _add_layer(layer: AudioLayer, at: float, muted := false) -> bool:
	if layer.is_bowed:
		return audio.add_pluck_layer(layer.id, layer.role) if layer.is_plucked else audio.add_bow_layer(layer.id, layer.role)
	if not audio.add_stroke(layer.id, layer.role, at, muted):
		return false
	if muted:
		sent_muted[layer.id] = true
	return true


func discard(stroke: MusicalStroke) -> void:
	history.erase(stroke)
	_silence(stroke)
	_send_gestures()
	stroke.fade_out()
	discarded.emit(stroke)


## La capa solo se apaga con su última pincelada.
func _silence(stroke: MusicalStroke) -> void:
	var layer := pool.by_id(stroke.layer_id)
	if layer != null:
		layer.strokes.erase(stroke)
		if layer.strokes.is_empty():
			pool.layers.erase(layer)
			sent_shapes.erase(layer.id)
			sent_masks.erase(layer.id)
			sent_muted.erase(layer.id)
			audio.remove_stroke(layer.id) # Con sus arcos
		elif stroke.bow_mask != 0:
			audio.clear_bow(stroke.bow_slot)
	if stroke.bow_slot >= 0:
		bows[stroke.bow_slot] = null
		stroke.bow_slot = -1
		stroke.bow_mask = 0
		if pace == MusicalStroke.Pace.LIVE: # Si vuelve, para el motor es nuevo. Una repetición solo lo devuelve yendo hacia atrás
			stroke.bow_down = INF
			stroke.bow_up = -INF
			stroke.blown_for = INF
			stroke.struck = PackedFloat32Array()
	_send_cues()


## Una pieza puede hacer callar a un instrumento fuera de sus tramos. Lo que se pinta a mano encima (`is_free`) tiene que sonar
## al momento: mientras quede algo encendido, aunque sea un trozo, el instrumento entero no hace caso a los suyos. Va antes que la capa de
## `arriving`, el trazo que está a punto de sonar, para que nazca sonando.
func _send_cues(arriving: MusicalStroke = null) -> void:
	var free := PackedInt32Array()
	for stroke in strokes + ([drawing] if drawing != null and drawing.layer_id >= 0 else []) + ([arriving] if arriving != null else []):
		if stroke.is_free and not stroke.muted and stroke.role not in free:
			free.append(stroke.role)
	for role in LayerPool.ROLES:
		if (role in free) != (role in _free_roles):
			audio.set_role_cues(role, role not in free)
	_free_roles = free


## Manda al motor la forma de las capas que han cambiado y los tramos que les ha quitado la goma. Todo es del
## ancla menos la densidad, que depende de cuántas pinceladas la acompañan.
func _send_gestures() -> void:
	_send_muted(true)
	for layer in pool.layers:
		if layer.gesture == null:
			continue
		var shape := layer.shape()
		if sent_shapes.get(layer.id) != shape:
			sent_shapes[layer.id] = shape
			audio.callv("set_layer_gesture", [layer.id] + shape)
	_send_masks()


func _send_masks() -> void:
	_send_muted(true)
	for layer in pool.layers:
		if layer.is_bowed:
			_send_bow_masks(layer)
			continue
		var mask := layer.mask()
		if sent_masks.get(layer.id, AudioLayer.WHOLE) != mask:
			sent_masks[layer.id] = mask
			audio.set_layer_mask(layer.id, mask)
	_send_muted(false)


## Apaga en el motor las capas a las que ya no les queda nada encendido o, con false, enciende las que vuelven a tenerlo. Se apagan
## antes de cambiarles nada más, y se encienden después: así no se cuela un ataque con lo de antes.
func _send_muted(muted: bool) -> void:
	for layer in pool.layers:
		if sent_muted.has(layer.id) != muted and layer.is_muted() == muted:
			if muted:
				sent_muted[layer.id] = true
			else:
				sent_muted.erase(layer.id)
			audio.set_layer_muted(layer.id, muted)


## Los arcos se callan uno a uno, sin cortar la nota que suena. Los que aún no tienen su gesto no tienen qué callar.
func _send_bow_masks(layer: AudioLayer) -> void:
	for stroke in layer.strokes:
		var mask := stroke.mask()
		if stroke.bow_mask not in [0, mask]:
			stroke.bow_mask = mask
			audio.set_bow_mask(stroke.bow_slot, mask)


func _update_layer(layer: AudioLayer, delta: float) -> void:
	layer.update(delta, _fields)
	var modulation := layer.modulation
	var role := layer.role
	# El motor acota a [0, 1].
	audio.update_layer_modulation(layer.id,
			RoleSound.cutoff_at(role, modulation.opening, layer.is_bowed),
			(RoleSound.hand_reverb(role) if layer.is_bowed else MusicalStroke.REST_REVERB) + modulation.reverb * RoleSound.REVERB_GAIN[role],
			modulation.expression,
			modulation.tremolo * RoleSound.TREMOLO_GAIN[role],
			modulation.wobble * RoleSound.WOBBLE_GAIN[role])
	audio.set_layer_sends(layer.id, modulation.sends.x, modulation.sends.y, modulation.sends.z)
	audio.set_layer_pan(layer.id, layer.pan, layer.spread)


func upload_fields() -> void:
	var shapes := PackedVector4Array()
	var drags := PackedVector2Array()
	shapes.resize(ForceField.MAX_FIELDS)
	drags.resize(ForceField.MAX_FIELDS)
	for group in field_groups:
		group.follow(field)
		for k in group.fold:
			var at := group.positions[k]
			shapes[group.first + k] = Vector4(at.x, at.y, field.radius, field.strength)
			drags[group.first + k] = group.drags[k]
	for paint in materials:
		paint.set_shader_parameter("field_shape", shapes)
		paint.set_shader_parameter("field_drag", drags)


# --- Una obra guardada (snapshot.gd) ------------------------------------------------------


## Añade un trazo ya terminado, mudo hasta que tenga capa.
func remake_stroke(grain: float, fold: int, center: Vector2, painted_on: Vector2) -> MusicalStroke:
	var stroke := _new_stroke(grain, fold, center, painted_on)
	strokes.append(stroke)
	return stroke


## Cuenta al motor todas las capas, que ya tienen sus trazos: para él son nuevas.
func sound_all() -> void:
	sent_shapes.clear()
	sent_masks.clear()
	sent_muted.clear()
	_send_cues()
	for layer in pool.layers.duplicate():
		layer.place()
		if not _add_layer(layer, layer.pan, layer.is_muted()):
			pool.layers.erase(layer)
		elif layer.is_bowed:
			for stroke in layer.strokes:
				_put_bow(stroke)
	_send_gestures()
	for layer in pool.layers:
		_update_layer(layer, 0.0)
	changed.emit()


## Lo que no puede variar entre dos versiones de la misma obra: qué trazos hay, en qué capa y qué toca cada una.
func outline() -> Array:
	var facts := [landscape.shapes.size()]
	for stroke in strokes:
		facts.append([stroke.role, stroke.pigment, stroke.layer_id, stroke.mask(), stroke.muted])
	for layer in pool.layers:
		facts.append([layer.id, layer.role, layer.strokes.size(), layer.tone, layer.gesture.cycle_beats, layer.gesture.register_shift, layer.gesture.voicing] if layer.gesture != null else [layer.id, layer.strokes.size()])
	return facts


# --- Deshacer y rehacer ---------------------------------------------------------------------


func undo() -> void:
	_let_go() # Lo que siga borrando este contacto ya no tendría vuelta atrás
	if is_drawing():
		cancel_drawing()
	elif not history.is_empty():
		var back := Undone.new()
		back.entry = history.pop_back()
		if tape != null:
			tape.undo(back.entry)
		if back.entry is Erasure:
			for stroke: MusicalStroke in back.entry.cuts:
				back.after[stroke] = stroke.gone
			for line: LandShape in back.entry.line_cuts:
				back.after[line] = line.gone
			_restore(back.entry)
		elif back.entry is Shading:
			for stroke: MusicalStroke in back.entry.before:
				back.after[stroke] = stroke.shades
			_unshade(back.entry)
		elif back.entry is Muting:
			for stroke: MusicalStroke in back.entry.before:
				back.after[stroke] = stroke.muted
			_show_muted(back.entry.before)
		else:
			back.taken = Erasure.new()
			if back.entry is LandShape:
				_take_shape(back.entry, back.taken)
			else:
				_take_stroke(back.entry, back.taken)
				back.entry.erase(MusicalStroke.FADE_OUT_TIME)
				_send_gestures()
		undone.append(back)
		if pace != MusicalStroke.Pace.LIVE: # Una repetición lo vuelve a pintar desde la cinta
			forget_undone()
	changed.emit()


## Devuelve lo último que se ha deshecho, tal como estaba. Con algo a medias bajo el lápiz, nada.
func redo() -> void:
	if undone.is_empty() or is_drawing() or erasing or shading != null:
		return
	var back: Undone = undone.pop_back()
	if tape != null:
		tape.redo(back.entry)
	history.append(back.entry)
	if back.entry is Erasure:
		_erase_again(back.entry, back.after)
	elif back.entry is Shading:
		for stroke: MusicalStroke in back.after:
			stroke.show_shades(back.after[stroke])
	elif back.entry is Muting:
		_show_muted(back.after)
	else:
		_restore(back.taken)
	changed.emit()


## Repite una pasada de la goma, o la papelera, que se había deshecho.
func _erase_again(again: Erasure, after: Dictionary) -> void:
	for cut: Object in after:
		if cut is MusicalStroke:
			cut.show_only(after[cut])
		else:
			landscape.show_only(cut, after[cut])
	var gone := again.strokes.duplicate()
	var shapes := again.shapes.duplicate()
	again.empty()
	for stroke: MusicalStroke in gone:
		_take_stroke(stroke, again)
		stroke.erase()
	for shape: LandShape in shapes:
		_take_shape(shape, again)
	_send_gestures()
	_forget_oldest()


## Lo que se hace de nuevo entra en el historial, y lo deshecho hasta ahora ya no vuelve.
func _remember(entry: Object) -> void:
	forget_undone()
	history.append(entry)


## Suelta para siempre lo que esperaba a Rehacer.
func forget_undone() -> void:
	for back in undone:
		if back.taken != null:
			for stroke in back.taken.strokes:
				stroke.fade_out()
			for shape in back.taken.shapes:
				landscape.forget(shape)
	undone.clear()
	if tape != null:
		tape.forget_undone()


## Vuelve a cuando el historial tenía `depth` cosas, sin rehacer nada: es deshacer hasta ahí.
func rewind(depth: int) -> void:
	push(false)
	_let_go()
	cancel_drawing()
	while history.size() > depth:
		undo()


## La goma o el matiz del contacto en curso acaban aquí.
func _let_go() -> void:
	if erasing or shading != null:
		_close_take(erasure if erasing else _shading_done())
	erasing = false
	shading = null


## La papelera: deja limpio el paisaje (`land`) o la música. Es una pasada de goma que se lo lleva todo, así que Deshacer lo
## devuelve de una vez. False si ya no había nada.
func wipe(land: bool) -> bool:
	_let_go()
	finish_drawing()
	erasure = null
	if tape != null:
		tape.begin(Tape.Kind.WIPE, false, {land = land})
	if land:
		for shape: LandShape in landscape.shapes.duplicate():
			open_erasure()
			_take_shape(shape, erasure)
	else:
		for stroke: MusicalStroke in strokes.duplicate():
			erase_stroke(stroke)
	_close_take(erasure)
	if erasure == null:
		return false
	erasure = null
	_erased_something()
	return true


## Como wipe(), pero lo suelta todo para siempre, con su historial y lo que se esté dibujando. No tiene botón: lo usan
## los tests para empezar de cero.
func clear(land: bool) -> void:
	_let_go()
	forget_undone()
	if land:
		_clear_land()
	else:
		_clear_music()
	if tape != null and is_blank():
		tape.forget_drawing()
	fit()


func _clear_music() -> void:
	if drawing != null:
		strokes.append(drawing)
		drawing = null
	audio.clear_strokes()
	for stroke in strokes:
		stroke.fade_out()
	for entry: Object in history:
		if entry is Erasure:
			for stroke: MusicalStroke in entry.strokes:
				stroke.fade_out()
			entry.strokes.clear()
			entry.cuts.clear()
	strokes.clear()
	bows.fill(null)
	_bow_is_down = false
	_hand = null
	field_groups.resize(1)
	pool.layers.clear()
	sent_shapes.clear()
	sent_masks.clear()
	sent_muted.clear()
	_send_cues()
	history = history.filter(func(entry: Object) -> bool:
			return entry is LandShape or entry is Erasure and entry.has_land())


func _clear_land() -> void:
	landscape.cancel()
	for shape: LandShape in landscape.shapes.duplicate():
		landscape.remove(shape)
		landscape.forget(shape)
	for entry: Object in history:
		if entry is Erasure:
			for shape: LandShape in entry.shapes:
				landscape.forget(shape)
			entry.shapes.clear()
			entry.line_cuts.clear()
	history = history.filter(func(entry: Object) -> bool:
			return not entry is LandShape and not (entry is Erasure and not entry.has_music()))


# --- Goma ------------------------------------------------------------------------------


## Apoya la goma, que borra la capa en la que se está (`on_land`: el paisaje) o, si está vacía, la otra. Se decide aquí: una
## pasada que acaba con los trazos no debe seguir con el paisaje.
func begin_erase(pos: Vector2, radius: float, on_land: bool) -> void:
	erasing = true
	erasure = null
	_erasing_land = has_land() if has_music() != has_land() else on_land
	_eraser_pos = pos
	_eraser_path = 0.0
	_since_shape = INF
	_land_catch = LandCatch.NONE
	if tape != null:
		tape.begin(Tape.Kind.ERASE, false, {land = on_land})
	erase_to(pos, radius)


## Recorre lo que hay entre dos muestras del lápiz: por deprisa que vaya, no se salta nada.
func erase_to(pos: Vector2, radius: float) -> void:
	if tape != null:
		tape.sample(pos, radius)
	_eraser_radius = radius
	var steps := maxi(ceili(_eraser_pos.distance_to(pos) / ERASE_STEP), 1)
	var erased := false
	for i in range(1, steps + 1):
		var at := _eraser_pos.lerp(pos, float(i) / steps)
		_since_shape += _eraser_pos.distance_to(pos) / steps
		if _erase_land(at) if _erasing_land else _erase_music(at):
			erased = true
	_eraser_path += _eraser_pos.distance_to(pos)
	_eraser_pos = pos
	if erased:
		_erased_something()


## Un toque suelto que no ha encontrado nada en su capa borra lo que haya debajo en la otra.
func end_erase() -> void:
	if not erasing:
		return
	erasing = false
	if erasure == null and _eraser_path < TAP_DISTANCE:
		_since_shape = INF
		if _erase_music(_eraser_pos) or _erase_land(_eraser_pos):
			_erased_something()
	_close_take(erasure)


## De los trazos se va el trozo que toca, con sus matices; un trazo entero, solo cuando no queda nada de él.
func _erase_music(at: Vector2) -> bool:
	var erased := false
	var whole := false
	for stroke: MusicalStroke in strokes.duplicate():
		var before := stroke.gone
		if stroke.cut(at, _eraser_radius, not background.is_night()):
			open_erasure()
			if not erasure.cuts.has(stroke):
				erasure.cuts[stroke] = before
			if stroke.is_gone():
				erase_stroke(stroke)
				whole = true
			erased = true
	if whole:
		erased_whole.emit(at)
	return erased


## Del paisaje, la pasada se queda con lo primero que toca: si hay Grafito a la vista en cualquier parte del círculo, solo
## recorta Grafito, para poder corregir una línea sin llevarse la colina sobre la que está; si no, borra formas enteras.
func _erase_land(at: Vector2) -> bool:
	if _land_catch != LandCatch.SHAPES:
		var lines := landscape.lines_at(at, _eraser_radius)
		if not lines.is_empty():
			_land_catch = LandCatch.LINES
			_cut_lines(lines, at)
			return true
		if _land_catch == LandCatch.LINES:
			return false
	if not _erase_shape(at):
		return false
	_land_catch = LandCatch.SHAPES
	return true


## De cada línea se van esos puntos; entera, solo cuando no queda nada de ella.
func _cut_lines(lines: Dictionary, at: Vector2) -> void:
	open_erasure()
	var whole := false
	for line: LandShape in lines:
		if not erasure.line_cuts.has(line):
			erasure.line_cuts[line] = line.gone
		landscape.show_only(line, line.without(lines[line]))
		if line.is_gone():
			_take_shape(line, erasure)
			whole = true
	if whole:
		erased_whole.emit(at)


func _erase_shape(at: Vector2) -> bool:
	if _since_shape < SHAPE_PAUSE:
		return false
	var shape := landscape.shape_at(at, _eraser_radius)
	if shape == null:
		return false
	_since_shape = 0.0
	open_erasure()
	_take_shape(shape, erasure)
	erased_whole.emit(at)
	return true


func _erased_something() -> void:
	_send_gestures()
	_forget_oldest()
	changed.emit()


func open_erasure() -> void:
	if erasure == null:
		erasure = Erasure.new()
		_remember(erasure)


func erase_stroke(stroke: MusicalStroke) -> void:
	open_erasure()
	_take_stroke(stroke, erasure)
	stroke.erase()


## Quita el trazo del lienzo y de su capa, que se apaga si era el último, y apunta en `into` cómo devolverlo (_restore).
func _take_stroke(stroke: MusicalStroke, into: Erasure) -> void:
	var layer := pool.by_id(stroke.layer_id)
	into.strokes.append(stroke)
	into.layers.append(layer)
	into.places.append(strokes.find(stroke))
	into.turns.append(layer.strokes.find(stroke) if layer != null else 0)
	strokes.erase(stroke)
	_silence(stroke)


func _take_shape(shape: LandShape, into: Erasure) -> void:
	into.shapes.append(shape)
	into.shape_places.append(landscape.remove(shape))


## Devuelve lo que borró una pasada a su sitio; los trazos, con la capa que tenían.
func _restore(erasure: Erasure) -> void:
	for i in range(erasure.shapes.size() - 1, -1, -1):
		landscape.insert(erasure.shapes[i], erasure.shape_places[i])
	for stroke: MusicalStroke in erasure.cuts:
		stroke.show_only(erasure.cuts[stroke])
	for line: LandShape in erasure.line_cuts:
		landscape.show_only(line, erasure.line_cuts[line])
	var reopened: Array[AudioLayer] = []
	var changed_layers: Array[AudioLayer] = []
	var woken: Array[AudioLayer] = [] # Un aviso por capa, no por trazo: en la cola del audio caben 64
	for i in range(erasure.strokes.size() - 1, -1, -1):
		var stroke := erasure.strokes[i]
		var layer := erasure.layers[i]
		strokes.insert(erasure.places[i], stroke)
		stroke.restore(dressed().palette, dressed().ink)
		stroke.layer_id = -1
		_send_cues()
		if layer == null:
			continue
		if layer in pool.layers:
			if layer not in woken and not (layer.is_bowed or stroke.muted or sent_muted.has(layer.id)): # Si estaba apagada, la despierta _send_gestures()
				audio.touch_layer(layer.id)
				woken.append(layer)
		elif not pool.reopen(layer):
			continue
		elif not _add_layer(layer, stroke.pan, stroke.muted): # Si vuelve también alguno encendido, _send_gestures() la enciende
			pool.layers.erase(layer)
			continue
		else:
			reopened.append(layer)
			woken.append(layer)
		if layer not in changed_layers:
			changed_layers.append(layer)
		layer.strokes.insert(mini(erasure.turns[i], layer.strokes.size()), stroke)
		stroke.layer_id = layer.id
		if stroke.is_bowed:
			_put_bow(stroke)
	for layer in changed_layers: # Ya con todos los suyos. Las que callaban vuelven a su sitio, sin deslizarse hasta él
		if layer in reopened or sent_muted.has(layer.id):
			layer.place()
		_update_layer(layer, 0.0)
	_send_gestures()


## Los borrados hace mucho se liberan y dejan de poder recuperarse.
func _forget_oldest() -> void:
	if pace != MusicalStroke.Pace.LIVE:
		return
	var erasures := history.filter(func(entry: Object) -> bool: return entry is Erasure)
	var kept := 0
	for erasure: Erasure in erasures:
		kept += erasure.strokes.size() + erasure.shapes.size()
	while kept > MAX_ERASED and erasures.size() > 1:
		var oldest: Erasure = erasures.pop_front()
		history.erase(oldest)
		for stroke in oldest.strokes:
			history.erase(stroke)
			stroke.fade_out()
		for shape in oldest.shapes:
			history.erase(shape)
			landscape.forget(shape)
		_forget_touches(oldest.strokes)
		kept -= oldest.strokes.size() + oldest.shapes.size()


# --- Matices ----------------------------------------------------------------------


## Apoya el pincel de un matiz o, con `lifting`, la goma que solo se lleva ese: el trazo y los demás se quedan.
func begin_shade(kind: int, lifting: bool, pos: Vector2, pressure: float, radius: float) -> void:
	shading = Shading.new()
	_shade = kind
	_lifting = lifting
	_shade_pos = pos
	if tape != null:
		tape.begin(Tape.Kind.SHADE, false, {shade = kind, lifting = lifting})
	shade_to(pos, pressure, radius)


## Lo pasa por los trazos que haya entre dos muestras del lápiz.
func shade_to(pos: Vector2, pressure: float, radius: float) -> void:
	if tape != null:
		tape.sample(pos, pressure, radius)
	var in_ink := not background.is_night()
	var steps := maxi(ceili(_shade_pos.distance_to(pos) / SHADE_STEP), 1)
	for i in range(1, steps + 1):
		var at := _shade_pos.lerp(pos, float(i) / steps)
		for stroke in strokes:
			var before := stroke.shades
			var touched := (stroke.lift_shade(_shade, at, radius, in_ink) if _lifting
					else stroke.paint_shade(_shade, at, radius, pressure, in_ink))
			if touched and not shading.before.has(stroke):
				shading.before[stroke] = before
	_shade_pos = pos
	if not shading.before.is_empty() and not history.has(shading):
		_remember(shading)
		changed.emit()


## False si no ha encontrado ningún trazo.
func end_shade() -> bool:
	var done := _shading_done()
	_close_take(done)
	shading = null
	return done != null


func _shading_done() -> Shading:
	return shading if shading != null and not shading.before.is_empty() else null


## El lápiz se había apoyado del revés: lo que ha pintado no cuenta.
func revert_shading() -> void:
	if shading == null:
		return
	_close_take(null)
	history.erase(shading)
	_unshade(shading)
	shading = null


func _unshade(shading: Shading) -> void:
	for stroke: MusicalStroke in shading.before:
		stroke.show_shades(shading.before[stroke])


## Estos trazos ya no volverán: tampoco sus matices, ni lo que se apagaron.
func _forget_touches(strokes: Array[MusicalStroke]) -> void:
	for entry: Object in history:
		if entry is Shading or entry is Muting:
			for stroke in strokes:
				entry.before.erase(stroke)
	history = history.filter(func(entry: Object) -> bool: return not (entry is Shading or entry is Muting) or not entry.before.is_empty())


# --- Apagar y encender --------------------------------------------------------------


## Un toque: el trazo que haya en `pos` se apaga o se enciende, con todos los de su capa. False si ahí no hay ninguno.
func toggle(pos: Vector2) -> bool:
	var stroke := stroke_at(pos)
	if stroke == null:
		return false
	if tape != null:
		tape.drop_push()
		tape.begin(Tape.Kind.MUTE, false, {stroke = strokes.find(stroke), muted = not stroke.muted})
		tape.sample(pos, 0.0)
	_close_take(mute(stroke, not stroke.muted))
	return true


## El que se ve en `pos` o, si no hay ninguno, el más próximo de los que están casi debajo.
func stroke_at(pos: Vector2) -> MusicalStroke:
	var found: MusicalStroke = null
	var best := TAP_REACH / zoom
	for i in range(strokes.size() - 1, -1, -1): # El de encima, primero
		var gap := strokes[i].gap_to(pos, best, not background.is_night())
		if gap < best:
			best = gap
			found = strokes[i]
			if gap <= 0.0:
				break
	return found


## Deja así el trazo y, si es de un bucle, a todos los que comparten su capa: suenan a la vez. Los arcos van de uno en uno. Devuelve
## lo que ha quedado en el historial.
func mute(stroke: MusicalStroke, muted: bool) -> Muting:
	var layer := pool.by_id(stroke.layer_id)
	var after := {}
	var muting := Muting.new()
	for other: MusicalStroke in ([stroke] if layer == null or layer.is_bowed else layer.strokes):
		if other.muted != muted:
			muting.before[other] = other.muted
			after[other] = muted
	_remember(muting)
	_show_muted(after)
	changed.emit()
	return muting


## Trazo -> cómo queda. Lo borrado sigue borrado.
func _show_muted(values: Dictionary) -> void:
	var asleep := pool.layers.filter(func(layer: AudioLayer) -> bool: return layer.is_muted())
	for stroke: MusicalStroke in values:
		stroke.mute(values[stroke])
		if stroke.is_bowed and stroke.bow_mask != 0:
			audio.set_bow_muted(stroke.bow_slot, stroke.muted)
	for layer: AudioLayer in asleep: # Las que vuelven, ya en su sitio: sin deslizarse hasta él
		if layer.is_lit():
			layer.place()
			_update_layer(layer, 0.0)
	_send_muted(true)
	_send_cues()
	_send_gestures()
