extends "res://scripts/force_field.gd"
## Campo que se maneja con el lápiz, como si tirara del lienzo con una correa.
##
## Al apoyar, agarra ese punto y lo lleva consigo. Si el lápiz se aleja más que
## LEASH, el campo lo sigue a remolque. Al soltar, todo vuelve a reposo.
##   Presión   -> intensidad de la deformación y expresión
##   Empuje    -> filtro y reverb
##   Velocidad -> trémolo y wobble

## Con LEASH < radius / 1.5 la deformación nunca llega a plegar el trazo sobre sí mismo.
const LEASH := 90.0
const CONTACT_PUSH := 0.4 # Efecto de apoyar el lápiz sin empujar

# Un arrastre lento no agita; a partir de FULL_SPEED el efecto es completo.
const CALM_SPEED := 250.0 # px/s
const FULL_SPEED := 1800.0

# Constantes de tiempo, en segundos.
const GRAB_TIME := 0.05
const RELEASE_TIME := 0.35
const REGRAB_TIME := 0.03
const PUSH_TIME := 0.08
const AGITATION_RISE_TIME := 0.08
const AGITATION_FALL_TIME := 0.40

var _grabbed := false


func _init() -> void:
	cutoff_depth = 0.6
	reverb_depth = 0.45
	expression_depth = 0.45
	tremolo_depth = 0.8
	wobble_depth = 0.9
	push = 0.0
	agitation = 0.0


func update(delta: float, is_down: bool, pos: Vector2, pressure: float, speed: float) -> void:
	if not is_down:
		_grabbed = false
	elif not _grabbed and strength < 0.02:
		# Si aún se estaba relajando, espera unos milisegundos para no dar un salto.
		_grabbed = true
		position = pos
		push = 0.0
		agitation = 0.0

	if _grabbed:
		drag = (pos - position).limit_length(LEASH)
		position = pos - drag
		push = _ease(push, lerpf(CONTACT_PUSH, 1.0, drag.length() / LEASH), delta, PUSH_TIME)
		var shaking := smoothstep(CALM_SPEED, FULL_SPEED, speed)
		agitation = _ease(agitation, shaking, delta,
				AGITATION_RISE_TIME if shaking > agitation else AGITATION_FALL_TIME)
		strength = _ease(strength, sqrt(pressure), delta, GRAB_TIME)
	else:
		strength = _ease(strength, 0.0, delta, REGRAB_TIME if is_down else RELEASE_TIME)
		if strength < 0.001:
			strength = 0.0


static func _ease(from: float, to: float, delta: float, time_constant: float) -> float:
	return lerpf(from, to, 1.0 - exp(-delta / time_constant))
