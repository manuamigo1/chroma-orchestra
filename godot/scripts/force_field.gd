extends RefCounted
## Campo que deforma los trazos cercanos (en GPU) y modula su audio (en CPU).

const LayerModulation := preload("res://scripts/layer_modulation.gd")

## Los que caben en el shader, contando los reflejos: uno sin copias y todas las simetrías en dos centros distintos,
## por si la ventana cambia de tamaño a medio dibujo. Debe coincidir con MAX_FIELDS en ribbon.gdshaderinc.
const MAX_FIELDS := 41

var position := Vector2.ZERO
var radius := 170.0
var strength := 0.0 ## [0, 1]; 0 = inactivo
var drag := Vector2.ZERO ## Desplazamiento en el centro del campo, en píxeles

## Movimiento del campo, en [0, 1]. Cada uno gobierna sus propios efectos.
var push := 1.0 ## Cuánto estira el lienzo: filtro y reverb
var agitation := 1.0 ## Cuánto se agita: trémolo y wobble

## Parámetros de LayerModulation a los que afecta: cuánto suma cada uno como máximo.
var opening_depth := 0.0 ## Parte del recorrido del filtro de cada instrumento
var reverb_depth := 0.0
var expression_depth := 0.0
var tremolo_depth := 0.0
var wobble_depth := 0.0


## Debe ser idéntica a falloff() en ribbon.gdshaderinc.
static func falloff(distance: float, field_radius: float) -> float:
	return 1.0 - smoothstep(0.0, field_radius, distance)


## Derivada de falloff() respecto a la distancia, también como en el shader.
static func falloff_slope(distance: float, field_radius: float) -> float:
	var t := minf(distance / field_radius, 1.0)
	return -6.0 * t * (1.0 - t) / field_radius


## Suma su efecto sobre un trazo situado a `distance`.
func apply_to(modulation: LayerModulation, distance: float) -> void:
	var weight := falloff(distance, radius) * strength
	modulation.opening += opening_depth * weight * push
	modulation.reverb += reverb_depth * weight * push
	modulation.expression += expression_depth * weight
	modulation.tremolo += tremolo_depth * weight * agitation
	modulation.wobble += wobble_depth * weight * agitation


static func _ease(from: float, to: float, delta: float, time_constant: float) -> float:
	return lerpf(from, to, 1.0 - exp(-delta / time_constant))
