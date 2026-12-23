extends RefCounted
## Sonido de cada papel en el lienzo, en el mismo orden que role_layers.h: cello, viola,
## arpa, clarinete y celesta.

## Filtro en reposo y tope al que lo abre el gesto. El recorrido entre ambos es de cada
## instrumento, así que un gesto completo lo agota sin pasarse.
const REST_CUTOFF: Array[float] = [0.55, 0.45, 0.75, 0.65, 0.82]
const TOP_CUTOFF: Array[float] = [0.98, 0.98, 1.00, 0.98, 1.00]

## Arpa y celesta solo leen la expresión al atacar cada nota. A cambio, sus colas responden
## algo más a estos efectos; con un solo campo a fondo ninguno pasa de 1.
const REVERB_GAIN: Array[float] = [1.0, 1.0, 1.3, 1.0, 1.3]
const TREMOLO_GAIN: Array[float] = [1.0, 1.0, 1.25, 1.0, 1.25]
const WOBBLE_GAIN: Array[float] = [1.0, 1.0, 1.1, 1.0, 1.1]


## `opening` en [0, 1]: 0 = reposo, 1 = tope.
static func cutoff_at(role: int, opening: float) -> float:
	return lerpf(REST_CUTOFF[role], TOP_CUTOFF[role], clampf(opening, 0.0, 1.0))
