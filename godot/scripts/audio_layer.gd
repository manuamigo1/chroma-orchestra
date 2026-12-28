extends RefCounted
## Capa del motor compartida por una o más pinceladas cercanas de la misma herramienta.
## Con una sola pincelada suena exactamente como ella.
##
## La primera es el ancla: su forma y su color fijan el registro, el motivo y las notas de la capa. Las que se
## unen no los tocan; solo la hacen florecer, subiendo su densidad.
##
## Lo que la goma se lleva se calla: cada pincelada dice qué tramos de su recorrido conserva, y la capa toca los
## que conserve alguna de ellas.
##
## Las que están apagadas (`MusicalStroke.muted`) conservan su sitio, pero no cuentan. Con todas así, la capa calla entera y se queda
## como si ninguna lo estuviera: al encenderla no hay nada que recomponer.
##
## La de los trazos de arco (`is_bowed`) no tiene ancla ni forma: cada uno lleva su gesto, y aquí solo comparten el empuje y
## los matices. También son así las gotas sueltas (`is_plucked`).

const Brushes := preload("res://scripts/brushes.gd")
const LayerModulation := preload("res://scripts/layer_modulation.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const Mirror := preload("res://scripts/mirror.gd")
const ForceField := preload("res://scripts/force_field.gd")
const StrokeGesture := preload("res://scripts/stroke_gesture.gd")
const RoleSound := preload("res://scripts/role_sound.gd")

# Lo que suman las pinceladas añadidas a la expresión del grupo.
const ACCENT := 0.15 # Al unirse una; decae solo
const ACCENT_TIME := 0.35 # Constantes de tiempo, en segundos
const MAX_PRESENCE := 0.10 # Límite al que tiende con muchas pinceladas
const PRESENCE_TIME := 0.35
const BLOOM := 0.14 # De la densidad que falta, lo que añade cada pincelada unida
# La imagen de lo que suena. Nivel del motor con el que cada instrumento se ve del todo
# encendido: a la misma sonoridad, sus picos son muy distintos.
const FULL_LEVEL: Array[float] = [0.24, 0.125, 0.16, 0.056, 0.045]
const LEVEL_CURVE := 0.6
const RISE_TIME := 0.05 # Constantes de tiempo, en segundos
const FALL_TIME := 0.45
const CALM_TIME := Vector2(0.30, 1.10) # En papel, al subir y al bajar: sin parpadeos
const SPARK: Array[float] = [0.0, 0.0, 0.5, 0.0, 1.3] # Arpa y celesta chispean al atacar
const VOLUME_TIME := 0.08
const SPARK_TIME := 0.28
const SPARK_PAUSE := 0.07 # s entre dos chispazos
const WHOLE := 0xFFFFFFFF # Ningún tramo callado
const VIOLA := 1 # El único papel que toca acordes
const STRIKES := 97 # Repartos de chispas distintos antes de repetir
const GROUP_PAN_TIME := 0.25 # Hacia el centroide; una pincelada sola usa PAN_TIME
const CLOSED := 0.004 # Una apertura menor es ninguna: el motor deja de repartir las notas

var id := -1
var role := 0
var is_bowed := false ## La que comparten los trazos de arco de su papel, o sus gotas sueltas
var is_plucked: bool: ## Son gotas sueltas
	get:
		return is_bowed and Brushes.plucks(role)
var strokes: Array[MusicalStroke] = []
var pan := 0.0 ## [-1, 1]
var spread := 0.0 ## Cuánto se abre alrededor de `pan`, en [0, 1]: la del trazo que más se abra
var gesture: StrokeGesture ## La del ancla; null mientras se dibuja
var tone := 0 ## El de su pigmento (MusicalStroke.tone)
var mirror_voice := false ## La lleva si el ancla tiene cuatro copias (mirror.gd)
var volume := 1.0 ## El nivel de su instrumento; se ve en sus trazos
var modulation := LayerModulation.new() ## La del grupo: el pico de cada parámetro

var _one := LayerModulation.new() # La de una pincelada
var _accent := 0.0
var _shown_volume := 1.0
var _presence := 0.0
var _activity := MusicalStroke.REST_ACTIVITY
var _calm := MusicalStroke.REST_ACTIVITY
var _level := 0.0 # El del fotograma anterior
var _spark := 0.0
var _since_spark := 1.0
var _strike := 0


## Primera pincelada: la capa nace donde está ella.
func start_with(stroke: MusicalStroke) -> void:
	strokes.append(stroke)
	stroke.layer_id = id
	place()


## Suena desde el primer instante donde están sus trazos.
func place() -> void:
	pan = 0.0
	spread = 0.0
	if is_bowed: # Cada trazo tiene su sitio
		return
	pan = _center_pan()
	for stroke in _heard():
		spread = maxf(spread, stroke.spread)


## Pincelada que se une a una capa que ya suena.
func join(stroke: MusicalStroke) -> void:
	strokes.append(stroke)
	stroke.layer_id = id
	if not is_bowed:
		_accent = ACCENT


## Una de sus pinceladas ya tiene forma. Solo cuenta la primera: aunque luego se borre, la
## capa conserva lo que fijó.
func settle(stroke: MusicalStroke) -> void:
	if gesture == null:
		gesture = stroke.gesture
		tone = stroke.tone()
		mirror_voice = stroke.copies.size() == Mirror.VOICE_FOLD


## Le queda alguna pincelada encendida.
func is_lit() -> bool:
	return strokes.any(func(stroke: MusicalStroke) -> bool: return not stroke.muted)


## Calla entera. Los arcos se apagan de uno en uno, así que su capa nunca.
func is_muted() -> bool:
	return not is_bowed and not is_lit()


## Las que deciden cómo suena: las encendidas o, si no hay ninguna, todas.
func _heard() -> Array[MusicalStroke]:
	var lit := strokes.filter(func(stroke: MusicalStroke) -> bool: return not stroke.muted)
	return strokes if lit.is_empty() else lit


## Cada pincelada unida acerca la densidad al máximo; al borrarla, vuelve atrás.
func density() -> float:
	return 1.0 - (1.0 - gesture.density) * (1.0 - BLOOM) ** (_heard().size() - 1)


## Lo que se manda al motor, en el orden de AudioBridge.set_layer_gesture().
func shape() -> Array:
	return [gesture.register_shift, density(), is_held(), gesture.cycle_beats, tone,
			gesture.voicing if role == VIOLA else StrokeGesture.NATURAL, mirror_voice]


## Los tramos que siguen sonando, uno por bit.
func mask() -> int:
	var bits := 0
	for stroke in _heard():
		bits |= stroke.mask()
	return bits


## Una nota pedal, que no se mueve mientras solo haya trazos largos y bajos. En cuanto se le une otro, la capa
## echa a andar. La que se está dibujando aún no dice nada.
func is_held() -> bool:
	var shaped := _heard().filter(func(stroke: MusicalStroke) -> bool: return stroke.gesture != null)
	return not shaped.is_empty() and shaped.all(func(stroke: MusicalStroke) -> bool: return stroke.gesture.held)


func update(delta: float, fields: Array[ForceField]) -> void:
	var heard := _heard()
	_accent *= exp(-delta / ACCENT_TIME)
	_presence = lerpf(_presence, MAX_PRESENCE * (1.0 - 1.0 / heard.size()),
			1.0 - exp(-delta / PRESENCE_TIME))
	var follow := 1.0 - exp(-delta / (GROUP_PAN_TIME if heard.size() > 1 else MusicalStroke.PAN_TIME))
	pan = 0.0 if is_bowed else lerpf(pan, _center_pan(), follow)

	modulation.opening = 0.0
	modulation.reverb = 0.0
	modulation.expression = 0.0
	modulation.tremolo = 0.0
	modulation.wobble = 0.0
	modulation.sends = Vector3.ZERO
	var widest := 0.0
	for stroke in heard:
		widest = maxf(widest, 0.0 if is_bowed else stroke.spread)
		_measure(stroke, fields)
		modulation.opening = maxf(modulation.opening, _one.opening)
		modulation.reverb = maxf(modulation.reverb, _one.reverb)
		modulation.expression = maxf(modulation.expression, _one.expression)
		modulation.tremolo = maxf(modulation.tremolo, _one.tremolo)
		modulation.wobble = maxf(modulation.wobble, _one.wobble)
		modulation.sends = modulation.sends.max(stroke.sends) # Un matiz es de la capa: manda el trazo que más lleve
		if not is_bowed: # Mojaría también a los que no tienen copias
			modulation.sends.y = maxf(modulation.sends.y, Mirror.echo_of(stroke.copies.size())) # Ni se ve ni se borra
	spread = lerpf(spread, widest, follow)
	if widest == 0.0 and spread < CLOSED:
		spread = 0.0
	modulation.expression = minf(modulation.expression + (0.0 if is_bowed else _presence + _accent), 1.0)


## Enseña en sus pinceladas lo que toca de verdad: `level` es el del motor. Con la música
## parada, un punto medio.
func show_level(delta: float, level: float, playing: bool) -> void:
	level = pow(minf(level / FULL_LEVEL[role], 1.0), LEVEL_CURVE)
	var target := level if playing else MusicalStroke.REST_ACTIVITY
	_activity = lerpf(_activity, target, 1.0 - exp(-delta / (RISE_TIME if target > _activity else FALL_TIME)))
	_calm = lerpf(_calm, _activity, 1.0 - exp(-delta / (CALM_TIME.x if _activity > _calm else CALM_TIME.y)))
	_since_spark += delta
	_spark *= exp(-delta / SPARK_TIME)
	if playing and SPARK[role] > 0.0 and level > 1.15 * _level + 0.05 and _since_spark > SPARK_PAUSE:
		_since_spark = 0.0
		_spark = SPARK[role] * maxf(level, 0.4)
		_strike = (_strike + 1) % STRIKES
	_level = level
	_shown_volume = lerpf(_shown_volume, volume, 1.0 - exp(-delta / VOLUME_TIME)) if absf(_shown_volume - volume) > 0.002 else volume
	for stroke in strokes:
		stroke.show_volume(_shown_volume)
		if is_plucked: # Quietas: que suene una no enciende a las demás
			stroke.show_activity(MusicalStroke.REST_ACTIVITY, 0.0, 0.0, MusicalStroke.REST_ACTIVITY)
		elif not is_bowed: # Un arco enseña solo lo suyo (Painting._follow_bows)
			stroke.show_activity(_activity, _spark, _strike, _calm)


## Lo que se ve sonar, en [0, 1].
func activity() -> float:
	return _activity


func _measure(stroke: MusicalStroke, fields: Array[ForceField]) -> void:
	_one.opening = 0.0 if is_bowed else stroke.opening # La presión de un arco ya va en su gesto
	_one.reverb = 0.0
	_one.expression = RoleSound.BOW_EXPRESSION if is_bowed else stroke.expression
	_one.tremolo = 0.0
	_one.wobble = 0.0
	for field in fields:
		if field.strength > 0.0:
			var distance := stroke.nearest_to(field.position, field.radius)
			if distance < field.radius:
				field.apply_to(_one, distance)


## Centroide del grupo: una pincelada larga pesa más que una corta.
func _center_pan() -> float:
	var sum := 0.0
	var weight := 0.0
	for stroke in _heard():
		var size := stroke.points.size() - stroke.gone.count(1)
		sum += stroke.pan * size
		weight += size
	return sum / weight
