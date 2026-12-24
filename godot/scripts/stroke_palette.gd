extends RefCounted
## La caja de acuarelas de cada bioma: 15 pigmentos, en cinco familias de color (columnas) y tres filas, tierras,
## cuerpo y luces. La fila decide qué notas prefiere el trazo (Tone, en gesture.h); la familia es solo color.
## Aquí se escriben los cinco colores base de cada escena, del más oscuro al más claro; box() saca de ellos los
## otros diez. Cada escena tiene dos juegos: luz, para los fondos de noche, y tinta, para los de papel.

const COLUMNS := 5
const COUNT := 15
enum { EARTHS, BODY, LIGHTS }

# La fila que ocupa cada color base en su columna.
const BASE_ROW: Array[int] = [EARTHS, BODY, BODY, BODY, LIGHTS]
# Luminosidad (OKHSL) a la que tienden las tres filas, y lo mínimo que separa a dos seguidas de una columna.
const ROW_LIGHTNESS: Array[float] = [0.42, 0.66, 0.82]
const INK_ROW_LIGHTNESS: Array[float] = [0.31, 0.54, 0.76]
const ROW_STEP: Array[float] = [0.13, 0.13, 0.08]
const MIN_SATURATION: Array[float] = [0.70, 0.70, 0.95] # De un blanco casi puro también sale una tierra con color
const HUE_GAP := 0.055 # Dos familias de tono parecido se separan en las filas que no son la de su color base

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


static func row_of(pigment: int) -> int:
	@warning_ignore("integer_division")
	return pigment / COLUMNS


## Los 15 pigmentos a partir de los cinco base, que quedan intactos en su sitio.
static func box(base: PackedColorArray, ink := false) -> PackedColorArray:
	var levels := INK_ROW_LIGHTNESS if ink else ROW_LIGHTNESS
	var pigments := PackedColorArray()
	pigments.resize(COUNT)
	var hues: Array[float] = []
	for column in COLUMNS:
		var color := base[column]
		var home := BASE_ROW[column]
		hues.append(_free_hue(color.ok_hsl_h, hues))
		for row in 3:
			var lightness := color.ok_hsl_l + ROW_STEP[row] * (row - home)
			lightness = maxf(lightness, levels[row]) if row > home else minf(lightness, levels[row])
			pigments[row * COLUMNS + column] = color if row == home else Color.from_ok_hsl(hues[column],
					maxf(color.ok_hsl_s, MIN_SATURATION[row]), minf(lightness, 0.94))
	return pigments


## El tono más cercano a `hue` que no se confunde con los ya usados.
static func _free_hue(hue: float, used: Array[float]) -> float:
	for step in 24:
		@warning_ignore("integer_division")
		var near := fposmod(hue + 0.5 * HUE_GAP * ((step + 1) / 2) * (1 if step % 2 else -1), 1.0)
		if used.all(func(other: float) -> bool: return absf(angle_difference(TAU * near, TAU * other)) >= 0.99 * TAU * HUE_GAP):
			return near
	return hue


static func generated(hue: float, ink := false) -> PackedColorArray:
	var base := PackedColorArray()
	for column in COLUMNS:
		base.append(Color.from_ok_hsl(fposmod(hue + HUE_STEPS[column], 1.0),
				INK_SATURATION[column] if ink else SATURATION[column],
				INK_LIGHTNESS[column] if ink else LIGHTNESS[column]))
	return base


## Halo difuso alrededor del trazo: su color, teñido del vecino de fila y más oscuro.
static func edge(palette: PackedColorArray, pigment: int) -> Color:
	var row := row_of(pigment) * COLUMNS
	var neighbour := palette[row + posmod(pigment - row - 1, COLUMNS)]
	return palette[pigment].lerp(neighbour, 0.6) * Color(0.7, 0.7, 0.7)
