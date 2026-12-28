extends RefCounted
## Las herramientas de la música. Cada una decide el papel que toca lo que pinta; el pigmento, con sus tres filas,
## decide qué notas prefiere. El material es solo su dibujo: la plumilla (2) queda guardada, sin botón.

enum { CHARCOAL, WATERCOLOR, PENCIL, DROPS }
enum Nib { FINE, NORMAL, THICK } ## La punta: entre qué anchos se mueve la presión. No cambia lo que suena
enum Touch { LOOP, BOW } ## El toque: el bucle de siempre o, frotando, lo que dura el gesto (bow.gd)

const Palette := preload("res://scripts/stroke_palette.gd")

const TITLES: Array[String] = ["Carbón", "Acuarela", "Lápiz", "Gotas"]
const NIGHT_TITLES: Array[String] = ["Tiza", "Spray", "Lápiz", "Puntos"]
const MEDIUM: Array[int] = [0, 1, 3, 4] ## El de shaders/strokes/ y el de su dibujo en la barra
const BRISTLES := 5 ## El material de los trazos de arco, sean de la herramienta que sean
## Con el que empieza cada una: el que suena a ella misma.
const HOME_PIGMENT: Array[int] = [0, 6, 8, 7]

## De cada punta, la parte del recorrido del material que va del roce al lápiz a fondo. La gruesa no pasa del ancho de la normal.
const NIBS: Array[Vector2] = [Vector2(0.0, 0.2), Vector2(0.0, 1.0), Vector2(0.5, 1.0)]

const _ROLE: Array[int] = [0, 1, 3, 2] # De role_layers.h: cello, viola, clarinete y arpa
const _CELESTA := 4


## Las gotas claras son la celesta; las demás, el arpa.
static func role_of(brush: int, pigment: int) -> int:
	return _CELESTA if brush == DROPS and Palette.row_of(pigment) == Palette.LIGHTS else _ROLE[brush]


## Si puede tocar con arco: es lo que dice can_bow(), en bow.h. Hoy, solo el cello.
static func can_bow(brush: int) -> bool:
	return brush == CHARCOAL
