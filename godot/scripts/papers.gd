extends RefCounted
## Los fondos del lienzo. El fondo decide la piel de todo lo demás: en papel, de día, los trazos son
## pigmento sobre una hoja; de noche, luz. Cada bioma propone el suyo y se puede cambiar por cualquier otro.

class Paper:
	var title := ""
	var night := false
	## De día, el shader que lo pinta una sola vez; de noche, el que lo mueve.
	var shader_path := ""
	## La caja del paisaje mudo en este fondo, con el mismo orden que la de la música (stroke_palette.gd): abajo,
	## cinco familias oscuras; en medio, los colores del propio fondo (cielo, colina, hierba, silueta y uno más);
	## arriba, las mismas familias en claro. Suaves de día y apagados de noche, para que la música se vea
	## siempre por encima.
	var land: PackedColorArray
	## Lo único que se mueve en un fondo de día: vaivén en px, velo de luz y nubes.
	var air := Vector3.ZERO
	var veil := Color.WHITE

	func _init(name_: String, night_: bool, shader: String, pigments: PackedColorArray,
			air_ := Vector3.ZERO, veil_ := Color.WHITE) -> void:
		title = name_
		night = night_
		shader_path = shader
		land = pigments # at() le añade las dos filas que faltan
		air = air_
		veil = veil_

enum { MIST, GARDEN, HILLS, CONFETTI, SHEET, REEF, EMBERS, CLUB, STARS, NIGHT, PETALS }

const DAY := "res://shaders/papers/%s.gdshader"
const DARK := "res://shaders/backgrounds/%s.gdshader"

## Carta de color del fondo «Papel»: nombre y color.
const TINTS := [["Blanco roto", "f9f6ef"], ["Marfil", "fbf3de"], ["Mantequilla", "fbecb8"], ["Crema", "f6e3c2"],
		["Pergamino", "ebd7b0"], ["Lino", "e6dccb"], ["Melocotón", "fbd9c0"], ["Rosa talco", "f6d8dc"],
		["Lavanda", "e2daef"], ["Azul cielo", "d5e7f2"], ["Gris niebla", "dfe3e4"], ["Salvia", "d6e1c9"]]

const LAND_HUES: Array[float] = [0.03, 0.20, 0.35, 0.66, 0.84] # OKHSL: rosa, ocre, verde, azul y violeta
# Saturación y luminosidad de los oscuros y de los claros.
const LAND_DAY: Array[Vector2] = [Vector2(0.62, 0.54), Vector2(0.85, 0.83)]
const LAND_NIGHT: Array[Vector2] = [Vector2(0.85, 0.20), Vector2(0.72, 0.46)]

static var _all: Array[Paper] = []


static func at(id: int) -> Paper:
	if _all.is_empty():
		_all = [
			Paper.new("Niebla", false, DAY % "mist", _inks("a9cfe0 8fb4c4 9cc0a4 8c93b4"), Vector3(2.5, 0.60, 0.0), Color(0.80, 0.90, 0.97)),
			Paper.new("Jardín", false, DAY % "garden", _inks("bcd8d6 a9c882 93b565 a99a7c"), Vector3(5.0, 0.30, 0.0), Color(1.0, 0.94, 0.74)),
			Paper.new("Colinas", false, DAY % "hills", _inks("f6c39c b9cb7a a3bd62 c39a86"), Vector3(1.4, 0.20, 1.0), Color(1.0, 0.92, 0.78)),
			Paper.new("Confeti", false, DAY % "confetti", _inks("a8dcef f6b3cc a6d79c b9a5de"), Vector3(6.0, 0.20, 0.0), Color(1.0, 0.88, 0.93)),
			Paper.new("Papel", false, DAY % "sheet", _inks("b0d2e2 b4cc88 9dbd70 a8a0b4")),
			Paper.new("Arrecife", true, DARK % "tide", _inks("0f4a66 0f3f5e 126062 122458")),
			Paper.new("Rescoldo", true, DARK % "embers", _inks("5a2030 4a1a34 5c3a20 2c1024")),
			Paper.new("Club", true, DARK % "jazz", _inks("46264e 33265e 2c4a5a 1c123c")),
			Paper.new("Estrellas", true, DARK % "constellation", _inks("33287a 2a2866 1f4a6c 170f3e")),
			Paper.new("Noche", true, DARK % "night", _inks("2c3f78 27386a 1f5560 161a42")),
			Paper.new("Pétalos", true, DARK % "flower", _inks("3a2f6a 33285e 24505a 1a1440")),
		]
		for paper in _all:
			paper.land = _land_box(paper.land, paper.night)
	return _all[id]


static func count() -> int:
	at(0)
	return _all.size()


## Las dos texturas de ruido que leen todos los shaders (shaders/noise.gdshaderinc).
static func dress_noise(material: ShaderMaterial) -> void:
	material.set_shader_parameter("grid", preload("res://art/grid.png"))
	material.set_shader_parameter("grain", preload("res://art/grain.png"))


## Un color tal como se ve, para los shaders que calculan en sRGB.
static func raw(color: Color) -> Vector3:
	return Vector3(color.r, color.g, color.b)


## Un color del paisaje en la barra y en la caja: de noche, más claro, para que se distinga sobre la hoja oscura.
static func swatch(color: Color, night: float) -> Color:
	return color.lerp(Color.from_ok_hsl(color.ok_hsl_h, color.ok_hsl_s, color.ok_hsl_l + 0.16), night)


static func _land_box(own: PackedColorArray, night: bool) -> PackedColorArray:
	var levels := LAND_NIGHT if night else LAND_DAY
	var rows: Array[PackedColorArray] = [PackedColorArray(), own.duplicate(), PackedColorArray()]
	for hue in LAND_HUES:
		rows[0].append(Color.from_ok_hsl(hue, levels[0].x, levels[0].y))
		rows[2].append(Color.from_ok_hsl(hue, levels[1].x, levels[1].y))
	# El quinto del fondo: la familia que más se aleja de las suyas, con su misma suavidad.
	var far := 0.0
	var free := LAND_HUES[0]
	var soft := Vector2.ZERO
	for color in own:
		soft += Vector2(color.ok_hsl_s, color.ok_hsl_l) / own.size()
	for hue in LAND_HUES:
		var gap := INF
		for color in own:
			gap = minf(gap, absf(angle_difference(TAU * hue, TAU * color.ok_hsl_h)))
		if gap > far:
			far = gap
			free = hue
	rows[1].append(Color.from_ok_hsl(free, soft.x, soft.y))
	return rows[0] + rows[1] + rows[2]


static func _inks(text: String) -> PackedColorArray:
	return PackedColorArray(Array(text.split(" ")).map(func(code: String) -> Color: return Color(code)))
