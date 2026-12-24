extends RefCounted
## Un color por instrumento y por escena, en el mismo orden que role_layers.h. El cello es
## siempre el tono más oscuro y la celesta el más claro, sea cual sea la escena.

const NAMES: Array[String] = ["Cello", "Viola", "Arpa", "Clarinete", "Celesta"]

## Las de las escenas propias, en el orden de own_scenes.h.
const OWN: Array[PackedColorArray] = [
	[Color("c2256e"), Color("ff4433"), Color("ff8a1f"), Color("ffcb3d"), Color("fff0d0")], # Brasas
	[Color("5a55ff"), Color("b065ff"), Color("ff66a6"), Color("ff9d66"), Color("ffe58c")], # Alba
	[Color("3f78bd"), Color("8e86e6"), Color("4cc3bd"), Color("96dca0"), Color("e6f4fa")], # Bruma
	[Color("2a4dff"), Color("12a6ff"), Color("12e2c2"), Color("ff7a8c"), Color("dcffc8")], # Marea
	[Color("7436ff"), Color("3d80ff"), Color("ea4cff"), Color("ffd257"), Color("d6e8ff")], # Constelación
]

## Las de los biomas cuya criatura no viene de una escena propia.
const CLASSICAL: PackedColorArray = [Color("0f8a62"), Color("58bf4c"), Color("d9b13a"), Color("ffa98a"), Color("fbf6df")]
const JAZZ: PackedColorArray = [Color("4b39d6"), Color("b0389a"), Color("7d8cff"), Color("ffb02e"), Color("ffe9bd")]
const POP: PackedColorArray = [Color("e0148c"), Color("ff70b8"), Color("2ecbff"), Color("ffdf4a"), Color("fff2fa")]

# Las de un género sin criatura: tonos vecinos del suyo, cada vez más claros.
const HUE_STEPS: Array[float] = [-0.28, -0.12, 0.03, 0.20, 0.27]
const SATURATION: Array[float] = [0.90, 0.95, 0.95, 0.95, 0.60]
const LIGHTNESS: Array[float] = [0.44, 0.58, 0.68, 0.78, 0.96]


static func generated(hue: float) -> PackedColorArray:
	var palette := PackedColorArray()
	for role in NAMES.size():
		palette.append(Color.from_ok_hsl(fposmod(hue + HUE_STEPS[role], 1.0), SATURATION[role],
				LIGHTNESS[role]))
	return palette


## Halo difuso alrededor del trazo: su color, teñido del vecino y más oscuro.
static func edge(palette: PackedColorArray, role: int) -> Color:
	var neighbour := palette[posmod(role - 1, palette.size())]
	return palette[role].lerp(neighbour, 0.6) * Color(0.7, 0.7, 0.7)
