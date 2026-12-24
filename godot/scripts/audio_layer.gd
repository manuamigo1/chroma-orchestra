extends RefCounted
## Capa del motor compartida por una o más pinceladas cercanas del mismo instrumento.
## Con una sola pincelada suena exactamente como ella.
##
## La primera es el ancla: su forma fija el registro y la velocidad de la capa. Las que se
## unen no los tocan; solo la hacen florecer, subiendo su densidad.

const LayerModulation := preload("res://scripts/layer_modulation.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const ForceField := preload("res://scripts/force_field.gd")
const StrokeGesture := preload("res://scripts/stroke_gesture.gd")

# Lo que suman las pinceladas añadidas a la expresión del grupo.
const ACCENT := 0.15 # Al unirse una; decae solo
const ACCENT_TIME := 0.35 # Constantes de tiempo, en segundos
const MAX_PRESENCE := 0.10 # Límite al que tiende con muchas pinceladas
const PRESENCE_TIME := 0.35
const WORN := 0.35 # Parte de la densidad que conserva una capa casi borrada
const BLOOM := 0.14 # De la densidad que falta, lo que añade cada pincelada unida
# La imagen de lo que suena. Nivel del motor con el que cada instrumento se ve del todo
# encendido: a la misma sonoridad, sus picos son muy distintos.
const FULL_LEVEL: Array[float] = [0.24, 0.125, 0.16, 0.056, 0.045]
const LEVEL_CURVE := 0.6
const RISE_TIME := 0.05 # Constantes de tiempo, en segundos
const FALL_TIME := 0.45
const CALM_TIME := Vector2(0.30, 1.10) # En papel, al subir y al bajar: sin parpadeos
const SPARK: Array[float] = [0.0, 0.0, 0.5, 0.0, 1.3] # Arpa y celesta chispean al atacar
const SPARK_TIME := 0.28
const SPARK_PAUSE := 0.07 # s entre dos chispazos
const STRIKES := 97 # Repartos de chispas distintos antes de repetir
const GROUP_PAN_TIME := 0.25 # Hacia el centroide; una pincelada sola usa PAN_TIME

var id := -1
var role := 0
var strokes: Array[MusicalStroke] = []
var pan := 0.0 ## [-1, 1]
var gesture: StrokeGesture ## La del ancla; null mientras se dibuja
var modulation := LayerModulation.new() ## La del grupo: el pico de cada parámetro

var _one := LayerModulation.new() # La de una pincelada
var _accent := 0.0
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
	pan = stroke.pan


## Pincelada que se une a una capa que ya suena.
func join(stroke: MusicalStroke) -> void:
	strokes.append(stroke)
	stroke.layer_id = id
	_accent = ACCENT


## Una de sus pinceladas ya tiene forma. Solo cuenta la primera: aunque luego se borre, la
## capa conserva su registro y su velocidad.
func settle(stroke: MusicalStroke) -> void:
	if gesture == null:
		gesture = stroke.gesture


## Cada pincelada unida acerca la densidad al máximo; al borrarla, vuelve atrás. Lo que la goma se lleva de
## ellas también la aligera.
func density() -> float:
	var full := 1.0 - (1.0 - gesture.density) * (1.0 - BLOOM) ** (strokes.size() - 1)
	var left := 0
	var drawn := 0
	for stroke in strokes:
		left += stroke.points_left() if stroke.gesture != null else stroke.points.size()
		drawn += stroke.points.size()
	return full if left == drawn else snappedf(full * lerpf(WORN, 1.0, float(left) / drawn), 0.02)


## Una nota pedal, que no se mueve mientras solo haya trazos largos y bajos. En cuanto se le une otro, la capa
## echa a andar.
func is_held() -> bool:
	return strokes.all(func(stroke: MusicalStroke) -> bool: return stroke.gesture == null or stroke.gesture.held)


## `fields[0]` es el gesto manual; el resto, remolinos.
func update(delta: float, fields: Array[ForceField]) -> void:
	_accent *= exp(-delta / ACCENT_TIME)
	_presence = lerpf(_presence, MAX_PRESENCE * (1.0 - 1.0 / strokes.size()),
			1.0 - exp(-delta / PRESENCE_TIME))
	pan = lerpf(pan, _center_pan(),
			1.0 - exp(-delta / (GROUP_PAN_TIME if strokes.size() > 1 else MusicalStroke.PAN_TIME)))

	modulation.opening = 0.0
	modulation.reverb = 0.0
	modulation.expression = 0.0
	modulation.tremolo = 0.0
	modulation.wobble = 0.0
	for stroke in strokes:
		_measure(stroke, fields)
		modulation.opening = maxf(modulation.opening, _one.opening)
		modulation.reverb = maxf(modulation.reverb, _one.reverb)
		modulation.expression = maxf(modulation.expression, _one.expression)
		modulation.tremolo = maxf(modulation.tremolo, _one.tremolo)
		modulation.wobble = maxf(modulation.wobble, _one.wobble)
	modulation.expression = minf(modulation.expression + _presence + _accent, 1.0)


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
	for stroke in strokes:
		stroke.show_activity(_activity, _spark, _strike, _calm)


func _measure(stroke: MusicalStroke, fields: Array[ForceField]) -> void:
	_one.opening = stroke.opening
	_one.reverb = 0.0
	_one.expression = stroke.expression
	_one.tremolo = 0.0
	_one.wobble = 0.0
	for i in fields.size():
		var field := fields[i]
		var influence := 1.0 if i == 0 else stroke.vortex_influence
		if field.strength * influence > 0.0:
			var distance := stroke.distance_to_field(i, field.position, field.radius)
			if distance < field.radius:
				field.apply_to(_one, distance, influence)


## Centroide del grupo: una pincelada larga pesa más que una corta.
func _center_pan() -> float:
	var sum := 0.0
	var weight := 0.0
	for stroke in strokes:
		var size := stroke.points.size() - stroke.gone.count(1)
		sum += stroke.pan * size
		weight += size
	return sum / weight
