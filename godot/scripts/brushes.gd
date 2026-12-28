extends RefCounted
## Las herramientas de la música. Cada una decide el papel que toca lo que pinta; el pigmento, con sus tres filas,
## decide qué notas prefiere. El material es solo su dibujo: la plumilla (2) queda guardada, sin botón.

enum { CHARCOAL, WATERCOLOR, PENCIL, DROPS }
enum Nib { FINE, NORMAL, THICK } ## La punta: entre qué anchos se mueve la presión. No cambia lo que suena
## El toque: el bucle de siempre o, a mano, lo que dura el gesto (bow.gd): frotando la cuerda, que con el lápiz es soplar, o pulsándola. Están en los archivos: lo
## nuevo, al final.
enum Touch { LOOP, BOW, PLUCK }

const Palette := preload("res://scripts/stroke_palette.gd")

const TITLES: Array[String] = ["Carbón", "Acuarela", "Lápiz", "Gotas"]
const NIGHT_TITLES: Array[String] = ["Tiza", "Spray", "Lápiz", "Puntos"]
const MEDIUM: Array[int] = [0, 1, 3, 4] ## El de shaders/strokes/ y el de su dibujo en la barra
## Los de lo que se toca a mano. Están en los archivos: lo nuevo, al final.
const BRISTLES := 5 ## El arco del cello: cerdas
const LOOSE := 6 ## Las gotas sueltas
const SILK := 7 ## El arco de la viola: un velo
const BREATH := 8 ## El soplo del clarinete: una línea y su vaho
const BY_HAND: Dictionary[int, int] = {CHARCOAL: BRISTLES, WATERCOLOR: SILK, PENCIL: BREATH, DROPS: LOOSE}
## Con el que empieza cada una: el que suena a ella misma.
const HOME_PIGMENT: Array[int] = [0, 6, 8, 7]

## De cada punta, la parte del recorrido del material que va del roce al lápiz a fondo. La gruesa no pasa del ancho de la normal.
const NIBS: Array[Vector2] = [Vector2(0.0, 0.2), Vector2(0.0, 1.0), Vector2(0.5, 1.0)]

const _ROLE: Array[int] = [0, 1, 3, 2] # De role_layers.h: cello, viola, clarinete y arpa
const _CELESTA := 4


## Las gotas claras son la celesta; las demás, el arpa.
static func role_of(brush: int, pigment: int) -> int:
	return _CELESTA if brush == DROPS and Palette.row_of(pigment) == Palette.LIGHTS else _ROLE[brush]


## El toque que tiene cada una además del bucle. Es lo que dicen can_bow(), en bow.h, y can_pluck(), en pluck.h: frotan el cello y la
## viola, sopla el clarinete, y pulsan el arpa y la celesta.
static func hand_of(brush: int) -> Touch:
	return Touch.PLUCK if brush == DROPS else Touch.BOW


## Si tocada a mano se sopla: es un arco en todo, menos en el nombre y en el dibujo.
static func blows(brush: int) -> bool:
	return brush == PENCIL


## Si en papel es una aguada: multiplica lo que tiene debajo en lugar de taparlo.
static func is_wash(medium: int) -> bool:
	return medium in [MEDIUM[WATERCOLOR], SILK]


## Si lo que se toca a mano con ese papel son gotas sueltas; si no, es un arco.
static func plucks(role: int) -> bool:
	return role == _ROLE[DROPS] or role == _CELESTA
