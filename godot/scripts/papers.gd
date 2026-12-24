extends RefCounted
## Los fondos del lienzo. El fondo decide la piel de todo lo demás: en papel, de día, los trazos son
## pigmento sobre una hoja; de noche, luz. Cada bioma propone el suyo y se puede cambiar por cualquier otro.

class Paper:
	var title := ""
	var night := false
	## De día, el shader que lo pinta una sola vez; de noche, el que lo mueve.
	var shader_path := ""
	## Pigmentos del paisaje mudo en este fondo: cielo, colina, hierba y silueta. Suaves de día y
	## apagados de noche, para que la música se vea siempre por encima.
	var mute: PackedColorArray
	## Lo único que se mueve en un fondo de día: vaivén en px, velo de luz y nubes.
	var air := Vector3.ZERO
	var veil := Color.WHITE

	func _init(name_: String, night_: bool, shader: String, pigments: PackedColorArray,
			air_ := Vector3.ZERO, veil_ := Color.WHITE) -> void:
		title = name_
		night = night_
		shader_path = shader
		mute = pigments
		air = air_
		veil = veil_

enum { MIST, GARDEN, HILLS, CONFETTI, SHEET, REEF, EMBERS, CLUB, STARS, NIGHT, PETALS }

const DAY := "res://shaders/papers/%s.gdshader"
const DARK := "res://shaders/backgrounds/%s.gdshader"

## Carta de color del fondo «Papel»: nombre y color.
const TINTS := [["Blanco roto", "f9f6ef"], ["Marfil", "fbf3de"], ["Mantequilla", "fbecb8"], ["Crema", "f6e3c2"],
		["Pergamino", "ebd7b0"], ["Lino", "e6dccb"], ["Melocotón", "fbd9c0"], ["Rosa talco", "f6d8dc"],
		["Lavanda", "e2daef"], ["Azul cielo", "d5e7f2"], ["Gris niebla", "dfe3e4"], ["Salvia", "d6e1c9"]]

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


static func _inks(text: String) -> PackedColorArray:
	return PackedColorArray(Array(text.split(" ")).map(func(code: String) -> Color: return Color(code)))
