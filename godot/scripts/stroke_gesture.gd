extends RefCounted
## Lo que la forma de un trazo dice de cómo toca su capa. Se mide una sola vez, al soltar el
## lápiz; el motor lo acota después a lo que admite cada instrumento (gesture.h).
##   Altura en el lienzo -> registro: arriba agudo, abajo grave, en el centro tal cual
##   Tamaño              -> motivo: corto, de 1 o 2 tiempos que se repiten; medio, de 1 o 2 compases;
##                          largo y amplio, la frase entera
##   Sinuosidad          -> densidad: liso, un esqueleto; rizado o quebrado, lleno de detalle
##   Tercio del lienzo   -> cuánto suena una aguada: arriba, un hilo; en el centro, todo; abajo, la raíz
##   Largo, bajo y liso  -> una nota pedal: suena sin moverse mientras no cambie la sección, para construir encima

const MAX_REGISTER := 7 # Peldaños de la escala: una octava
# Distancia al centro del lienzo, de 0 a 1 en el borde: hasta aquí no cambia nada y, a partir
# de aquí, la octava entera.
const REGISTER_FROM := 0.15
const REGISTER_FULL := 0.75
# Beats que dura el motivo según el tamaño del trazo, en anchos del lienzo. Más largo, la frase entera (0).
const CYCLES := {0.12: 1.0, 0.24: 2.0, 0.40: 4.0, 0.55: 8.0}
# Longitud recorrida entre distancia de punta a punta.
const GENTLE := 1.25 # Una curva suave: la densidad neutra
const CURLY := 2.5 # Desde aquí, la máxima
const STRAIGHT_DENSITY := 0.1
# Nota pedal: en el tercio de abajo, de casi medio lienzo de largo y sin rizos.
const HIGH := 0.34 # Del alto: los tercios de arriba y de abajo
const HELD_HEIGHT := 0.66
const HELD_LENGTH := 0.45 # Del ancho
const HELD_SINUOSITY := 1.6

enum { NATURAL, AIR, FULL, ROOT } # Voicing, en gesture.h

var register_shift := 0 ## Peldaños, en [-7, 7]
var cycle_beats := 0.0 ## 1, 2, 4 u 8; 0 = la frase entera
var voicing := FULL
var density := 0.5 ## [0, 1]
var held := false ## Nota pedal


static func measure(points: PackedVector2Array, canvas: Vector2) -> RefCounted:
	var length := 0.0
	var height := points[0].y
	var bounds := Rect2(points[0], Vector2.ZERO)
	for i in range(1, points.size()):
		length += points[i - 1].distance_to(points[i])
		height += points[i].y
		bounds = bounds.expand(points[i])
	height /= points.size()

	var gesture := new()
	var up := 1.0 - 2.0 * height / canvas.y
	gesture.register_shift = roundi(signf(up) * MAX_REGISTER
			* clampf(inverse_lerp(REGISTER_FROM, REGISTER_FULL, absf(up)), 0.0, 1.0))

	# Un rizo recorre mucho en poco sitio: cuenta también lo que ocupa. En un trazo recto,
	# el tamaño es justo su longitud.
	var size := sqrt(length * bounds.size.length()) / canvas.x
	for limit: float in CYCLES:
		if size < limit:
			gesture.cycle_beats = CYCLES[limit]
			break
	gesture.voicing = AIR if height < HIGH * canvas.y else ROOT if height > HELD_HEIGHT * canvas.y else FULL

	# Un trazo que se cierra sobre sí mismo no tiene distancia entre puntas: es sinuoso.
	var sinuosity := length / maxf(points[0].distance_to(points[-1]), 1.0)
	if sinuosity < GENTLE:
		gesture.density = remap(maxf(sinuosity, 1.0), 1.0, GENTLE, STRAIGHT_DENSITY, 0.5)
	else:
		gesture.density = minf(remap(log(sinuosity), log(GENTLE), log(CURLY), 0.5, 1.0), 1.0)
	gesture.held = height > HELD_HEIGHT * canvas.y and bounds.size.x > HELD_LENGTH * canvas.x and sinuosity < HELD_SINUOSITY
	return gesture
