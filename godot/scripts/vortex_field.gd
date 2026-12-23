extends "res://scripts/force_field.gd"
## Remolino: campo anclado que retuerce el lienzo al compás del reloj, sin que nadie
## lo toque. Se aprieta y se afloja en un ciclo, y la modulación crece con el giro.
## El tamaño marca el ritmo: cuanto más pequeño, más corto es el ciclo.

const DEFAULT_RADIUS := 170.0
const MIN_RADIUS := 80.0
const MAX_RADIUS := 280.0
const MAX_TWIST := 1.7 # rad
const LOOSE := 0.25 # Parte del giro que conserva en el punto más flojo

# Constantes de tiempo, en segundos.
const APPEAR_TIME := 0.15
const VANISH_TIME := 0.20
const RESIZE_TIME := 0.05
const TURN_TIME := 0.05 # Suaviza el reloj, que avanza por bloques, y los cambios de ciclo

var target_radius := DEFAULT_RADIUS:
	set(value):
		target_radius = clampf(value, MIN_RADIUS, MAX_RADIUS)
var vanishing := false
var spin := 0.0 ## Ángulo del dibujo del remolino, en radianes


func _init() -> void:
	radius = MIN_RADIUS
	push = LOOSE
	opening_depth = 0.85
	reverb_depth = 0.35
	tremolo_depth = 0.6
	wobble_depth = 0.4


## Duración del ciclo, en beats: siempre cabe un número entero en dos compases de 4/4.
func cycle_beats() -> float:
	if target_radius < 130.0:
		return 2.0
	return 4.0 if target_radius < 220.0 else 8.0


## `beat` es la posición del reloj maestro: en pausa, el remolino se queda quieto.
func update(delta: float, beat: float) -> void:
	strength = _ease(strength, 0.0 if vanishing else 1.0, delta,
			VANISH_TIME if vanishing else APPEAR_TIME)
	radius = _ease(radius, target_radius, delta, RESIZE_TIME)
	var phase := fposmod(beat / cycle_beats(), 1.0)
	# Flojo al empezar cada ciclo y apretado a la mitad.
	push = _ease(push, lerpf(LOOSE, 1.0, 0.5 - 0.5 * cos(TAU * phase)), delta, TURN_TIME)
	agitation = push
	twist = MAX_TWIST * push
	spin = lerp_angle(spin, TAU * phase, 1.0 - exp(-delta / TURN_TIME))


func is_gone() -> bool:
	return vanishing and strength < 0.005
