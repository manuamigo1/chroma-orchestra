extends RefCounted
## Campo que deforma los trazos cercanos (en GPU) y modula su audio (en CPU).

const LayerModulation := preload("res://scripts/layer_modulation.gd")

## Debe coincidir con MAX_FIELDS en stroke_deform.gdshader.
const MAX_FIELDS := 12

var position := Vector2.ZERO
var radius := 170.0
var strength := 0.0 ## [0, 1]; 0 = inactivo
var drag := Vector2.ZERO ## Desplazamiento en el centro del campo, en píxeles
var twist := 0.0 ## Giro alrededor del centro, en radianes; positivo = sentido horario

## Movimiento del campo, en [0, 1]. Cada uno gobierna sus propios efectos.
var push := 1.0 ## Cuánto estira el lienzo: filtro y reverb
var agitation := 1.0 ## Cuánto se agita: trémolo y wobble

## Parámetros de LayerModulation a los que afecta: cuánto suma cada uno como máximo.
var opening_depth := 0.0 ## Parte del recorrido del filtro de cada instrumento
var reverb_depth := 0.0
var expression_depth := 0.0
var tremolo_depth := 0.0
var wobble_depth := 0.0


## Debe ser idéntica a falloff() en stroke_deform.gdshader.
static func falloff(distance: float, field_radius: float) -> float:
	return 1.0 - smoothstep(0.0, field_radius, distance)


## Suma su efecto sobre un trazo situado a `distance`, atenuado por `influence`.
func apply_to(modulation: LayerModulation, distance: float, influence := 1.0) -> void:
	var weight := falloff(distance, radius) * strength * influence
	modulation.opening += opening_depth * weight * push
	modulation.reverb += reverb_depth * weight * push
	modulation.expression += expression_depth * weight
	modulation.tremolo += tremolo_depth * weight * agitation
	modulation.wobble += wobble_depth * weight * agitation


static func _ease(from: float, to: float, delta: float, time_constant: float) -> float:
	return lerpf(from, to, 1.0 - exp(-delta / time_constant))
