extends "res://scripts/force_field.gd"
## Campo que se maneja con el lápiz, como si tirara del lienzo con una correa.
##
## Al apoyar, agarra ese punto y lo lleva consigo. Si el lápiz se aleja más que
## LEASH, el campo lo sigue a remolque. Al soltar, todo vuelve a reposo.

## Con LEASH < radius / 1.5 la deformación nunca llega a plegar el trazo sobre sí mismo.
const LEASH := 90.0
const FULL_SPEED := 1500.0 # px/s
const CONTACT_GESTURE := 0.4 # Peso de apoyar el lápiz sin empujar

# Constantes de tiempo, en segundos.
const GRAB_TIME := 0.05
const RELEASE_TIME := 0.35
const REGRAB_TIME := 0.03
const GESTURE_TIME := 0.08

var _grabbed := false
var _gesture := 0.0


func _init() -> void:
	cutoff_depth = 0.6
	reverb_depth = 0.45
	expression_depth = 0.45


func update(delta: float, is_down: bool, pos: Vector2, pressure: float, speed: float) -> void:
	if not is_down:
		_grabbed = false
	elif not _grabbed and strength < 0.02:
		# Si aún se estaba relajando, espera unos milisegundos para no dar un salto.
		_grabbed = true
		position = pos
		_gesture = 0.0

	if _grabbed:
		drag = (pos - position).limit_length(LEASH)
		position = pos - drag
		var push := maxf(drag.length() / LEASH, minf(speed / FULL_SPEED, 1.0))
		var target := sqrt(pressure) * lerpf(CONTACT_GESTURE, 1.0, push)
		_gesture = lerpf(_gesture, target, _step(delta, GESTURE_TIME))
		strength = lerpf(strength, 1.0, _step(delta, GRAB_TIME))
	else:
		strength = lerpf(strength, 0.0, _step(delta, REGRAB_TIME if is_down else RELEASE_TIME))
		if strength < 0.001:
			strength = 0.0


func weight_at(distance: float) -> float:
	return super(distance) * _gesture


static func _step(delta: float, time_constant: float) -> float:
	return 1.0 - exp(-delta / time_constant)
