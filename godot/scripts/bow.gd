extends RefCounted
## Un trazo de arco: el lápiz frota la cuerda y el gesto vuelve en su beat (bow.h, en dsp_core). Aquí está su gesto, que se
## mide una sola vez, mientras se dibuja, y va igual en el trazo, en la cinta y en el archivo:
##   section, beat  dónde se apoyó el lápiz
##   points         cinco números por punto: beat desde el principio, altura, presión, paneo y sitio, en puntos de la cinta

const NUMBERS := 5
const PLACE := 4
const SPANS := 32 # En los que se reparte su duración para callar lo borrado: un bit cada uno
const SAMPLE_TIME := 1.0 / 30.0 # s entre dos puntos. Como kPointsPerSecond, en bow_take.h
const QUIET_TIME := 0.25 # s: un toque más largo cuenta, aunque el lápiz no se mueva


## El que se está dibujando. Las muestras del lápiz entran cuando llegan; quien lo lleva da los pasos.
class Hand:
	var pos := Vector2.ZERO ## Lo último que se sabe del lápiz, en unidades de la obra
	var pressure := 0.0
	var seconds := 0.0 ## Desde que se apoyó
	var _still := 0.0 # Desde la última muestra
	var _from := {} # Dónde se apoyó: lo que da get_section_place()
	var _take: RefCounted = ClassDB.instantiate(&"BowTake")
	var _place := 0.0

	func _init(from: Dictionary, bpm: float, at: Vector2, pressed: float, height: float, pan: float) -> void:
		_from = from
		pos = at
		pressure = pressed
		_take.begin(bpm, 0.0, height, pressed, pan, 0.0)

	func move(at: Vector2, pressed: float, height: float, pan: float, place: float) -> void:
		pos = at
		pressure = pressed
		_still = 0.0
		_place = maxf(_place, place)
		_take.add(seconds, height, pressed, pan, _place)

	## Un paso. True si el lápiz lleva tanto quieto que toca volver a apuntar dónde está.
	func wait(delta: float) -> bool:
		seconds += delta
		_still += delta
		return _still >= SAMPLE_TIME

	## El gesto entero. Uno que empieza y acaba en el mismo paso dura lo menos que se puede medir.
	func finish(height: float, pan: float) -> Dictionary:
		_take.add(maxf(seconds, SAMPLE_TIME), height, pressure, pan, _place)
		return {section = _from.section, beat = _from.beat, points = _take.finish()}


## Qué tramos de su duración siguen sonando, uno por bit: calla los instantes en los que el lápiz pasó por lo borrado
## (MusicalStroke.gone). Mientras quede un punto, queda un tramo.
static func mask(bow: Dictionary, gone: PackedByteArray) -> int:
	var points: PackedFloat32Array = bow.points
	@warning_ignore("integer_division")
	var end := points.size() / NUMBERS - 1
	var beats := points[NUMBERS * end]
	var last := gone.size() - 1
	var bits := 0
	var from := 0.0
	var k := 1
	for span in SPANS:
		var beat := beats * (span + 1) / SPANS
		while k < end and points[NUMBERS * k] < beat:
			k += 1
		var before := points[NUMBERS * (k - 1)]
		var to := lerpf(points[NUMBERS * (k - 1) + PLACE], points[NUMBERS * k + PLACE], clampf((beat - before) / (points[NUMBERS * k] - before), 0.0, 1.0))
		to = float(last) if span == SPANS - 1 else minf(to, last)
		var first := ceili(from)
		var final := floori(to)
		if first > final: # Casi no se ha movido: cuenta el punto más próximo
			first = roundi(0.5 * (from + to))
			final = first
		for i in range(first, final + 1):
			if not gone[i]:
				bits |= 1 << span
				break
		from = to
	return bits


## El mismo gesto repartido por igual en una cinta de `last` + 1 puntos: el lápiz no se movió, y la mancha que deja es suya entera.
static func spread_over(bow: Dictionary, last: int) -> Dictionary:
	var points: PackedFloat32Array = bow.points.duplicate()
	var beats := points[points.size() - NUMBERS]
	for i in range(0, points.size(), NUMBERS):
		points[i + PLACE] = last * points[i] / beats
	return {section = bow.section, beat = bow.beat, points = points}
