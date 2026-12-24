extends RefCounted
## Las escenas que se pueden elegir: las cinco propias y, si las hay, las importadas de
## <Documentos>/Chroma Orchestra/scenes. Cada una con el aspecto de su tarjeta y su paleta.

const Palette := preload("res://scripts/stroke_palette.gd")

const FOLDER := "Chroma Orchestra/scenes"
const EXTENSION := "chroma-scene"
const MAX_IMPORTED := 64
const MAX_FILE_BYTES := 64 * 1024
const MAX_TITLE := 14

class Entry:
	var id := 0 ## El del puente
	var title := ""
	var shader: Shader
	var body: Color ## Criatura: color y sombra
	var shade: Color
	var sky_top: Color
	var sky_bottom: Color
	var flower_seed := 0.0 ## Solo las importadas
	var petals := 0.0
	var palette: PackedColorArray

# Para cambiar una tarjeta basta con su shader y sus cuatro colores: criatura, sombra y cielo.
const OWN_LOOKS: Array[Array] = [
	[preload("res://shaders/scenes/embers.gdshader"), "ff8a1f", "e0263a", "2a0a26", "7a1626"],
	[preload("res://shaders/scenes/dawn.gdshader"), "ffc04d", "ff6a5a", "3a2478", "f0788c"],
	[preload("res://shaders/scenes/mist.gdshader"), "d3eef5", "6fa3bf", "24404f", "5c8c9c"],
	[preload("res://shaders/scenes/tide.gdshader"), "3fe6dc", "1470e0", "0a1f5c", "0a5c9c"],
	[preload("res://shaders/scenes/constellation.gdshader"), "c9b2ff", "6a42e8", "140c3c", "3c1f7e"],
]
const FLOWER := preload("res://shaders/scenes/flower.gdshader")


static func default_folder() -> String:
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join(FOLDER)


## Las propias van primero. Una carpeta ausente o un archivo dañado no son un error.
static func load_all(audio: Node, folder: String) -> Array[Entry]:
	var entries: Array[Entry] = []
	for info: Dictionary in audio.get_scenes():
		entries.append(_own(info))
	if not DirAccess.dir_exists_absolute(folder):
		return entries
	var imported := 0
	for file in DirAccess.get_files_at(folder): # En orden alfabético
		if file.get_extension().to_lower() != EXTENSION:
			continue
		var text := _read(folder.path_join(file))
		var info: Dictionary = audio.load_scene(text) if not text.is_empty() else {}
		if info.is_empty():
			continue
		entries.append(_imported(info, file))
		imported += 1
		if imported == MAX_IMPORTED:
			break
	return entries


static func is_own(entry: Entry) -> bool:
	return entry.id < OWN_LOOKS.size()


## «Ambient & Downtempo - Minor Prog 15» no cabe bajo una tarjeta: «Ambient 15».
static func short_title(full: String) -> String:
	var genre := full.get_slice(" - ", 0).get_slice(" & ", 0).strip_edges()
	var number := full.get_slice(" ", full.get_slice_count(" ") - 1)
	var title := full.strip_edges()
	if " - " in full and number.is_valid_int():
		title = "%s %d" % [genre, number.to_int()]
	return title if title.length() <= MAX_TITLE else title.left(MAX_TITLE - 1).strip_edges() + "…"


static func _read(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_FILE_BYTES:
		return ""
	# Byte a byte: un archivo que no es texto no debe llenar la consola de avisos de UTF-8.
	var bytes := file.get_buffer(file.get_length())
	return "" if bytes.has(0) else bytes.get_string_from_utf8()


static func _own(info: Dictionary) -> Entry:
	var entry := Entry.new()
	entry.id = info.id
	entry.title = info.name
	entry.palette = Palette.OWN[entry.id]
	var look := OWN_LOOKS[entry.id]
	entry.shader = look[0]
	entry.body = Color(look[1])
	entry.shade = Color(look[2])
	entry.sky_top = Color(look[3])
	entry.sky_bottom = Color(look[4])
	return entry


## Una flor distinta por archivo: tonos cálidos si la escena es mayor, fríos si es menor.
static func _imported(info: Dictionary, file: String) -> Entry:
	var random := RandomNumberGenerator.new()
	random.seed = file.hash()
	var hue := (random.randf_range(0.36, 0.80) if info.minor
			else fposmod(random.randf_range(-0.10, 0.25), 1.0))
	var entry := Entry.new()
	entry.id = info.id
	entry.title = short_title(info.name)
	entry.palette = Palette.generated(hue)
	entry.shader = FLOWER
	entry.body = Color.from_ok_hsl(hue, 0.95, 0.76)
	entry.shade = Color.from_ok_hsl(fposmod(hue - 0.05, 1.0), 0.85, 0.48)
	entry.sky_top = Color.from_ok_hsl(fposmod(hue - 0.06, 1.0), 0.70, 0.16)
	entry.sky_bottom = Color.from_ok_hsl(fposmod(hue - 0.02, 1.0), 0.60, 0.36)
	entry.flower_seed = random.randf_range(0.0, 20.0)
	entry.petals = random.randi_range(5, 8)
	return entry
