extends RefCounted
## Cómo ha quedado una obra: trazos, capas y paisaje, sin la historia de cómo se hizo. Con ella se abre al momento; repetir
## la cinta (reel.gd) daría lo mismo, pero con muchos trazos, goma y matices tarda decenas de segundos.
##
## Todo se guarda ya medido (el gesto de cada trazo, el ancla de cada capa), así que lo que se abre es lo que se guardó
## aunque una versión posterior midiera de otra manera. Solo se rehace la malla.

const Painting := preload("res://scripts/painting.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const StrokeGesture := preload("res://scripts/stroke_gesture.gd")
const AudioLayer := preload("res://scripts/audio_layer.gd")
const Brushes := preload("res://scripts/brushes.gd")
const Landscape := preload("res://scripts/landscape.gd")


## Datos sin objetos. Los arrays no son copias, pero nadie los modifica una vez terminado el trazo: se pueden escribir desde
## otro hilo. Lo que se esté pintando no cuenta.
static func take(painting: Painting) -> Dictionary:
	var strokes := []
	for stroke in painting.strokes:
		strokes.append({
			role = stroke.role, medium = stroke.medium, pigment = stroke.pigment, nib = stroke.nib, grain = stroke.grain,
			fold = stroke.copies.size(), center = stroke.mirror_center, canvas = stroke.canvas,
			points = stroke.points, pressures = stroke.pressures, gone = stroke.gone, shades = stroke.shades,
			gesture = _gesture_data(stroke.gesture),
		})
		if stroke.is_free:
			strokes[-1].free = true
		if stroke.muted:
			strokes[-1].muted = true
		if stroke.is_bowed:
			strokes[-1].bow = stroke.bow
		if stroke.room != Vector2.ZERO:
			strokes[-1].room = stroke.room
	var layers := []
	for layer in painting.pool.layers:
		var members := PackedInt32Array()
		for stroke in layer.strokes:
			if stroke != painting.drawing:
				members.append(painting.strokes.find(stroke))
		if members.is_empty():
			continue
		if layer.is_bowed:
			layers.append({id = layer.id, role = layer.role, strokes = members, bow = true})
		else:
			layers.append({id = layer.id, role = layer.role, strokes = members, tone = layer.tone, mirror_voice = layer.mirror_voice, gesture = _gesture_data(layer.gesture)})
	var shapes := []
	for shape in painting.landscape.shapes:
		shapes.append({tool = shape.tool, color = shape.color, seed = shape.seed_value, copies = shape.copies, points = shape.points, pressures = shape.pressures})
		if shape is Landscape.GraphiteLine:
			shapes[-1].merge({nib = shape.nib, gone = shape.gone})
		if shape.room != Vector2.ZERO:
			shapes[-1].room = shape.room
	return {strokes = strokes, layers = layers, shapes = shapes, paper = painting.background.paper, tint = painting.background.tint}


## La deja en una obra vacía, ya vestida y con sus medidas (Painting.frame). Después, Painting.sound_all().
static func put(painting: Painting, state: Dictionary) -> void:
	var biome := painting.dressed()
	for data: Dictionary in state.strokes:
		var stroke := painting.remake_stroke(data.grain, data.fold, data.center, data.canvas)
		stroke.nib = data.get("nib", Brushes.Nib.NORMAL) # Las de formato 1 no la traen
		stroke.is_free = data.get("free", false)
		stroke.mute(data.get("muted", false), true)
		stroke.room = data.get("room", Vector2.ZERO)
		stroke.is_bowed = data.has("bow")
		stroke.bow = data.get("bow", {})
		stroke.be_made_of(data.role, data.medium, data.pigment, biome.palette, biome.ink)
		var shades: Array[PackedFloat32Array] = []
		shades.assign(data.shades)
		stroke.remake(data.points, data.pressures, data.gone, shades, _gesture(data.gesture))
	for data: Dictionary in state.layers:
		var layer := AudioLayer.new()
		layer.id = data.id
		layer.role = data.role
		layer.is_bowed = data.has("bow")
		if not layer.is_bowed:
			layer.tone = data.tone
			layer.mirror_voice = data.mirror_voice
			layer.gesture = _gesture(data.gesture)
		for index: int in data.strokes:
			layer.strokes.append(painting.strokes[index])
			painting.strokes[index].layer_id = layer.id
		painting.pool.layers.append(layer)
	for data: Dictionary in state.shapes:
		var copies: Array[Transform2D] = []
		copies.assign(data.copies)
		var shape := Landscape.new_shape(data.tool, data.color, data.get("nib", Brushes.Nib.NORMAL), painting.canvas, copies)
		shape.seed_value = data.seed
		shape.room = data.get("room", Vector2.ZERO)
		shape.remake(data.points, data.pressures)
		if shape is Landscape.GraphiteLine:
			shape.show_only(data.gone)
		painting.landscape.insert(shape, painting.landscape.shapes.size())


static func _gesture_data(gesture: StrokeGesture) -> Dictionary:
	return {register = gesture.register_shift, cycle = gesture.cycle_beats, voicing = gesture.voicing, density = gesture.density, held = gesture.held}


static func _gesture(data: Dictionary) -> StrokeGesture:
	var gesture := StrokeGesture.new()
	gesture.register_shift = data.register
	gesture.cycle_beats = data.cycle
	gesture.voicing = data.voicing
	gesture.density = data.density
	gesture.held = data.held
	return gesture
