extends RefCounted
## Las escenas que se pueden tocar: las cinco propias y, si las hay, las importadas de
## <Documentos>/Chroma Orchestra/scenes. Las importadas se agrupan por género en biomas: todas
## las de un género comparten criatura y paleta.

const Palette := preload("res://scripts/stroke_palette.gd")

const FOLDER := "Chroma Orchestra/scenes"
const EXTENSION := "chroma-scene"
const MAX_IMPORTED := 256
const MAX_FILE_BYTES := 64 * 1024
const MAX_TITLE := 14
const MEMORY_SECTION := "ultima"

## El aspecto de un género y sus escenas. Cada escena propia tiene el suyo, para ella sola.
class Biome:
	var genre := "" ## Tal como lo escribe el importador; vacío en las propias
	var title := ""
	var scenes := PackedInt32Array() ## Los ids del puente
	var names := {} ## id -> nombre de la escena, que no cambia de un día a otro
	var shader: Shader
	var body: Color ## Criatura: color y sombra
	var shade: Color
	var sky_top: Color
	var sky_bottom: Color
	var flower_seed := 0.0 ## Solo los géneros sin criatura
	var petals := 0.0
	var palette: PackedColorArray
	var background: Shader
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

# Para cambiar una criatura basta con su shader y sus cuatro colores: criatura, sombra y cielo.
# Detrás van su fondo y la materia de los trazos en él (Biome.matter).
const EMBERS := [preload("res://shaders/scenes/embers.gdshader"), "ff8a1f", "e0263a", "2a0a26", "7a1626",
		preload("res://shaders/backgrounds/embers.gdshader"), Vector4(0.35, 1.0, 0.7, 0.5)]
const DAWN := [preload("res://shaders/scenes/dawn.gdshader"), "ffc04d", "ff6a5a", "3a2478", "f0788c",
		preload("res://shaders/backgrounds/dawn.gdshader"), Vector4(0.55, 0.75, 0.5, 0.35)]
const MIST := [preload("res://shaders/scenes/mist.gdshader"), "d3eef5", "6fa3bf", "24404f", "5c8c9c",
		preload("res://shaders/backgrounds/mist.gdshader"), Vector4(1.0, 0.35, 0.25, 0.15)]
const TIDE := [preload("res://shaders/scenes/tide.gdshader"), "3fe6dc", "1470e0", "0a1f5c", "0a5c9c",
		preload("res://shaders/backgrounds/tide.gdshader"), Vector4(0.80, 0.20, 0.55, 0.40)]
const CONSTELLATION := [preload("res://shaders/scenes/constellation.gdshader"), "c9b2ff", "6a42e8", "140c3c", "3c1f7e",
		preload("res://shaders/backgrounds/constellation.gdshader"), Vector4(0.15, 0.45, 1.0, 1.0)]
const SNAIL := [preload("res://shaders/scenes/classical.gdshader"), "b4e07a", "2f8f56", "06302c", "1f6b50",
		preload("res://shaders/backgrounds/classical.gdshader"), Vector4(0.45, 0.60, 0.45, 0.60)]
const CAT := [preload("res://shaders/scenes/jazz.gdshader"), "8f9bff", "3430b4", "120a30", "6b2a4a",
		preload("res://shaders/backgrounds/jazz.gdshader"), Vector4(0.70, 0.80, 0.45, 0.30)]
const POPCORN := [preload("res://shaders/scenes/pop.gdshader"), "ffb0dc", "f0469e", "2a1470", "1f7fd0",
		preload("res://shaders/backgrounds/pop.gdshader"), Vector4(0.25, 0.10, 0.90, 0.70)]
const FLOWER := preload("res://shaders/scenes/flower.gdshader")
const PETALS := preload("res://shaders/backgrounds/flower.gdshader")

# En el orden de own_scenes.h.
const OWN_LOOKS: Array[Array] = [EMBERS, DAWN, MIST, TIDE, CONSTELLATION]

# género: [título, criatura, paleta]. El orden es el de la bienvenida, de más a menos calma.
const GENRES := {
	"Ambient & Downtempo": ["Ambient", MIST, Palette.OWN[2]],
	"Classical": ["Clásica", SNAIL, Palette.CLASSICAL],
	"Neo-Soul": ["Neo-Soul", TIDE, Palette.OWN[3]],
	"Folk": ["Folk", DAWN, Palette.OWN[1]],
	"Gospel": ["Gospel", EMBERS, Palette.OWN[0]],
	"Jazz": ["Jazz", CAT, Palette.JAZZ],
	"Pop & Future Pop": ["Pop", POPCORN, Palette.POP],
	"Techno & Melodic Techno": ["Techno", CONSTELLATION, Palette.OWN[4]],
}


static func default_folder() -> String:
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join(FOLDER)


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


## Lee de `path` la última escena que sonó en cada bioma.
static func recall(biomes: Array[Biome], path: String) -> void:
	var memory := ConfigFile.new()
	if FileAccess.file_exists(path) and memory.load(path) == OK:
		for biome in biomes:
			biome.recall(str(memory.get_value(MEMORY_SECTION, biome.genre, "")))


static func remember(biome: Biome, id: int, path: String) -> void:
	if biome.genre.is_empty():
		return # Las propias no se eligen al azar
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
	biome.scenes = [info.id]
	_dress(biome, OWN_LOOKS[info.id], Palette.OWN[info.id])
	return biome


## Un género sin criatura lleva una flor, siempre la misma para el mismo género.
static func _biome_of(genre: String) -> Biome:
	var biome := Biome.new()
	biome.genre = genre
	biome.title = _genre_title(genre)
	if GENRES.has(genre):
		_dress(biome, GENRES[genre][1], GENRES[genre][2])
		return biome
	var random := RandomNumberGenerator.new()
	random.seed = genre.hash()
	var hue := random.randf()
	biome.palette = Palette.generated(hue)
	biome.shader = FLOWER
	biome.background = PETALS
	biome.body = Color.from_ok_hsl(hue, 0.95, 0.76)
	biome.shade = Color.from_ok_hsl(fposmod(hue - 0.05, 1.0), 0.85, 0.48)
	biome.sky_top = Color.from_ok_hsl(fposmod(hue - 0.06, 1.0), 0.70, 0.16)
	biome.sky_bottom = Color.from_ok_hsl(fposmod(hue - 0.02, 1.0), 0.60, 0.36)
	biome.flower_seed = random.randf_range(0.0, 20.0)
	biome.petals = random.randi_range(5, 8)
	return biome


static func _dress(biome: Biome, look: Array, palette: PackedColorArray) -> void:
	biome.palette = palette
	biome.shader = look[0]
	biome.body = Color(look[1])
	biome.shade = Color(look[2])
	biome.sky_top = Color(look[3])
	biome.sky_bottom = Color(look[4])
	biome.background = look[5]
	biome.matter = look[6]
