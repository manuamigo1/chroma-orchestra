extends RefCounted
## Un trazo de arco: el lápiz frota la cuerda y el gesto vuelve cada 1, 2 o 4 compases (bow.h, en dsp_core). Aquí está su gesto, que se
## mide una sola vez, mientras se dibuja, y va igual en el trazo, en la cinta y en el archivo:
##   section, beat  dónde se apoyó el lápiz: beats desde que esa sección empezó por primera vez
##   points         cinco números por punto: beat desde el principio, altura, presión, paneo y sitio, en puntos de la cinta
##
## Unas gotas sueltas (pluck.h) son lo mismo, pero el lápiz pulsa las cuerdas que toca y cruza. Llevan además las que pintó:
##   drops          tres números por gota: el beat en el que el lápiz pasó por su cuerda, su sitio y su fuerza, en [0, 1]
## Qué cuerdas son, cuándo y con qué fuerza lo dice siempre el motor (AudioBridge.list_plucks), nunca se calcula aquí.

const NUMBERS := 5
const PLACE := 4
const DROP := 3 # Números por gota
const SPANS := 32 # En los que se reparte su duración para callar lo borrado: un bit cada uno
const SAMPLE_TIME := 1.0 / 30.0 # s entre dos puntos. Como kPointsPerSecond, en bow_take.h
const QUIET_TIME := 0.25 # s: un toque más largo cuenta, aunque el lápiz no se mueva
const PLUCK_CYCLE := 16.0 # Beats: el menor ciclo de un gesto de gotas sueltas. Como kPluckCycle, en bow.h
const OVERRUN := 0.25 # Beats que puede pasarse de su ciclo sin ir al siguiente. Como kBowOverrun, en bow.h
const AT_ONCE: Dictionary[int, int] = {0: 6, 1: 4, 3: 2} # Los que suenan a la vez, por papel: cello, viola y clarinete. Como bows_at_once(), en bow.h
# La vuelta, cuando suena solo: beats que hace de los cuatro sitios del lápiz que conoce el shader. El último es lo que tarda en
# apagarse. Igual que en ribbon.gdshaderinc.
const LIGHT_AGES: Array[float] = [0.0, 0.12, 0.4, 1.0]
const SILK_AGES: Array[float] = [0.0, 0.3, 0.9, 2.0] # De noche, la onda de la viola: más lenta que el hilo del cello
const INK_AGES: Array[float] = [0.0, 0.35, 1.1, 2.6]
const BREATH_AGES: Array[float] = [0.0, 0.2, 0.7, 1.8] # El vaho del clarinete: de noche
const BREATH_INK_AGES: Array[float] = [0.0, 0.25, 0.8, 2.2] # y en papel


## El que se está dibujando. Las muestras del lápiz entran cuando llegan; quien lo lleva da los pasos.
class Hand:
	var pos := Vector2.ZERO ## Lo último que se sabe del lápiz, en unidades de la obra
	var pressure := 0.0
	var seconds := 0.0 ## Desde que se apoyó
	var _still := 0.0 # Desde la última muestra
	var _from := {} # Dónde se apoyó: lo que da get_section_place()
	var _take: RefCounted = ClassDB.instantiate(&"BowTake")
	var _place := 0.0

	## `strike`, solo en las gotas sueltas: los segundos que se espera a la fuerza del toque (get_pluck_feel).
	func _init(from: Dictionary, bpm: float, at: Vector2, pressed: float, height: float, pan: float, strike := 0.0) -> void:
		_from = from
		pos = at
		pressure = pressed
		_take.begin(bpm, 0.0, height, pressed, pan, 0.0, strike)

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

	## El gesto hasta ahora, como si el lápiz se levantara ya.
	func so_far() -> Dictionary:
		return {section = _from.section, beat = _from.beat, points = _take.peek()}

	## El gesto entero. Uno que empieza y acaba en el mismo paso dura lo menos que se puede medir.
	func finish(height: float, pan: float) -> Dictionary:
		_take.add(maxf(seconds, SAMPLE_TIME), height, pressure, pan, _place)
		return {section = _from.section, beat = _from.beat, points = _take.finish()}


## Qué tramos de su duración siguen sonando, uno por bit: calla los instantes en los que el lápiz pasó por lo borrado
## (MusicalStroke.gone). Mientras quede un punto, queda un tramo. Donde hay gotas mandan ellas: suena la que se ve.
static func mask(bow: Dictionary, gone: PackedByteArray) -> int:
	var bits := _open_spans(bow, gone)
	var drops: PackedFloat32Array = bow.get("drops", PackedFloat32Array())
	var held := 0
	var kept := 0
	for i in range(0, drops.size(), DROP):
		var bit := 1 << _span_at(bow, drops[i])
		held |= bit
		if not gone[drop_point(drops[i + 1], gone.size())]:
			kept |= bit
	return bits & ~held | kept


static func _span_at(bow: Dictionary, beat: float) -> int:
	return clampi(int(SPANS * beat / length(bow)), 0, SPANS - 1)


## El punto de la cinta en el que está una gota: mientras quede, se ve y suena.
static func drop_point(place: float, count: int) -> int:
	return clampi(roundi(place), 0, count - 1)


## Las gotas que pinta un gesto, con las notas que ha dado el motor (AudioBridge.list_plucks: cuándo suena, sitio, fuerza y nota).
static func drops_of(bow: Dictionary, notes: PackedFloat32Array) -> PackedFloat32Array:
	var drops := PackedFloat32Array()
	for i in range(0, notes.size(), 4):
		drops.append_array(PackedFloat32Array([_beat_at(bow, notes[i + 1]), notes[i + 1], notes[i + 2]]))
	return drops


## Cuándo llegó el lápiz a ese sitio. La nota puede sonar algo después: en un barrido salen en abanico.
static func _beat_at(bow: Dictionary, place: float) -> float:
	var points: PackedFloat32Array = bow.points
	for i in range(0, points.size(), NUMBERS):
		if points[i + PLACE] >= place:
			if i == 0:
				return 0.0
			var before := i - NUMBERS
			return lerpf(points[before], points[i], (place - points[before + PLACE]) / (points[i + PLACE] - points[before + PLACE]))
	return length(bow)


static func _open_spans(bow: Dictionary, gone: PackedByteArray) -> int:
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
	var whole := {section = bow.section, beat = bow.beat, points = points}
	if bow.has("drops"): # Una sola, en medio; si hay más, de punta a punta
		var drops: PackedFloat32Array = bow.drops.duplicate()
		@warning_ignore("integer_division")
		var count := drops.size() / DROP
		for i in count:
			drops[DROP * i + 1] = 0.5 * last if count == 1 else float(last * i) / (count - 1)
		whole.drops = drops
	return whole


## Cada cuántos beats vuelve: el menor de 1, 2, 4, 8… compases en el que cabe. Unas gotas sueltas (`plucked`), 4 como poco, y no pueden
## pasarse.
static func cycle(bow: Dictionary, plucked := false) -> float:
	var beats := PLUCK_CYCLE if plucked else 4.0
	while length(bow) >= beats if plucked else length(bow) > beats + OVERRUN:
		beats *= 2.0
	return beats


## Beats que hace que empezó cada una de sus vueltas, de la más reciente a la más antigua, sin pasar de `back`. `piece` es el
## sitio en la pieza, tal como lo da get_section_place(). Es la cuenta de BowCycle, en bow.h: si cambia una, cambian las dos.
static func since_start(bow: Dictionary, piece: PackedFloat64Array, back: float, plucked := false) -> PackedFloat64Array:
	var list := PackedFloat64Array()
	if piece.is_empty():
		return list
	var turn := cycle(bow, plucked)
	var block := piece[1] * ceilf(turn / piece[1] - 1e-9) # Lo que tarda la rejilla en volver a empezar
	var phase := fmod(fmod(piece[2 + bow.section] + bow.beat, block), turn)
	if turn - phase < 1e-6:
		phase = 0.0
	var passes := maxi(1, ceili((block - phase) / turn - 1e-9)) # En cada bloque
	var home := block * floorf(piece[0] / block)
	var i := mini(floori((piece[0] - home - phase) / turn), passes - 1)
	while true:
		if i < 0:
			home -= block
			i = passes - 1
		var since := piece[0] - home - phase - i * turn
		if home < 0.0 or since > back:
			return list
		list.append(since)
		i -= 1
	return list


## Lo que dura, en beats.
static func length(bow: Dictionary) -> float:
	return bow.points[bow.points.size() - NUMBERS]


## Dónde estaba el lápiz a los `beat` beats de empezar, en puntos de la cinta, y cuánto apretaba.
static func pen_at(bow: Dictionary, beat: float) -> Vector2:
	var points: PackedFloat32Array = bow.points
	var low := 0
	@warning_ignore("integer_division")
	var high := points.size() / NUMBERS - 1
	while high - low > 1:
		var middle := (low + high) >> 1
		if points[NUMBERS * middle] <= beat:
			low = middle
		else:
			high = middle
	var from := points[NUMBERS * low]
	var t := clampf((beat - from) / maxf(points[NUMBERS * high] - from, 1e-6), 0.0, 1.0)
	return Vector2(lerpf(points[NUMBERS * low + PLACE], points[NUMBERS * high + PLACE], t), lerpf(points[NUMBERS * low + 2], points[NUMBERS * high + 2], t))


## Un rastro (`path`, dónde estaba el lápiz hace `ages` beats) cuando empezó hace solo `beat`: antes no estaba en ningún sitio, así que
## se prolonga hacia atrás. Así la cuenta de since() (ribbon.gdshaderinc) da al principio de la cinta justo lo que hace.
static func run_up(path: Vector4, beat: float, ages: Array[float]) -> Vector4:
	for k in range(1, ages.size()):
		if ages[k] > beat:
			var part := (beat - ages[k - 1]) / (ages[k] - ages[k - 1])
			path[k] = path[k - 1] - maxf(path[k - 1], 0.02) / part if part > 0.001 else -10000.0
			for j in range(k + 1, ages.size()):
				path[j] = path[j - 1] - 1.0
			break
	return path


## Si ese instante sigue pintado, con la máscara que conoce el motor. Como BowStroke::is_open().
static func is_open(bow: Dictionary, bits: int, beat: float) -> bool:
	return bits >> _span_at(bow, beat) & 1


## Cuáles ha soltado el motor para dejar sitio a otros: con uno más de los que caben (`room`), calla el más antiguo
## hasta su próxima vuelta. `voices`, los de un instrumento: cada una desde qué beat hasta cuál, en el orden en que empiezan. Las de
## `by_hand` las lleva o las llevó el lápiz: ocupan sitio, pero no ceden nunca.
static func let_go(voices: Array[Vector2], room: int, by_hand := PackedInt32Array()) -> PackedInt32Array:
	var dropped := PackedInt32Array()
	var held := PackedInt32Array()
	for i in voices.size():
		for k in range(held.size() - 1, -1, -1):
			if voices[held[k]].y <= voices[i].x:
				held.remove_at(k)
		if held.size() >= room:
			for k in held.size():
				if held[k] not in by_hand:
					dropped.append(held[k])
					held.remove_at(k)
					break
		held.append(i)
	return dropped
