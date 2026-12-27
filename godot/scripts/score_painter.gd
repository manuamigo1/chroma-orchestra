extends RefCounted
## Pinta una pieza escrita: convierte sus notas y unas curvas guía en gestos de un solo lápiz. No sabe qué cuadro es: eso son
## las guías (great_wave.gd). Cada trazo resume las notas que su instrumento toca en ese compás: la altura ondula la guía y la
## velocidad da la presión. No hay nada al azar: con las mismas notas y las mismas guías salen los mismos gestos.
##
## Los gestos se dan a una obra (Painting) con las mismas órdenes que usa la mano, así que su cinta es una como otra cualquiera.

const Painting := preload("res://scripts/painting.gd")
const Brushes := preload("res://scripts/brushes.gd")

const BAR := 4.0 # Beats
const RATE := 48 # Muestras del lápiz por beat
const ROUND := 0.12 # De la guía: lo que tarda en pasar de la altura de una nota a la de la siguiente
const SOFTEST := 0.72 # Parte de la presión de la guía con la nota más floja del instrumento; con la más fuerte, entera
const EDGE := 0.12 # De la guía, en cada punta: ahí no ondula, para que dos trazos seguidos se encuentren

## Una curva guía, sin música todavía.
class Guide:
	var at := 0.0 ## Beat del reloj en que se apoya el lápiz
	var beats := 1.0 ## Lo que tarda
	var brush := -1 ## Con qué: uno de Brushes o, si es -1, `tool`, del paisaje
	var tool := -1
	var color := 0 ## Pigmento de la caja de la música o de la del paisaje
	var nib := Brushes.Nib.NORMAL
	var points := PackedVector2Array() ## La curva pasa por todos
	var pressures := PackedFloat32Array() ## Repartidas por igual a lo largo
	var sway := 0.0 ## px que se aparta de la guía con la nota más aguda o la más grave

class Gesture:
	var guide: Guide
	var from := 0.0 ## Beats
	var to := 0.0
	var times := PackedFloat64Array()
	var points := PackedVector2Array()
	var pressures := PackedFloat32Array()
	var grain := 0.0

var gestures: Array[Gesture] = [] ## Por orden
var levels := [] ## Cambios en Equilibrio, [beat, papel, nivel], por orden y entre dos gestos

var _notes := {} # Papel -> sus notas, en orden
var _next := 0 # El primero que no ha terminado
var _sample := 0 # Y su próxima muestra


## `notes`, las de AudioBridge.get_scene_notes().
func _init(notes: Array, guides: Array[Guide], canvas: Vector2) -> void:
	for note: Dictionary in notes:
		_notes.get_or_add(note.role, []).append(note)
	for guide in guides:
		gestures.append(_gesture(guide, canvas))
		gestures[-1].grain = fposmod(gestures.size() * 0.618034, 1.0)


## Pinta en la obra lo que toca hasta `beat`. Va antes de cada paso (Painting.advance). Devuelve si ya no queda nada.
func paint_to(painting: Painting, beat: float) -> bool:
	while not levels.is_empty() and levels[0][0] <= beat and not painting.is_drawing():
		var change: Array = levels.pop_front()
		set_level(painting, change[1], change[2])
	while _next < gestures.size():
		var gesture := gestures[_next]
		while _sample < gesture.times.size() and gesture.times[_sample] <= beat + 1.0e-6:
			if _sample == 0:
				_begin(painting, gesture)
			else:
				painting.extend_to(gesture.points[_sample], gesture.pressures[_sample])
			_sample += 1
		if _sample < gesture.times.size():
			return false
		painting.finish_drawing()
		_next += 1
		_sample = 0
	return true


## Como mover la mancha en Equilibrio, y queda en la cinta.
static func set_level(painting: Painting, role: int, level: float) -> void:
	painting.tape.set_level(role, level)
	painting.audio.set_instrument_level(role, level)
	painting.levels[role] = level


func _begin(painting: Painting, gesture: Gesture) -> void:
	var guide := gesture.guide
	if guide.brush < 0:
		painting.begin_shape(guide.tool, guide.color, guide.nib, 1, gesture.points[0], gesture.pressures[0], gesture.grain)
	elif painting.begin_stroke(guide.brush, guide.color, guide.nib, 1, gesture.points[0], gesture.pressures[0], gesture.grain):
		painting.sound_drawing()


func _gesture(guide: Guide, canvas: Vector2) -> Gesture:
	var gesture := Gesture.new()
	gesture.guide = guide
	gesture.from = guide.at
	gesture.to = guide.at + guide.beats
	var curve := _curve(guide.points)
	var length := curve.get_baked_length()
	var role := Brushes.role_of(guide.brush, guide.color) if guide.brush >= 0 else -1
	var heard := _heard(role, guide)
	var count := maxi(ceili(guide.beats * RATE), 8)
	for i in count + 1:
		var u := float(i) / count
		var t := lerpf(u, smoothstep(0.0, 1.0, u), 0.6) # La mano arranca y frena
		var place := curve.sample_baked(t * length, true)
		var ahead := curve.sample_baked(minf(t * length + 2.0, length), true) - curve.sample_baked(maxf(t * length - 2.0, 0.0), true)
		var side := ahead.normalized().orthogonal() # Hacia arriba en un trazo que va a la derecha
		var pressure := _along(guide.pressures, t)
		if not heard.is_empty():
			var free := smoothstep(0.0, EDGE, t) * smoothstep(1.0, 1.0 - EDGE, t)
			place += side * guide.sway * free * _level(heard, t, 1)
			pressure *= lerpf(SOFTEST, 1.0, _level(heard, t, 2))
		gesture.times.append(lerpf(gesture.from, gesture.to, u))
		gesture.points.append(place.clamp(Vector2.ONE, canvas - Vector2.ONE))
		gesture.pressures.append(clampf(pressure, 0.02, 0.99))
	return gesture


## Lo que el papel toca en los compases del trazo: [dónde empieza en el trazo, altura en [-1, 1], fuerza en [0, 1]]. La altura y
## la fuerza, dentro de lo que hace el instrumento en toda la pieza. Vacío si no tiene partitura o calla.
func _heard(role: int, guide: Guide) -> Array:
	if not _notes.has(role):
		return []
	var all: Array = _notes[role]
	var low: Dictionary = all[0].duplicate()
	var high: Dictionary = low.duplicate()
	for note: Dictionary in all:
		for part: String in ["midi", "velocity"]:
			low[part] = mini(low[part], note[part])
			high[part] = maxi(high[part], note[part])
	var from := BAR * floorf(guide.at / BAR)
	var to := maxf(from + BAR, guide.at + guide.beats)
	var heard := []
	for note: Dictionary in all:
		if note.beat + note.beats <= from or note.beat >= to:
			continue
		var place := maxf(note.beat - from, 0.0) / (to - from)
		if not heard.is_empty() and is_equal_approx(heard[-1][0], place): # Un acorde: manda la de arriba
			heard.pop_back()
		heard.append([place, 2.0 * inverse_lerp(low.midi, maxf(high.midi, low.midi + 1), note.midi) - 1.0,
				inverse_lerp(low.velocity, maxf(high.velocity, low.velocity + 1), note.velocity)])
	return heard


## La nota que toca en ese punto, sin escalones.
static func _level(heard: Array, t: float, part: int) -> float:
	var level: float = heard[0][part]
	for i in range(1, heard.size()):
		level = lerpf(level, heard[i][part], smoothstep(-0.5 * ROUND, 0.5 * ROUND, t - heard[i][0]))
	return level


static func _along(values: PackedFloat32Array, t: float) -> float:
	var at := t * (values.size() - 1)
	var i := mini(int(at), values.size() - 2)
	return values[0] if values.size() == 1 else lerpf(values[i], values[i + 1], smoothstep(0.0, 1.0, at - i))


## Catmull-Rom por todos los puntos.
static func _curve(points: PackedVector2Array) -> Curve2D:
	var curve := Curve2D.new()
	curve.bake_interval = 2.0
	for i in points.size():
		var before := points[maxi(i - 1, 0)]
		var after := points[mini(i + 1, points.size() - 1)]
		var pull := (after - before) / 6.0
		curve.add_point(points[i], -pull, pull)
	return curve
