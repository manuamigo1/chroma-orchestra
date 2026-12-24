extends RefCounted
## Los matices: tres pinceles que no pintan trazos, sino encima de ellos. Cada uno es un envío a un bus global del
## motor (send_fx.h) y se ve alrededor del trazo (stroke_shades.gd).

enum { WATER, ECHO, BREEZE }

const TITLES: Array[String] = ["Agua", "Eco", "Brisa"]
const COUNT := 3

## Cuánto deja la presión, del roce a fondo. Repasar no lo suma.
const STRENGTH := Vector2(0.30, 1.0)
## Con poco trozo pintado ya se tiene que oír: el envío crece deprisa al principio.
const SEND_CURVE := 0.7


static func strength_at(pressure: float, full_pressure: float) -> float:
	return lerpf(STRENGTH.x, STRENGTH.y, clampf(pressure / full_pressure, 0.0, 1.0) ** 0.8)
