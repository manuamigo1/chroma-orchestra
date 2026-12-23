extends RefCounted
## Campo que deforma los trazos cercanos (en GPU) y modula su audio (en CPU).

## Debe coincidir con MAX_FIELDS en stroke_deform.gdshader.
const MAX_FIELDS := 12

var position := Vector2.ZERO
var radius := 170.0
var strength := 0.0 ## [0, 1]; 0 = inactivo
var drag := Vector2.ZERO ## Desplazamiento en el centro del campo, en píxeles

## Parámetros de LayerModulation a los que afecta: cuánto suma cada uno con peso 1.
var cutoff_depth := 0.0
var reverb_depth := 0.0
var expression_depth := 0.0


## Debe ser idéntica a falloff() en stroke_deform.gdshader.
static func falloff(distance: float, field_radius: float) -> float:
	return 1.0 - smoothstep(0.0, field_radius, distance)


## Peso [0, 1] de la modulación sobre un trazo situado a `distance`.
func weight_at(distance: float) -> float:
	return falloff(distance, radius) * strength
