extends RefCounted
## El archivo de una obra (`.chroma-obra`): cómo ha quedado, para abrirla al momento, y la cinta con la que se hizo, para
## volver a verla. No sabe nada del lienzo: recibe y da datos sin objetos (work.gd), y todo vale desde cualquier hilo.
##
##   "CHROBRA\n"                        8 bytes
##   y bloques, uno tras otro:
##     nombre                           4 letras
##     tamaño                           8 bytes, sin contar esta cabecera
##     suma                             los 8 primeros bytes del SHA-256 de su nombre y su contenido
##     contenido
##
##   HEAD  JSON: versiones, medidas, fechas y semilla. Siempre el primero
##   VIEW  La miniatura, en WebP. Justo detrás, para que el cuaderno no lea nada más
##   SCEN  La música de cada escena que usa (write_scene, en dsp_core)
##   LAST  El estado final (snapshot.gd)
##   TAPE  La cinta
##
## Los tres últimos son var_to_bytes() comprimido con Zstandard, con su tamaño delante en 8 bytes. Un bloque desconocido se
## salta. Se cambia FORMAT cuando una versión anterior ya no sepa leer lo escrito; añadir datos o bloques no lo exige.
##
## Formato 2: la punta de cada trazo (`nib`) y el Grafito del paisaje. En los de formato 1, toda punta es la normal. `free`, en un
## trazo, es opcional: solo está si es verdad (MusicalStroke.is_free). También `room`, en trazos y formas: lo pintado en los márgenes. Y
## `sorted`, en la toma de una forma: se puso con el cielo y las colinas detrás (LandShape.DEPTHS). Sin él, encima de las anteriores.
##
## Formato 3: solo en las obras con trazos de arco, también si ya están borrados. `bow`, en el trazo y en su toma, es su gesto
## (bow.gd), y en una capa dice que es la suya.
##
## Formato 4: solo si algo se ha apagado o encendido, aunque ya se haya borrado. `muted`, en un trazo, es opcional: solo está si está
## apagado. La toma que lo hizo es una Tape.Kind.MUTE. O si hay gotas sueltas, también si ya están borradas: su `bow` lleva `drops`, y
## su toma, el `touch` de pulsar. Son cosas aparte: una obra puede llevar una, otra o las dos. Cada obra se escribe en el menor que le
## vale.
##
## Formato 5: solo si algún arco es de viola o de clarinete, también si ya está borrado. Son como el del cello, con su propio material
## (Brushes.SILK y Brushes.BREATH).

const EXTENSION := "chroma-obra"
const FORMAT := 5 ## El último que se sabe leer, y el de una obra con arcos de viola o de clarinete
const MUTED := 4 ## Con algo apagado o con gotas sueltas, y nada de lo anterior
const BOWED := 3 ## Con arcos de cello y nada de lo anterior
const PLAIN := 2 ## Sin nada de eso
const MAGIC := "CHROBRA\n"
const HEADER := 20 # Bytes delante de cada bloque
const SUM := 8
const MAX_BLOCK := 1 << 28 # Más, solo puede ser un archivo dañado
const PACKED := {"SCEN": "scenes", "LAST": "state", "TAPE": "takes"}

var format := PLAIN ## Con el que se escribe
var head := {}
var view := PackedByteArray() ## WebP; vacía si no la tiene
var scenes := []
var state := {}
var takes := []


func to_bytes() -> PackedByteArray:
	head.format = format
	var bytes := MAGIC.to_ascii_buffer()
	_append(bytes, "HEAD", JSON.stringify(head, "", true, true).to_utf8_buffer())
	_append(bytes, "VIEW", view)
	for tag: String in PACKED:
		var plain := var_to_bytes(get(PACKED[tag]))
		var size := PackedByteArray()
		size.resize(8)
		size.encode_u64(0, plain.size())
		_append(bytes, tag, size + plain.compress(FileAccess.COMPRESSION_ZSTD))
	return bytes


## null si no es una obra, está dañada o es de una versión que aquí no se sabe leer. Con `only_cover`, solo la cabecera y la
## miniatura; así también se lee la de una versión posterior.
static func read(path: String, only_cover := false) -> RefCounted:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_buffer(MAGIC.length()) != MAGIC.to_ascii_buffer():
		return null
	var work := new()
	var found := {}
	while file.get_position() + HEADER <= file.get_length():
		var tag := file.get_buffer(4).get_string_from_ascii()
		var size := file.get_64()
		var sum := file.get_buffer(SUM)
		if size < 0 or size > MAX_BLOCK or file.get_position() + size > file.get_length():
			break # Está cortado
		if only_cover and tag not in ["HEAD", "VIEW"]:
			break
		var content := file.get_buffer(size)
		if tag.length() != 4 or _sum_of(tag, content) != sum: # También en los desconocidos: puede ser uno de los nuestros, dañado
			return null
		if tag not in ["HEAD", "VIEW"] and not PACKED.has(tag):
			continue
		if not work._take_in(tag, content):
			return null
		found[tag] = true
	var needed := ["HEAD"] if only_cover else ["HEAD"] + PACKED.keys()
	if not found.has_all(needed) or not only_cover and work.is_newer():
		return null
	return work


## La ha guardado una versión posterior de la app.
func is_newer() -> bool:
	return head.get("format", 0) > FORMAT


func _take_in(tag: String, content: PackedByteArray) -> bool:
	if tag == "HEAD":
		var parsed: Variant = JSON.parse_string(content.get_string_from_utf8())
		head = parsed if parsed is Dictionary else {}
		format = maxi(int(head.get("format", 0)), PLAIN)
		return not head.is_empty()
	if tag == "VIEW":
		view = content
		return true
	if is_newer(): # No se sabe leer, pero no está dañada
		return true
	var size := content.decode_u64(0) if content.size() > 8 else 0
	if size <= 0 or size > MAX_BLOCK:
		return false
	var plain := content.slice(8).decompress(size, FileAccess.COMPRESSION_ZSTD)
	var value: Variant = bytes_to_var(plain) if plain.size() == size else null
	if typeof(value) != typeof(get(PACKED[tag])):
		return false
	set(PACKED[tag], value)
	return true


static func _append(bytes: PackedByteArray, tag: String, content: PackedByteArray) -> void:
	bytes.append_array(tag.to_ascii_buffer())
	var at := bytes.size()
	bytes.resize(at + 8)
	bytes.encode_u64(at, content.size())
	bytes.append_array(_sum_of(tag, content))
	bytes.append_array(content)


static func _sum_of(tag: String, content: PackedByteArray) -> PackedByteArray:
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(tag.to_ascii_buffer())
	if not content.is_empty():
		hashing.update(content)
	return hashing.finish().slice(0, SUM)
