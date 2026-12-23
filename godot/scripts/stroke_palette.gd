extends RefCounted
## Un color por papel musical, en el mismo orden que stroke_patterns.h.

const NAMES: Array[String] = ["Bajo", "Colchón", "Arpegio", "Canto", "Ostinato"]

## Hebras luminosas del trazo; también el color de su botón.
const FLAME: Array[Color] = [
	Color(0.46, 0.32, 1.0),
	Color(0.12, 0.62, 1.0),
	Color(1.0, 0.52, 0.20),
	Color(1.0, 0.24, 0.44),
	Color(0.28, 1.0, 0.56),
]
## Halo difuso alrededor.
const EDGE: Array[Color] = [
	Color(0.30, 0.10, 0.90),
	Color(0.10, 0.25, 0.85),
	Color(0.85, 0.22, 0.50),
	Color(0.75, 0.10, 0.60),
	Color(0.05, 0.55, 0.55),
]
