extends RefCounted
## Las copias de un trazo simétrico: dónde se dibuja otra vez la misma cinta. El trazo sigue siendo uno, con una
## sola capa de sonido; solo se repite su imagen. A cambio, la capa se abre a los lados tanto como se separan las
## copias, y además:
##   1  sin espejo      2  izquierda y derecha      4  también arriba y abajo: una voz espejo
##   6 y 8  mandala: un poco de Eco

const FOLDS: Array[int] = [1, 2, 4, 6, 8]
const VOICE_FOLD := 4 # La que lleva voz espejo (mirror_voice.h)
const ECHO_FOLD := 6 # Desde aquí, Eco
const ECHO_SEND := 0.25 # Menos que el roce más leve del pincel de Eco: se intuye
const MIN_SPREAD := 0.4 # Con las copias juntas en el centro también se nota


## Lo que se abre el sonido cuando las copias están, de media, a `reach` del centro: 0 en él, 1 en los bordes.
static func spread_at(reach: float) -> float:
	return lerpf(MIN_SPREAD, 1.0, reach)


static func echo_of(fold: int) -> float:
	return ECHO_SEND if fold >= ECHO_FOLD else 0.0


## Las transformaciones de cada copia alrededor de `center`. La primera es siempre el trazo tal cual.
static func copies(fold: int, center: Vector2) -> Array[Transform2D]:
	if fold < 2:
		return [Transform2D.IDENTITY]
	var to_center := Transform2D(0.0, -center)
	var back := Transform2D(0.0, center)
	var flip := Transform2D(Vector2(-1.0, 0.0), Vector2(0.0, 1.0), Vector2.ZERO)
	var placed: Array[Transform2D] = []
	@warning_ignore("integer_division")
	var turns := fold / 2
	for k in turns:
		var turn := Transform2D(TAU * k / turns, Vector2.ZERO)
		placed.append(back * turn * to_center if k > 0 else Transform2D.IDENTITY)
		placed.append(back * turn * flip * to_center)
	return placed
