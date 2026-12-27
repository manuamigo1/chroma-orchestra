extends RefCounted
## «La gran ola de Kanagawa» (Hokusai, hacia 1831, dominio público), pintada con el preludio en mi menor de Chopin
## (pieces/chopin_op28_4.chroma-piece). Aquí están solo las curvas, los colores y el orden; las notas las pone
## score_painter.gd.
##
##   Clarinete (lápiz)        el contorno, la cresta y las garras
##   Viola (acuarela)         el cuerpo de la ola, en tres azules
##   Cello (carbón)           el horizonte, los senos oscuros y la base del mar
##   Arpa (gotas)             las salpicaduras de la cresta
##   Celesta (gotas claras)   la espuma de las garras
##   Paisaje, que no suena    el cielo, el Fuji y las barcas
##
## Un solo lápiz: nada empieza antes de que acabe lo anterior. Todo está hecho a mano sobre un lienzo de CANVAS; el orden es
## también el de las capas de pigmento.

const ScorePainter := preload("res://scripts/score_painter.gd")
const Guide := ScorePainter.Guide
const Brushes := preload("res://scripts/brushes.gd")
const LandShape := preload("res://scripts/land_shape.gd")
const Papers := preload("res://scripts/papers.gd")
const Painting := preload("res://scripts/painting.gd")
const Tape := preload("res://scripts/tape.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")

const PIECE := "res://pieces/chopin_op28_4.chroma-piece"
const CANVAS := Vector2i(1152, 648)
const BIOME := "ambient" ## De quién son las tintas
const PAPER := Papers.SHEET
const TINT := 4 # Pergamino
const LEVELS := {2: 0.5, 4: 0.6} ## Papel -> nivel en Equilibrio: el arpa tapaba al clarinete
const LATER := [[75.85, 4, 0.48]] ## Beat, papel y nivel: en su segunda entrada, la celesta queda más al descubierto
const LAST_BEAT := 88.0 ## Después, 16 beats de obra terminada: los acordes del final

const DARK := 0 # Los tres azules, en la caja de la música
const BLUE := 5
const PALE := 10
const TEAL := 2
const UNEVEN: Array[float] = [0.10, -0.16, 0.04, -0.08, 0.16, -0.04] # Parte del tamaño o de la distancia que varía cada uno
const FOAM := 10 # En papel no hay blanco: azul muy claro y papel sin pintar

const FINE := Brushes.Nib.FINE
const NORMAL := Brushes.Nib.NORMAL
const THICK := Brushes.Nib.THICK

var guides: Array[Guide] = []


func _init() -> void:
	_calm()
	_storm()


## Quien la pinta, con las notas de la pieza (AudioBridge.get_scene_notes()).
static func painter(notes: Array) -> ScorePainter:
	var made := ScorePainter.new(notes, new().guides, CANVAS)
	made.levels = LATER.duplicate()
	return made


## Deja una obra vacía, y ya en el árbol, lista para que la pinte score_painter.gd: con su cinta, su escena parada en la primera
## nota, sus niveles y su papel. `piece` es la escena, tal como la da el puente en el que se ha cargado.
static func prepare(painting: Painting, tape: Tape, piece: Dictionary) -> void:
	var biome := SceneLibrary.wearing(BIOME, [])
	painting.tape = tape
	painting.pool.written = piece.written
	painting.audio.set_scene(piece.id)
	tape.opening = piece.opening
	tape.enter_scene(piece.id, piece.bpm)
	for role: int in LEVELS:
		ScorePainter.set_level(painting, role, LEVELS[role])
	painting.show_biome(biome, Vector2.ZERO, true)
	painting.show_paper(PAPER, TINT, Vector2.ZERO, true)
	painting.advance(0.0) # La cinta se pone en el beat en el que espera el reloj


## La sección A: el sitio, y la ola que se levanta.
func _calm() -> void:
	# La anacrusa: los tres que tienen partitura, uno detrás de otro.
	_line(3.00, 0.34, DARK, FINE, [0.3, 0.7, 0.8], 6, "4,342 70,286 128,214")
	_coal(3.36, 0.28, DARK, FINE, [0.4, 0.5, 0.2], 3, "690,436 860,433 1040,436 1148,434")
	_wash(3.66, 0.32, PALE, NORMAL, [0.5, 0.7, 0.6], 6, "8,420 60,350 130,266")

	_land(4.1, 1.1, LandShape.Tool.SKY, 5, [0.35, 0.5, 0.3], "700,300 880,280 1090,300")
	_line(5.4, 1.1, DARK, FINE, [0.8, 1.0, 0.9], 8, "108,238 134,206 190,142 268,88 352,58")
	_wash(6.7, 1.2, PALE, NORMAL, [0.7, 0.85, 0.7, 0.4], 8, "20,500 96,384 170,284 250,192 340,130 440,104 530,124")

	_land(8.1, 1.2, LandShape.Tool.FIGURE, 3, [0.5], "640,434 690,404 728,366 744,350 754,354 766,349 784,364 826,402 884,434 760,436 642,435")
	_line(9.5, 1.0, DARK, FINE, [0.9, 1.0, 0.8, 0.6], 6, "322,68 368,54 434,46 508,66 566,112 604,178")
	_wash(10.7, 1.2, PALE, NORMAL, [0.8, 0.9, 0.7, 0.4], 8, "110,540 170,430 236,326 310,236 392,178 470,146 540,146")

	_land(12.1, 0.6, LandShape.Tool.FIGURE, 13, [0.5], "712,384 734,358 745,349 754,354 766,349 780,360 802,384 788,377 778,388 766,376 754,390 742,376 730,388")
	_coal(12.9, 1.0, DARK, FINE, [0.3, 0.8, 0.5], 5, "404,318 420,398 468,466 540,516")
	_wash(14.1, 1.2, PALE, THICK, [0.5, 0.8, 0.6, 0.1], 6, "470,570 376,506 328,424 318,336 350,254 418,192")

	_line(16.1, 1.2, DARK, FINE, [0.5, 0.8, 0.6], 8, "405,300 408,350 424,404 468,466 540,516 640,552")
	_wash(17.5, 1.1, PALE, NORMAL, [0.4, 0.7, 0.4], 6, "560,592 700,600 860,588 1010,556 1146,500")
	_land(18.8, 0.9, LandShape.Tool.SKY, 8, [0.2, 0.35, 0.2], "640,392 800,380 960,386 1120,392")

	_land(20.1, 0.9, LandShape.Tool.FIGURE, 1, [0.5], "884,474 930,496 990,499 1050,482 1098,450 1090,476 1056,502 994,516 930,512")
	_line(21.2, 1.2, DARK, FINE, [0.4, 0.7, 0.6], 6, "640,552 760,566 880,562 1000,538 1090,502 1148,466")
	_coal(22.6, 1.1, DARK, FINE, [0.4, 0.9, 0.4], 6, "600,590 740,604 880,598 1020,570 1140,520")

	_line(24.1, 1.3, DARK, FINE, [0.5, 1.0, 0.6], 6, "4,584 90,540 168,488 226,446 280,486 356,548 470,590 600,618")
	_wash(25.6, 1.1, BLUE, NORMAL, [0.3, 0.55, 0.3], 5, "40,606 130,560 224,506 310,564 420,612")
	_rowers(26.9, 0.9, "904,484 950,492 1000,492 1052,478", 7)

	# El arpa entra: las primeras gotas saltan de la cresta.
	_drops(28.05, 1.3, BLUE, NORMAL, [0.07, 0.20, 0.10], "400,38 476,24 552,38 622,88 660,150")
	_wash(29.6, 1.2, BLUE, FINE, [0.5, 1.0, 0.9, 0.4], 6, "14,470 90,362 164,264 246,176 336,116 430,86 512,98")
	_coal(30.9, 1.0, DARK, NORMAL, [0.3, 0.5, 0.3], 6, "20,634 180,626 340,634 500,642")

	_drops(32.1, 0.9, BLUE, NORMAL, [0.06, 0.15, 0.06], "560,22 624,46 676,96")
	_wash(33.2, 1.2, BLUE, FINE, [0.6, 1.0, 0.9, 0.4], 6, "60,540 136,420 206,318 286,226 372,166 462,136 540,140")
	_line(34.6, 1.1, DARK, FINE, [0.2, 0.5, 0.3], 8, "50,448 124,348 200,254 290,170 390,118")

	_drops(36.1, 0.9, BLUE, NORMAL, [0.06, 0.15, 0.06], "642,116 690,164 712,232")
	_line(37.2, 1.3, DARK, FINE, [0.6, 0.9, 0.6], 10, "604,178 556,160 506,168 456,200 420,250 404,318")

	_land(40.1, 0.9, LandShape.Tool.FIGURE, 1, [0.5], "596,496 646,518 704,522 758,506 796,478 786,502 748,532 690,542 634,532")
	_wash(41.2, 1.2, BLUE, FINE, [0.6, 1.0, 0.9, 0.4], 6, "160,470 214,376 276,290 352,218 430,170 500,152")
	_line(42.6, 1.1, DARK, FINE, [0.2, 0.5, 0.3], 8, "120,470 190,362 262,270 346,196 440,150")

	_coal(44.1, 1.2, DARK, NORMAL, [0.3, 0.55, 0.35], 6, "520,640 680,632 860,634 1020,614 1146,570")
	_wash(45.6, 1.2, BLUE, FINE, [0.6, 1.0, 0.9, 0.4], 6, "440,560 372,492 336,414 330,330 362,254 420,196")
	_rowers(46.9, 0.9, "616,508 660,516 708,515 754,503", 6)

	_line(48.1, 1.5, DARK, NORMAL, [0.2, 0.4, 0.45, 0.3], 18, "10,356 96,276 196,158 304,92 412,64 504,82 580,150")
	_wash(49.9, 1.5, DARK, FINE, [0.4, 0.8, 0.8, 0.3], 8, "20,540 110,404 184,300 266,206 356,146 450,118")


## La B: la ola rompe. En su mitad están el arpa y la celesta.
func _storm() -> void:
	_claws(52.1, 1.5, "420,196 450,172 490,160 540,160", 4, 34)
	_wash(53.8, 1.1, DARK, FINE, [0.4, 0.9, 0.8, 0.3], 7, "110,510 176,402 244,310 322,234 410,180")
	_coal(55.1, 0.8, DARK, FINE, [0.3, 0.8, 0.4], 5, "436,330 456,400 500,452 562,492")

	_claws(56.1, 1.5, "540,160 584,168 622,196 650,244", 4, 40)
	_wash(57.8, 1.1, DARK, FINE, [0.4, 0.9, 0.8, 0.3], 7, "210,440 256,360 312,286 384,222 456,184")
	_coal(59.1, 0.8, DARK, FINE, [0.4, 0.9, 0.5], 5, "640,590 760,602 880,590 990,560")

	_line(60.1, 1.4, DARK, FINE, [0.4, 0.8, 0.7, 0.3], 6, "540,88 598,126 650,176 684,238 694,306")
	_wash(61.8, 1.0, DARK, FINE, [0.5, 0.9, 0.6], 6, "390,540 346,470 324,390 334,306")
	_line(62.95, 0.9, DARK, FINE, [0.3, 0.6, 0.3], 8, "1148,504 1060,544 960,574 840,592")

	_coal(64.05, 0.8, DARK, NORMAL, [0.3, 0.5, 0.3], 6, "4,620 90,592 170,552 222,510")
	_drops(65.05, 0.85, BLUE, NORMAL, [0.10, 0.25, 0.12], "452,26 536,22 616,44 682,96")
	_foam(66.05, 0.9, [0.20, 0.39, 0.26], "420,74 480,78 538,104 586,150")
	_claws(67.05, 0.95, "650,244 664,280 666,318", 2, 38)

	_foam(68.1, 0.8, [0.23, 0.39, 0.23], "596,150 634,184 662,230 678,284")
	_claws(69.0, 0.95, "662,196 684,240 694,292", 3, 34)
	_foam(70.05, 0.8, [0.20, 0.36, 0.20], "416,206 450,176 500,164 556,172")
	_wash(70.95, 0.95, BLUE, FINE, [0.5, 1.0, 0.5], 6, "330,84 412,70 490,86 548,130")

	_drops(72.05, 0.8, BLUE, NORMAL, [0.10, 0.23, 0.10], "650,56 714,112 752,186")
	_line(72.95, 1.0, DARK, FINE, [0.3, 0.6, 0.3], 8, "420,336 428,276 456,226 504,190")
	_coal(74.0, 0.85, DARK, NORMAL, [0.3, 0.55, 0.3], 6, "280,500 350,560 440,602 560,622")
	_drops(74.95, 0.8, BLUE, NORMAL, [0.10, 0.20, 0.07], "700,214 738,264 746,324")

	_foam(76.05, 0.8, [0.20, 0.36, 0.20], "600,196 634,234 652,284 646,334")
	_claws(76.95, 1.0, "586,122 626,152 662,196", 3, 32)
	_foam(78.05, 0.8, [0.16, 0.29, 0.16], "520,196 566,204 600,236 616,280")
	_wash(78.95, 0.9, DARK, FINE, [0.5, 0.8, 0.4], 5, "120,604 180,556 230,524 290,566 360,606")

	_foam(80.05, 0.8, [0.13, 0.26, 0.13], "660,330 668,366 654,398")
	_line(80.95, 1.0, DARK, FINE, [0.3, 0.6, 0.3], 6, "560,606 680,620 820,616 960,596 1080,556")
	_coal(82.1, 1.1, DARK, NORMAL, [0.3, 0.5, 0.25], 5, "300,642 520,640 760,644 1000,636 1146,614")

	_drops(84.05, 0.9, BLUE, NORMAL, [0.05, 0.12, 0.04], "700,146 748,210 768,286")
	_line(85.1, 1.0, DARK, FINE, [0.2, 0.4, 0.15], 4, "900,452 960,446 1020,450 1080,444 1140,448")
	_wash(86.3, 1.3, PALE, FINE, [0.4, 0.7, 0.3], 4, "690,462 820,458 960,462 1110,456")


# --- El trazo de cada uno --------------------------------------------------------------------


func _line(at: float, beats: float, color: int, nib: Brushes.Nib, pressures: Array, sway: float, points: String) -> void:
	_music(Brushes.PENCIL, at, beats, color, nib, pressures, sway, _read(points))


func _wash(at: float, beats: float, color: int, nib: Brushes.Nib, pressures: Array, sway: float, points: String) -> void:
	_music(Brushes.WATERCOLOR, at, beats, color, nib, pressures, sway, _read(points))


func _coal(at: float, beats: float, color: int, nib: Brushes.Nib, pressures: Array, sway: float, points: String) -> void:
	_music(Brushes.CHARCOAL, at, beats, color, nib, pressures, sway, _read(points))


func _drops(at: float, beats: float, color: int, nib: Brushes.Nib, pressures: Array, points: String) -> void:
	_music(Brushes.DROPS, at, beats, color, nib, pressures, 0.0, _read(points))


func _foam(at: float, beats: float, pressures: Array, points: String) -> void:
	_music(Brushes.DROPS, at, beats, FOAM, NORMAL, pressures, 0.0, _read(points))


## Una fila de garras: del borde salen dedos sueltos, cada uno de un trazo, que caen y se encorvan hacia dentro. Ni miden lo
## mismo ni están a la misma distancia, para que no parezcan hechos a máquina.
func _claws(at: float, beats: float, edge: String, count: int, size: float) -> void:
	var curve := ScorePainter._curve(_read(edge))
	var length := curve.get_baked_length()
	for i in count:
		var place := length * (i + 0.5 + UNEVEN[(i + 1) % UNEVEN.size()]) / count
		var from := curve.sample_baked(place, true)
		var ahead := (curve.sample_baked(place + 4.0, true) - curve.sample_baked(place - 4.0, true)).normalized()
		var reach := size * (0.95 + UNEVEN[i % UNEVEN.size()])
		var down := (Vector2(-0.15, 0.8) - 0.5 * ahead.orthogonal()).normalized() * reach # Hacia dentro, y cayendo
		var out := ahead * reach
		_music(Brushes.PENCIL, at + beats * i / count, 0.72 * beats / count, DARK, FINE, [0.75, 0.85, 0.55, 0.2], 1.0, PackedVector2Array([
				from, from + 0.30 * out + 0.28 * down, from + 0.36 * out + 0.68 * down, from + 0.12 * out + 1.02 * down, from - 0.16 * out + 1.05 * down]))


## Los remeros, encorvados uno detrás de otro: un toque de Grafito cada uno.
func _rowers(at: float, beats: float, deck: String, count: int) -> void:
	var curve := ScorePainter._curve(_read(deck))
	for i in count:
		var seat := curve.sample_baked(curve.get_baked_length() * (i + 0.5 + 0.6 * UNEVEN[i % UNEVEN.size()]) / count, true)
		var tall := 10.0 + 8.0 * UNEVEN[(i + 2) % UNEVEN.size()]
		var guide := _add(at + beats * i / count, 0.6 * beats / count, 3, [0.5, 0.8, 0.9], PackedVector2Array([
				seat, seat + Vector2(1.0, -0.6 * tall), seat + Vector2(5.0, -tall)]))
		guide.tool = LandShape.Tool.GRAPHITE


func _music(brush: int, at: float, beats: float, color: int, nib: Brushes.Nib, pressures: Array, sway: float, points: PackedVector2Array) -> void:
	var guide := _add(at, beats, color, pressures, points)
	guide.brush = brush
	guide.nib = nib
	guide.sway = sway


func _land(at: float, beats: float, tool: LandShape.Tool, color: int, pressures: Array, points: String) -> void:
	_add(at, beats, color, pressures, _read(points)).tool = tool


func _add(at: float, beats: float, color: int, pressures: Array, points: PackedVector2Array) -> Guide:
	var guide := Guide.new()
	guide.at = at
	guide.beats = beats
	guide.color = color
	guide.pressures = PackedFloat32Array(pressures)
	guide.points = points
	guides.append(guide)
	return guide


static func _read(text: String) -> PackedVector2Array:
	var points := PackedVector2Array()
	for pair in text.split(" "):
		points.append(Vector2(pair.get_slice(",", 0).to_float(), pair.get_slice(",", 1).to_float()))
	return points
