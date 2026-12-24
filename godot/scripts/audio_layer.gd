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
const BLOOM := 0.14 # De la densidad que falta, lo que añade cada pincelada unida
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


## Cada pincelada unida acerca la densidad al máximo; al borrarla, vuelve atrás.
func density() -> float:
	return 1.0 - (1.0 - gesture.density) * (1.0 - BLOOM) ** (strokes.size() - 1)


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
		sum += stroke.pan * stroke.points.size()
		weight += stroke.points.size()
	return sum / weight
