extends RefCounted
## Un color por instrumento y por escena, en el mismo orden que role_layers.h. El cello es
## siempre el tono más oscuro y la celesta el más claro, sea cual sea la escena. Cada escena tiene dos
## juegos: luz, para los fondos de noche, y tinta, los mismos papeles en pigmento para los de papel.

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

## Las tintas, en el mismo orden que OWN.
const OWN_INK: Array[PackedColorArray] = [
	[Color("7d1846"), Color("d64033"), Color("a14312"), Color("e7931c"), Color("e3bb4a")],
	[Color("463a78"), Color("c2577a"), Color("7a3b2e"), Color("de6d2c"), Color("eab02f")],
	[Color("2b4c70"), Color("7f78bd"), Color("1f8a8c"), Color("5a9a5e"), Color("e2a640")],
	[Color("1f3aa3"), Color("2389cc"), Color("0e938a"), Color("d9506a"), Color("8fbb42")],
	[Color("4a20a8"), Color("3066cf"), Color("b32fc0"), Color("d99a1e"), Color("6f9bd8")],
]
const CLASSICAL_INK: PackedColorArray = [Color("1d4d3c"), Color("7da33f"), Color("2f3f6b"), Color("d0603f"), Color("e3a32c")]
const JAZZ_INK: PackedColorArray = [Color("2f2585"), Color("96387f"), Color("4a58c4"), Color("dc8a1a"), Color("deb350")]
const POP_INK: PackedColorArray = [Color("a3125f"), Color("f0619f"), Color("1a86c4"), Color("f28a1e"), Color("f2bf1d")]

# Las de un género sin criatura: tonos vecinos del suyo, cada vez más claros.
const HUE_STEPS: Array[float] = [-0.28, -0.12, 0.03, 0.20, 0.27]
const SATURATION: Array[float] = [0.90, 0.95, 0.95, 0.95, 0.60]
const LIGHTNESS: Array[float] = [0.44, 0.58, 0.68, 0.78, 0.96]
const INK_SATURATION: Array[float] = [0.80, 0.70, 0.85, 0.85, 0.85]
const INK_LIGHTNESS: Array[float] = [0.30, 0.55, 0.46, 0.60, 0.72]


static func generated(hue: float, ink := false) -> PackedColorArray:
	var palette := PackedColorArray()
	for role in NAMES.size():
		palette.append(Color.from_ok_hsl(fposmod(hue + HUE_STEPS[role], 1.0),
				INK_SATURATION[role] if ink else SATURATION[role],
				INK_LIGHTNESS[role] if ink else LIGHTNESS[role]))
	return palette


## Halo difuso alrededor del trazo: su color, teñido del vecino y más oscuro.
static func edge(palette: PackedColorArray, role: int) -> Color:
	var neighbour := palette[posmod(role - 1, palette.size())]
	return palette[role].lerp(neighbour, 0.6) * Color(0.7, 0.7, 0.7)
