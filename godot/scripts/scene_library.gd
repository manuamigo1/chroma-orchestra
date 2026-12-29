extends RefCounted
## Las escenas que se pueden tocar: las cinco del motor y las importadas de
## <Documentos>/Chroma Orchestra/scenes o, si no hay ninguna, las que trae la app en harmonies/
## (tools/write_harmonies.py). Se agrupan por género en biomas: todas
## las de un género comparten criatura y paleta.

const Palette := preload("res://scripts/stroke_palette.gd")
const Papers := preload("res://scripts/papers.gd")
const Tablet := preload("res://scripts/tablet.gd")

const FOLDER := "Chroma Orchestra/scenes"
const OWN_FOLDER := "res://harmonies" ## Propias: se pueden redistribuir
const EXTENSION := "chroma-scene"
const MAX_IMPORTED := 256
const MAX_FILE_BYTES := 64 * 1024
const MAX_TITLE := 14
const MEMORY_SECTION := "ultima"

## El aspecto de un género y sus escenas. Cada escena propia tiene el suyo, para ella sola.
class Biome:
	var genre := "" ## Tal como lo escribe el importador; vacío en las propias
	var key := "" ## Con el que lo recuerda una obra guardada: no depende del importador (wearing)
	var title := ""
	var scenes := PackedInt32Array() ## Los ids del puente
	var names := {} ## id -> nombre de la escena, que no cambia de un día a otro
	var creature := "" ## Su hoja de dibujos en art/creatures/
	var body: Color ## El color de la criatura
	var petals_tint := Color.WHITE ## La flor de los géneros sin criatura se pinta en blanco y se tiñe
	var shade: Color ## Los tonos del fondo «Pétalos»; los demás fondos no los usan
	var sky_top: Color
	var sky_bottom: Color
	var palette: PackedColorArray ## Los 15 pigmentos de los trazos, de noche
	var ink: PackedColorArray ## Y en papel
	var paper := 0 ## El fondo que propone: un id de papers.gd
	## La materia de los trazos, en [0, 1]: borde difuso, aspereza, chispas y nitidez.
	var matter := Vector4(0.4, 0.5, 0.6, 0.5)
	var _heard: Array[int] = [] # En la vuelta actual
	var _last := -1

	## La escena acaba de entrar.
	func hear(id: int) -> void:
		if _heard.size() == scenes.size():
			_heard.clear()
		if id not in _heard:
			_heard.append(id)
		_last = id

	## La última de otro día: solo sirve para no empezar por ella.
	func recall(scene_name: String) -> void:
		var id: Variant = names.find_key(scene_name)
		if id != null:
			_last = id

	## Una al azar entre las que faltan por oír en esta vuelta; la siguiente no empieza por la
	## última. Pedirla no la gasta: si no llega a entrar, sigue pendiente.
	func next_scene() -> int:
		var complete := _heard.size() == scenes.size()
		var waiting := Array(scenes).filter(func(id: int) -> bool:
				return id != _last and (complete or id not in _heard))
		return waiting.pick_random() if not waiting.is_empty() else _last

# Criatura, su color, fondo propio y la materia de los trazos de noche (Biome.matter).
const EMBERS := ["flame", "ff8a1f", Papers.EMBERS, Vector4(0.35, 1.0, 0.7, 0.5)]
const DAWN := ["sun", "ffc04d", Papers.HILLS, Vector4(0.55, 0.75, 0.5, 0.35)]
const MIST := ["cloud", "d3eef5", Papers.MIST, Vector4(1.0, 0.35, 0.25, 0.15)]
const TIDE := ["jelly", "3fe6dc", Papers.REEF, Vector4(0.80, 0.20, 0.55, 0.40)]
const CONSTELLATION := ["star", "c9b2ff", Papers.STARS, Vector4(0.15, 0.45, 1.0, 1.0)]
const SNAIL := ["snail", "b4e07a", Papers.GARDEN, Vector4(0.45, 0.60, 0.45, 0.60)]
const CAT := ["cat", "8f9bff", Papers.CLUB, Vector4(0.70, 0.80, 0.45, 0.30)]
const POPCORN := ["popcorn", "ffb0dc", Papers.CONFETTI, Vector4(0.25, 0.10, 0.90, 0.70)]
const FLOWER := "flower"

# En el orden de own_scenes.h.
const OWN_LOOKS: Array[Array] = [EMBERS, DAWN, MIST, TIDE, CONSTELLATION]

# género: [título, criatura, luces, tintas]. El orden es el de la bienvenida, de más a menos calma.
const GENRES := {
	"Ambient & Downtempo": ["Ambient", MIST, Palette.OWN[2], Palette.OWN_INK[2]],
	"Classical": ["Clásica", SNAIL, Palette.CLASSICAL, Palette.CLASSICAL_INK],
	"Neo-Soul": ["Neo-Soul", TIDE, Palette.OWN[3], Palette.OWN_INK[3]],
	"Folk": ["Folk", DAWN, Palette.OWN[1], Palette.OWN_INK[1]],
	"Gospel": ["Gospel", EMBERS, Palette.OWN[0], Palette.OWN_INK[0]],
	"Jazz": ["Jazz", CAT, Palette.JAZZ, Palette.JAZZ_INK],
	"Pop & Future Pop": ["Pop", POPCORN, Palette.POP, Palette.POP_INK],
	"Techno & Melodic Techno": ["Techno", CONSTELLATION, Palette.OWN[4], Palette.OWN_INK[4]],
}


static func default_folder() -> String:
	# Android no deja leer los documentos
	return or_own(Tablet.SCENES if OS.has_feature("mobile") else OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join(FOLDER))


## Esa carpeta o, si no tiene ninguna escena, la de la app.
static func or_own(folder: String) -> String:
	var files := DirAccess.get_files_at(folder) if DirAccess.dir_exists_absolute(folder) else PackedStringArray()
	for file in files:
		if file.get_extension().to_lower() == EXTENSION:
			return folder
	return OWN_FOLDER


## Primero las propias, cada una con su bioma; luego los géneros de GENRES, en su orden, y
## después los demás. Una carpeta ausente o un archivo dañado no son un error.
static func load_all(audio: Node, folder: String) -> Array[Biome]:
	var biomes: Array[Biome] = []
	for info: Dictionary in audio.get_scenes():
		biomes.append(_own(info))
	if not DirAccess.dir_exists_absolute(folder):
		return biomes
	var imported := {} # género -> Biome
	var count := 0
	for file in DirAccess.get_files_at(folder): # En orden alfabético
		if file.get_extension().to_lower() != EXTENSION:
			continue
		var text := _read(folder.path_join(file))
		var info: Dictionary = audio.load_scene(text) if not text.is_empty() else {}
		if info.is_empty():
			continue
		var genre: String = info.name.get_slice(" - ", 0).strip_edges()
		if not imported.has(genre):
			imported[genre] = _biome_of(genre)
		imported[genre].scenes.append(info.id)
		imported[genre].names[info.id] = info.name
		count += 1
		if count == MAX_IMPORTED:
			break
	for genre: String in GENRES:
		if imported.has(genre):
			biomes.append(imported[genre])
	for genre: String in imported:
		if not GENRES.has(genre):
			biomes.append(imported[genre])
	return biomes


## Los que se ofrecen: los importados o, si no hay ninguno, solo Brasas.
static func choices(biomes: Array[Biome]) -> Array[Biome]:
	var own := OWN_LOOKS.size()
	return biomes.slice(own) if biomes.size() > own else biomes.slice(0, 1)


## El bioma que se viste con esa clave: el que ya hay o, si no está entre los cargados, uno igual sin escenas.
static func wearing(key: String, loaded: Array) -> Biome:
	for biome: Biome in loaded:
		if biome.key == key:
			return biome
	for genre: String in GENRES:
		if _key_of(GENRES[genre][0]) == key:
			return _biome_of(genre)
	if key.begins_with(FLOWER):
		return _flower(key.get_slice("|", 1).to_float(), key.get_slice("|", 2))
	return null


static func _key_of(title: String) -> String:
	return title.to_lower()


## Lee de `path` la última escena que sonó en cada bioma.
static func recall(biomes: Array[Biome], path: String) -> void:
	var memory := ConfigFile.new()
	if FileAccess.file_exists(path) and memory.load(path) == OK:
		for biome in biomes:
			biome.recall(str(memory.get_value(MEMORY_SECTION, biome.genre, "")))


static func remember(biome: Biome, id: int, path: String) -> void:
	if biome.genre.is_empty() or id not in biome.scenes:
		return # Las propias no se eligen al azar, ni la pieza escrita de una obra
	var memory := ConfigFile.new()
	if FileAccess.file_exists(path):
		memory.load(path)
	memory.set_value(MEMORY_SECTION, biome.genre, biome.names[id])
	memory.save(path)


## Bajo una tarjeta no cabe «Drum & Bass & Jungle»: solo lo primero, y recortado.
static func _genre_title(genre: String) -> String:
	if GENRES.has(genre):
		return GENRES[genre][0]
	var title := genre.get_slice(" & ", 0)
	return title if title.length() <= MAX_TITLE else title.left(MAX_TITLE - 1).strip_edges() + "…"


static func _read(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_FILE_BYTES:
		return ""
	# Byte a byte: un archivo que no es texto no debe llenar la consola de avisos de UTF-8.
	var bytes := file.get_buffer(file.get_length())
	return "" if bytes.has(0) else bytes.get_string_from_utf8()


static func _own(info: Dictionary) -> Biome:
	var biome := Biome.new()
	biome.title = info.name
	biome.key = _key_of(info.name)
	biome.scenes = [info.id]
	_dress(biome, OWN_LOOKS[info.id], Palette.OWN[info.id], Palette.OWN_INK[info.id])
	return biome


## Un género sin criatura lleva una flor, siempre la misma para el mismo género.
static func _biome_of(genre: String) -> Biome:
	if GENRES.has(genre):
		var known := Biome.new()
		known.genre = genre
		known.title = _genre_title(genre)
		known.key = _key_of(known.title)
		_dress(known, GENRES[genre][1], GENRES[genre][2], GENRES[genre][3])
		return known
	var random := RandomNumberGenerator.new()
	random.seed = genre.hash()
	var biome := _flower(snappedf(random.randf(), 1.0e-6), _genre_title(genre))
	biome.genre = genre
	return biome


static func _flower(hue: float, title: String) -> Biome:
	var biome := Biome.new()
	biome.title = title
	biome.key = "%s|%.6f|%s" % [FLOWER, hue, title]
	biome.palette = Palette.box(Palette.generated(hue))
	biome.ink = Palette.box(Palette.generated(hue, true), true)
	biome.creature = FLOWER
	biome.paper = Papers.PETALS
	biome.body = Color.from_ok_hsl(hue, 0.95, 0.76)
	biome.shade = Color.from_ok_hsl(fposmod(hue - 0.05, 1.0), 0.85, 0.48)
	biome.sky_top = Color.from_ok_hsl(fposmod(hue - 0.06, 1.0), 0.70, 0.16)
	biome.sky_bottom = Color.from_ok_hsl(fposmod(hue - 0.02, 1.0), 0.60, 0.36)
	biome.petals_tint = Color.from_ok_hsl(hue, 0.95, 0.80)
	return biome


static func _dress(biome: Biome, look: Array, light: PackedColorArray, ink: PackedColorArray) -> void:
	biome.palette = Palette.box(light)
	biome.ink = Palette.box(ink, true)
	biome.creature = look[0]
	biome.body = Color(look[1])
	biome.paper = look[2]
	biome.matter = look[3]
