extends RefCounted
## Entre el lienzo y el archivo de una obra (work_file.gd). Aquí se cambia lo que solo vale mientras la app está abierta (el
## id de una escena, el objeto de un bioma) por algo que dure: la música de la escena, escrita con sus propios acordes, y la
## clave del bioma. Nada dice de qué archivo o de qué pack salió.

const WorkFile := preload("res://scripts/work_file.gd")
const Snapshot := preload("res://scripts/snapshot.gd")
const Painting := preload("res://scripts/painting.gd")
const Brushes := preload("res://scripts/brushes.gd")
const Tape := preload("res://scripts/tape.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")

## Cómo se convierte un gesto en un trazo, una capa y una nota: se sube si repetir una cinta anterior ya no da la misma obra.
## La del motor es kSoundVersion (dsp_core).
const DRAWING_VERSION := 3

const SAMPLES: Array[String] = ["times", "points", "pressures", "extras"]


## Lo que hay ahora en el lienzo. Es rápido y no copia muestras: comprimirlo y escribirlo ya puede hacerlo otro hilo.
## `biomes` da el bioma de cada escena por su id.
static func capture(painting: Painting, tape: Tape, audio: Node, biomes: Dictionary, scene: int, levels: PackedFloat32Array) -> WorkFile:
	var file := WorkFile.new()
	var places := {} # El id de una escena -> su sitio en el archivo
	var place_of := func(id: int) -> int:
			if not places.has(id):
				places[id] = file.scenes.size()
				var text: String = audio.get_scene_text(id)
				file.scenes.append({own = id, biome = biomes[id].key} if text.is_empty() else {text = text, biome = biomes[id].key})
			return places[id]
	file.state = Snapshot.take(painting)
	file.state.merge({scene = place_of.call(scene), biome = painting.dressed().key, levels = levels.duplicate()})
	for take in tape.finished_takes():
		var settings := take.settings
		if settings.has("biome"):
			settings = {biome = settings.biome.key, origin = settings.origin}
		elif settings.has("scene"):
			settings = {scene = place_of.call(settings.scene)}
		var data := {kind = take.kind, settings = settings, start = take.start, end = take.end}
		if take.from_blank:
			data.from_blank = true
		if take.sound_at < INF:
			data.sound_at = take.sound_at
		if not take.times.is_empty():
			for part in SAMPLES:
				data[part] = take.get(part)
		file.takes.append(data)
	var canvas := painting.canvas
	file.head = {
		sound = audio.get_sound_version(), drawing = DRAWING_VERSION, cpu = Engine.get_architecture_name(), system = OS.get_name(),
		seed = tape.seed_value, canvas = [canvas.x, canvas.y], biome = painting.dressed().key, title = painting.dressed().title,
		strokes = painting.strokes.size(), shapes = painting.landscape.shapes.size(), saved = int(Time.get_unix_time_from_system()),
	}
	var facts: Array = file.state.strokes + file.takes.map(func(data: Dictionary) -> Dictionary: return data.settings)
	var any_has := func(field: String) -> bool: return facts.any(func(data: Dictionary) -> bool: return data.has(field))
	var any_loose := facts.any(func(data: Dictionary) -> bool: return data.has("bow") and data.bow.has("drops"))
	# Un trazo lleva su material; su toma, la herramienta con la que se hizo.
	var any_newer := facts.any(func(data: Dictionary) -> bool: return data.has("bow") and (data.get("medium", -1) in [Brushes.SILK, Brushes.BREATH] or data.get("brush", -1) in [Brushes.WATERCOLOR, Brushes.PENCIL]))
	if any_newer:
		file.format = WorkFile.FORMAT
	elif any_has.call("muted") or any_loose:
		file.format = WorkFile.MUTED
	elif any_has.call("bow"):
		file.format = WorkFile.BOWED
	if painting.room != Vector2.ZERO:
		file.head.room = [painting.room.x, painting.room.y]
	return file


## El tamaño de una obra, por su cabecera.
static func canvas_of(head: Dictionary) -> Vector2:
	return Vector2(head.canvas[0], head.canvas[1])


## Y lo que hay pintado en sus márgenes. Solo está si hay algo.
static func room_of(head: Dictionary) -> Vector2:
	return Vector2(head.room[0], head.room[1]) if head.has("room") else Vector2.ZERO


## Repetir su cinta aquí podría no dar exactamente lo mismo. Abrirla sí: lo que se abre es su estado final.
static func may_differ(head: Dictionary, audio: Node) -> bool:
	return head.sound != audio.get_sound_version() or head.drawing != DRAWING_VERSION or head.cpu != Engine.get_architecture_name()


## Los ids que tienen aquí sus escenas; las que no estén entre las cargadas se añaden, también a `biomes`. Una pieza escrita se
## viste de su bioma, pero es solo de su obra: no sale desde la tira. Vacío si alguna no se puede tocar.
static func load_scenes(file: WorkFile, audio: Node, biomes: Dictionary) -> PackedInt32Array:
	var known := {}
	for scene: Dictionary in audio.get_scenes():
		known[audio.get_scene_text(scene.id)] = scene.id
	var ids := PackedInt32Array()
	for scene: Dictionary in file.scenes:
		if scene.has("own"):
			ids.append(scene.own)
			continue
		var id: int = known.get(scene.text, -1)
		if id < 0:
			var info: Dictionary = audio.load_scene(scene.text)
			id = info.get("id", -1)
			var biome := SceneLibrary.wearing(scene.biome, biomes.values())
			if id < 0 or biome == null:
				return []
			known[scene.text] = id
			biomes[id] = biome
			if not info.has("written"):
				biome.scenes.append(id) # Desde ahora es una más de las suyas
				biome.names[id] = ""
		ids.append(id)
	return ids


static func takes_of(file: WorkFile, ids: PackedInt32Array, biomes: Dictionary) -> Array[Tape.Take]:
	var takes: Array[Tape.Take] = []
	for data: Dictionary in file.takes:
		var take := Tape.Take.new()
		for field: String in data:
			take.set(field, data[field])
		if data.settings.has("biome"):
			take.settings = {biome = SceneLibrary.wearing(data.settings.biome, biomes.values()), origin = data.settings.origin}
		elif data.settings.has("scene"):
			take.settings = {scene = ids[data.settings.scene]}
		takes.append(take)
	return takes
