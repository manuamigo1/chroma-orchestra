extends Control
## El cuaderno: las obras guardadas, pegadas en sus hojas, de la última a la más antigua. No hay nombres de archivo ni
## diálogos: cada una es su dibujo, la criatura de su bioma y el día.
##
## Un toque la abre: la miniatura crece hasta ser el lienzo, en el mismo sitio de la ventana en el que quedará encajada. Mantener el lápiz la despega y deja arrancarla; se puede volver
## a pegar hasta que se cierra el cuaderno, y solo entonces se borra. Arrastrar pasa la página; tocar fuera lo cierra.
##
## Detrás de todas, en su propia hoja, van las que trae la app (CLASSICS): con su autor en lugar del día, y no se arrancan.
##
## Todo se dibuja en `_book`, a 1000 x 580, y se escala para que quepa.

signal work_chosen(path: String) ## Su miniatura ya está en su sitio, y lo de detrás, a oscuras. Se contesta con arrive()
signal changed ## Hay otra última obra, o ya no hay ninguna

const WorkFile := preload("res://scripts/work_file.gd")
const Work := preload("res://scripts/work.gd")
const WorkCover := preload("res://scripts/work_cover.gd")
const Painting := preload("res://scripts/painting.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const Creature := preload("res://ui/creature.gd")
const PaperSheet := preload("res://ui/paper_sheet.gd")

const CLASSICS := "res://works" ## Vienen con la app y nunca se escriben: lo que se pinte encima es otra obra (work_keeper.gd)

const BOOK := Vector2(1000.0, 580.0)
const PAGE := 497.0
const MARGIN := Vector2(40.0, 30.0) # px alrededor
const SHEET := Color("fffaf0")
const INK := Creature.INK
const TAPES: Array[Color] = [Color("ffb3a0"), Color("a9d3e6"), Color("ffd978"), Color("b9d59a"), Color("d3bfe8")]
const SMALL := Vector2(186.0, 105.0)
const LARGE := Vector2(404.0, 227.0)
const FRAME := 5.0
const MOUNT := 26.0 # px de cada cantonera, en las que trae la app
const FOLD := 54.0 # La esquina que pasa la página
const WEEKDAYS: Array[String] = ["domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado"]
const MONTHS: Array[String] = ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"]

const HOLD := 0.48 # s
const SLACK := 14.0 # px que puede temblar el lápiz en un toque
const SWIPE := 60.0 # px
const OPEN_TIME := 0.10 # Constante de tiempo, en segundos
const TURN_TIME := 0.16
const FLY_TIME := 0.42
const SETTLE := Vector2(0.12, 1.2) # s que espera, al menos y como mucho, a que el lienzo esté dibujado
const FADE_TIME := 0.30
const NO_TIME := 0.45

@export var font: Font

## Una obra. Si no tiene miniatura (se cerró la app nada más pintarla), se ve la hoja con su criatura.
class Entry:
	var path := ""
	var head := {}
	var view := PackedByteArray()
	var texture: Texture2D
	var torn := false
	var is_classic := false ## La trae la app

class Picture:
	extends Node2D
	var entry: Entry
	var box := Rect2() # Alrededor de su centro
	var home := Vector2.ZERO # Su sitio en el libro
	var tilt := 0.0
	var tape := Color.WHITE
	var creature: Creature
	var lift := 0.0
	var gone := 0.0 # Arrancada: cae y se desvanece
	var no := 0.0 # Se niega: no se puede abrir, o no se puede arrancar

enum Flight { NONE, GOING, WAITING, FADING, BACK }

var is_open := false
## Cómo se borra una obra. Los tests la sustituyen, para no tocar la papelera del usuario.
var discard: Callable = func(path: String) -> void: throw_away(path, not OS.has_feature("mobile"), OS.move_to_trash)

var _folder := ""
var _biomes := {}
var _entries: Array[Entry] = []
var _unread := PackedStringArray() # Lo que aún no ha hecho falta leer, de la última a la más antigua
var _classics: Array[Entry] = []
var _torn: Array[Entry] = [] # Lo arrancado, en su orden: se vuelve a pegar lo último
var _page := 0
var _pictures: Array[Picture] = []
var _from := Vector2.ZERO # El botón del que sale
var _opening := 0.0
var _turning := 1.0
var _turned := 1.0 # Hacia dónde
var _hovered: Picture
var _pressed: Picture
var _lifted: Picture
var _is_down := false
var _press_at := Vector2.ZERO
var _farthest := 0.0
var _held := 0.0
var _spent := false # Este contacto ya ha hecho lo suyo
var _flight := Flight.NONE
var _flown := 0.0
var _flying: Picture

var _behind := ColorRect.new()
var _book := Node2D.new()
var _paper := Node2D.new()
var _corners := Node2D.new()
var _glued := Node2D.new()
var _tear := Button.new()
var _reglue := Button.new()
var _flyer := Node2D.new()
var _dots: ImageTexture


func _ready() -> void:
	var dot := Image.create_empty(19, 19, false, Image.FORMAT_RGBA8)
	dot.fill(Color(Color("d9c7a4"), 0.0))
	dot.set_pixel(9, 9, Color("d9c7a4"))
	dot.set_pixel(10, 9, Color(Color("d9c7a4"), 0.5))
	dot.set_pixel(9, 10, Color(Color("d9c7a4"), 0.5))
	_dots = ImageTexture.create_from_image(dot)
	_behind.material = ShaderMaterial.new()
	_behind.material.shader = preload("res://shaders/behind_book.gdshader")
	_behind.set_anchors_preset(PRESET_FULL_RECT)
	_behind.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_behind)
	add_child(_book)
	_paper.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	_paper.draw.connect(_draw_paper)
	_corners.draw.connect(_draw_corners)
	for layer: Node2D in [_paper, _corners, _glued]:
		_book.add_child(layer)
	_dress(_tear, "Arrancar", Color(1.0, 0.86, 0.80), _on_tear)
	_dress(_reglue, "Volver a pegarla", Color(1.0, 0.90, 0.68), _on_reglue)
	_reglue.position = Vector2(0.5 * (BOOK.x - _reglue.size.x), BOOK.y - _reglue.size.y - 14.0)
	_flyer.draw.connect(_draw_flyer)
	add_child(_flyer)


## Las obras de esa carpeta. Solo se leen las que hagan falta.
func look_in(folder: String, biomes: Dictionary) -> void:
	_folder = folder
	_biomes = biomes
	_entries.clear()
	var times := {}
	if not folder.is_empty() and DirAccess.dir_exists_absolute(folder):
		for file in DirAccess.get_files_at(folder):
			if file.get_extension() == WorkFile.EXTENSION:
				times[folder.path_join(file)] = FileAccess.get_modified_time(folder.path_join(file))
	var paths := times.keys()
	paths.sort_custom(func(a: String, b: String) -> bool: return times[a] > times[b] or times[a] == times[b] and a > b)
	_unread = PackedStringArray(paths)
	_read_up_to(1)
	_classics.clear()
	if not folder.is_empty():
		for file in DirAccess.get_files_at(CLASSICS):
			var entry: Entry = _read(CLASSICS.path_join(file)) if file.get_extension() == WorkFile.EXTENSION else null
			if entry != null:
				entry.is_classic = true
				_classics.append(entry)
	if has_works():
		_picture_of(_first())
	changed.emit()


func has_works() -> bool:
	return not _entries.is_empty() or not _classics.is_empty()


## La última, para la tapa; si no hay ninguna propia, la que trae la app. null si no tiene miniatura.
func front() -> Texture2D:
	return _first().texture if has_works() else null


func _first() -> Entry:
	return _classics[0] if _entries.is_empty() else _entries[0]


## Esa obra se acaba de guardar otra vez.
func renew(path: String) -> void:
	if not is_open:
		look_in(_folder, _biomes)
		return
	for entry in _entries:
		var file: WorkFile = WorkFile.read(path, true) if entry.path == path else null
		if file != null:
			entry.head = file.head
			entry.view = file.view
			entry.texture = null


func open(from: Vector2) -> void:
	_from = from
	is_open = true
	visible = true
	mouse_filter = MOUSE_FILTER_STOP
	_flight = Flight.NONE
	_opening = 0.0
	_behind.visible = true
	_book.visible = true
	_flyer.visible = false
	_is_down = false
	_show_page(0, 1.0)
	_turning = 1.0


## Lo arrancado se borra aquí, cuando ya no se puede volver a pegar.
func close() -> void:
	if not is_open:
		return
	is_open = false
	mouse_filter = MOUSE_FILTER_IGNORE
	_drop()
	_reglue.visible = false
	if not _torn.is_empty():
		for entry in _torn:
			discard.call(entry.path)
		_torn.clear()
		look_in(_folder, _biomes)


## El lienzo ya tiene la obra elegida o, si no se ha podido abrir, sigue como estaba.
func arrive(opened: bool) -> void:
	_flown = 0.0
	if not opened:
		_flight = Flight.BACK
		return
	close()
	_book.visible = false
	_flight = Flight.WAITING


## `is_drawing`: al lienzo aún le faltan trazos por enseñar.
func update(delta: float, is_drawing: bool) -> void:
	if not visible:
		return
	_opening = lerpf(_opening, 1.0 if is_open else 0.0, 1.0 - exp(-delta / OPEN_TIME))
	_turning = minf(_turning + delta / TURN_TIME, 1.0)
	_place()
	_load_one()
	if _is_down and _pressed != null and not _spent:
		_held += delta
		if _held >= HOLD:
			_spent = true
			if _pressed.entry.is_classic:
				_pressed.no = 1.0
			else:
				_lift(_pressed)
	for picture in _pictures:
		_animate(picture, delta)
	if _flight != Flight.NONE:
		_fly(delta, is_drawing)
	elif not is_open and _opening < 0.02:
		visible = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_EXIT_TREE:
		close()


## Con papelera, a la papelera; si falla, la obra se queda donde está y vuelve a salir en el cuaderno. Donde el sistema no
## tiene (Android, iOS), se borra. `to_trash` recibe la ruta y devuelve un Error.
static func throw_away(path: String, has_trash: bool, to_trash: Callable) -> void:
	if has_trash:
		if to_trash.call(ProjectSettings.globalize_path(path)) != OK:
			push_warning("No se ha podido llevar a la papelera: %s" % path.get_file())
	else:
		DirAccess.remove_absolute(path)


## El día en que se guardó, dicho como lo diría cualquiera. Los dos, en segundos y en hora local.
static func day_name(saved: int, now: int) -> String:
	var days := floori(now / 86400.0) - floori(saved / 86400.0)
	if days <= 0:
		return "hoy"
	if days == 1:
		return "ayer"
	var date := Time.get_datetime_dict_from_unix_time(saved)
	if days < 7:
		return WEEKDAYS[date.weekday]
	var day := "%d %s" % [date.day, MONTHS[date.month - 1]]
	return day if date.year == Time.get_datetime_dict_from_unix_time(now).year else "%s %d" % [day, date.year]


# --- Las obras --------------------------------------------------------------------------


## Las dañadas no están.
func _read_up_to(count: int) -> void:
	var at := 0
	while _entries.size() < count and at < _unread.size():
		var entry := _read(_unread[at])
		if entry != null:
			_entries.append(entry)
		at += 1
	_unread = _unread.slice(at)


## null si está dañada.
static func _read(path: String) -> Entry:
	var file: WorkFile = WorkFile.read(path, true)
	if file == null:
		return null
	var entry := Entry.new()
	entry.path = path
	entry.head = file.head
	entry.view = file.view
	return entry


static func _picture_of(entry: Entry) -> void:
	var image := Image.new()
	if entry.texture == null and not entry.view.is_empty() and image.load_webp_from_buffer(entry.view) == OK:
		image.generate_mipmaps()
		entry.texture = ImageTexture.create_from_image(image)


## Una por fotograma: abrir el cuaderno no da tirones.
func _load_one() -> void:
	for picture in _pictures:
		if picture.entry.texture == null and not picture.entry.view.is_empty():
			_picture_of(picture.entry)
			if picture.entry.texture == null:
				picture.entry.view = []
			picture.queue_redraw()
			return


# --- Las hojas --------------------------------------------------------------------------


## Los sitios de una doble hoja: posición, tamaño y giro. En la primera, la última obra va en grande.
static func slots(page: int) -> Array:
	var all := []
	if page == 0:
		all = [[Vector2(46, 46), LARGE, -1.2], [Vector2(44, 340), SMALL, 1.6], [Vector2(262, 346), SMALL, -1.8]]
	for left: float in ([546.0] if page == 0 else [44.0, 546.0]):
		for i in 6:
			all.append([Vector2(left + 218.0 * (i % 2), 46.0 + 168.0 * (i / 2)), SMALL, ((i * 2 + 1) % 3 - 1) * 1.6])
	return all


static func first_of(page: int) -> int:
	return 0 if page == 0 else 9 + 12 * (page - 1)


## Los de la hoja de las que trae la app: de arriba abajo y de izquierda a derecha. Una sola va centrada en la suya.
static func classic_slots(count: int) -> Array:
	if count == 1:
		return [[Vector2(46, 158), LARGE, 0.0]]
	return [[Vector2(46, 34), LARGE, 0.0], [Vector2(46, 306), LARGE, 0.0], [Vector2(550, 34), LARGE, 0.0], [Vector2(550, 306), LARGE, 0.0]]


func has_next() -> bool:
	return not _on_classics() and (_entries.size() > first_of(_page + 1) or not _classics.is_empty())


## Es la última hoja, la que va detrás de las propias.
func _on_classics() -> bool:
	return _entries.size() <= first_of(_page)


func _show_page(page: int, way: float) -> void:
	_drop()
	_hovered = null
	_pressed = null
	_page = page
	_turned = way
	_turning = 0.0
	_read_up_to(first_of(page + 1) + 1)
	for picture in _pictures:
		picture.queue_free()
	_pictures.clear()
	var classics := _on_classics()
	var places := classic_slots(_classics.size()) if classics else slots(page)
	var first := 0 if classics else first_of(page)
	var entries := _classics if classics else _entries
	var bias: int = Time.get_time_zone_from_system().bias * 60
	for i in places.size():
		var at := first + i
		if at >= entries.size():
			break
		var picture := Picture.new()
		picture.entry = entries[at]
		picture.box = Rect2(-0.5 * places[i][1], places[i][1])
		picture.home = places[i][0] + 0.5 * places[i][1]
		picture.tilt = deg_to_rad(places[i][2])
		picture.tape = TAPES[at % TAPES.size()]
		picture.gone = 1.0 if picture.entry.torn else 0.0
		picture.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		var label := "%s · %s" % [picture.entry.head.get("title", ""), picture.entry.head.get("author", "")]
		if not classics:
			label = day_name(int(picture.entry.head.get("saved", 0)) + bias, int(Time.get_unix_time_from_system()) + bias)
		picture.draw.connect(_draw_picture.bind(picture, label))
		var biome := SceneLibrary.wearing(str(picture.entry.head.get("biome", "")), _biomes.values())
		if biome != null:
			var unit := 15.0 if places[i][1] == SMALL else 21.0
			picture.creature = Creature.new()
			picture.creature.setup(biome, unit)
			picture.creature.position = picture.creature.centred(_sticker_of(picture))
			picture.add_child(picture.creature)
		_glued.add_child(picture)
		_pictures.append(picture)
	_corners.queue_redraw()


func _place() -> void:
	var fit := minf((size.x - 2.0 * MARGIN.x) / BOOK.x, (size.y - 2.0 * MARGIN.y) / BOOK.y)
	var shown := smoothstep(0.0, 1.0, _opening)
	_book.scale = Vector2.ONE * fit * lerpf(0.09, 1.0, shown)
	_book.rotation = 0.15 * (1.0 - shown)
	var center := _from.lerp(0.5 * size, shown)
	_book.position = center - (0.5 * BOOK * _book.scale).rotated(_book.rotation)
	_book.modulate.a = smoothstep(0.0, 0.35, _opening)
	_behind.material.set_shader_parameter("shown", _opening)
	_glued.position.x = 26.0 * _turned * (1.0 - _turning)
	_glued.modulate.a = _turning


func _animate(picture: Picture, delta: float) -> void:
	var raised := 1.0 if picture == _lifted else (0.35 if picture == _hovered and _lifted == null else 0.0)
	picture.lift = lerpf(picture.lift, raised, 1.0 - exp(-14.0 * delta))
	picture.gone = move_toward(picture.gone, 1.0 if picture.entry.torn else 0.0, delta / 0.35)
	picture.no = maxf(picture.no - delta / NO_TIME, 0.0)
	var fall := picture.gone * picture.gone
	picture.rotation = lerpf(picture.tilt, -0.05, picture.lift) + 0.4 * fall + 0.07 * picture.no * sin(26.0 * picture.no)
	picture.scale = Vector2.ONE * (1.0 + 0.07 * picture.lift)
	picture.position = picture.home + Vector2(30.0 * fall, 380.0 * fall - 9.0 * picture.lift)
	picture.modulate.a = 1.0 - picture.gone
	picture.visible = picture.gone < 1.0 and not (picture == _flying and _flight != Flight.NONE)
	picture.z_index = 1 if picture.lift > 0.05 else 0
	if picture.creature != null:
		picture.creature.awake = lerpf(picture.creature.awake, 1.0 if raised > 0.0 else 0.0, 1.0 - exp(-10.0 * delta))
		picture.creature.animate(delta)


# --- Dibujo -----------------------------------------------------------------------------


func _dress(button: Button, text: String, tint: Color, action: Callable) -> void:
	button.text = text
	button.flat = true
	button.focus_mode = FOCUS_NONE
	button.visible = false
	for style in ["normal", "pressed", "hover", "hover_pressed"]:
		button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		button.add_theme_color_override(state, INK)
	button.add_theme_font_override("font", font)
	button.add_theme_font_size_override("font_size", 16)
	button.size = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16) + Vector2(34.0, 18.0)
	button.z_index = 2
	button.pressed.connect(action)
	var sheet := PaperSheet.new()
	sheet.margins = Vector2.ZERO
	sheet.radius = 14.0
	sheet.size = button.size
	sheet.self_modulate = tint
	button.add_child(sheet)
	_book.add_child(button)


func _draw_paper() -> void:
	for i in 6: # Sombra blanda
		_paper.draw_rect(Rect2(Vector2(-10.0 + 3.0 * i, 4.0 + 3.0 * i), BOOK + Vector2(20.0 - 6.0 * i, 8.0 - 4.0 * i)), Color(0.05, 0.02, 0.08, 0.07))
	for left: float in [0.0, BOOK.x - PAGE]:
		var page := Rect2(left, 0.0, PAGE, BOOK.y)
		var edge := PaperSheet.cut(page, 13.0, left + 1.0)
		_paper.draw_colored_polygon(edge, SHEET)
		_paper.draw_texture_rect(_dots, page.grow(-14.0), true)
		edge.append(edge[0])
		_paper.draw_polyline(edge, INK, 2.0, true)
	for i in 12: # La espiral
		var y := 40.0 + i * 45.0
		var ring := PackedVector2Array()
		for k in 13:
			var a := PI + k / 12.0 * PI
			ring.append(Vector2(0.5 * BOOK.x + 17.0 * cos(a), y + 7.0 * sin(a)))
		for side in [-17.0, 17.0]:
			_paper.draw_circle(Vector2(0.5 * BOOK.x + side, y), 3.6, Color(INK, 0.75), true, -1.0, true)
		_paper.draw_polyline(ring, INK, 5.0, true)
		_paper.draw_polyline(ring, Color("d9cdb8"), 2.0, true)


func _draw_corners() -> void:
	for way: float in [-1.0, 1.0]:
		if way < 0.0 and _page == 0 or way > 0.0 and not has_next():
			continue
		var x := 2.0 if way < 0.0 else BOOK.x - 2.0
		var tip := Vector2(x, BOOK.y - 2.0)
		var up := tip - Vector2(0.0, FOLD)
		var along := tip - Vector2(way * FOLD, 0.0)
		var turned := Vector2(along.x + 5.0 * way, up.y + 5.0)
		_corners.draw_colored_polygon(PackedVector2Array([up, tip, along]), Color("e4d3b2"))
		_corners.draw_colored_polygon(PackedVector2Array([up, turned, along]), Color("f4e6c9"))
		_corners.draw_polyline(PackedVector2Array([up, turned, along, up]), INK, 1.8, true)


func _sticker_of(picture: Picture) -> Vector2:
	return picture.box.end + (Vector2(-10.0, -8.0) if picture.box.size == SMALL else Vector2(-16.0, -14.0))


func _draw_picture(picture: Picture, label: String) -> void:
	var box := picture.box
	for i in 4:
		picture.draw_rect(Rect2(box.position + Vector2(-3.0 + i, 1.0 + i), box.size + Vector2(6.0 - 2.0 * i, 6.0 - 2.0 * i)), Color(0.36, 0.24, 0.20, 0.07))
	picture.draw_rect(box, Color.WHITE)
	_draw_view(picture, picture.entry.texture, box.grow(-FRAME), picture.creature)
	picture.draw_rect(box, Color(INK, 0.55), false, 1.3, true)
	if picture.entry.is_classic:
		_draw_mounts(picture, box.grow(3.0))
	else:
		picture.draw_set_transform(Vector2(0.0, box.position.y), -0.05)
		picture.draw_rect(Rect2(-29.0, -9.0, 58.0, 17.0), Color(picture.tape, 0.75))
		picture.draw_set_transform(Vector2.ZERO)
	if picture.creature != null:
		var radius := 1.34 * picture.creature.unit
		var at := _sticker_of(picture)
		picture.draw_circle(at, radius + 2.6, INK, true, -1.0, true)
		picture.draw_circle(at, radius + 1.4, Color.WHITE, true, -1.0, true)
		var body := picture.creature.biome.body
		picture.draw_circle(at, radius - 1.0, body.lerp(Color("2a2150"), 0.72) if picture.creature.night else body.lerp(Color.WHITE, 0.72), true, -1.0, true)
	picture.draw_string(font, Vector2(box.position.x + 4.0, box.end.y + 17.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(INK, 0.74))


## Cantoneras de cartulina: no es un recorte pegado con cinta, está montada para quedarse.
static func _draw_mounts(picture: Picture, box: Rect2) -> void:
	for corner: Vector2 in [Vector2.ZERO, Vector2(1, 0), Vector2.ONE, Vector2(0, 1)]:
		var tip := box.position + corner * box.size
		var way := Vector2.ONE - 2.0 * corner
		var mount := PackedVector2Array([tip, tip + Vector2(way.x * MOUNT, 0.0), tip + Vector2(0.0, way.y * MOUNT)])
		picture.draw_colored_polygon(mount, Color("e4d3b2"))
		mount.append(tip)
		picture.draw_polyline(mount, Color(INK, 0.7), 1.3, true)


## La miniatura llena la caja, recortada si es de una ventana con otra forma.
static func _draw_view(on: CanvasItem, texture: Texture2D, box: Rect2, creature: Creature, fade := 1.0) -> void:
	if texture == null:
		var tone := Color("efe4cd") if creature == null else creature.biome.body.lerp(Color("efe4cd"), 0.6)
		on.draw_rect(box, Color(tone, fade))
		return
	var source := texture.get_size()
	var part := box.size * minf(source.x / box.size.x, source.y / box.size.y)
	on.draw_texture_rect_region(texture, box, Rect2(0.5 * (source - part), part), Color(1.0, 1.0, 1.0, fade))


# --- El lápiz ---------------------------------------------------------------------------


func _gui_input(event: InputEvent) -> void:
	if not is_open or _flight != Flight.NONE:
		return
	if event is InputEventMouseMotion:
		_hovered = _picture_at(event.position)
		if _is_down:
			_farthest = maxf(_farthest, event.position.distance_to(_press_at))
			if _farthest > SLACK:
				_pressed = null
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		_hovered = _picture_at(event.position)
		if event.pressed:
			_is_down = true
			_press_at = event.position
			_farthest = 0.0
			_held = 0.0
			_spent = false
			_pressed = _hovered
		elif _is_down:
			_is_down = false
			if not _spent:
				_release(event.position)
			_pressed = null
			if event.device == InputEvent.DEVICE_ID_EMULATION:
				_hovered = null # Un dedo no se queda flotando


func _release(pos: Vector2) -> void:
	var way := pos - _press_at
	if _farthest > SLACK:
		if absf(way.x) > SWIPE and absf(way.x) > 1.5 * absf(way.y):
			_turn(-signf(way.x))
		return
	if _lifted != null:
		_drop()
		return
	if _pressed != null:
		_choose(_pressed)
		return
	var at := _to_book(pos)
	if not Rect2(Vector2.ZERO, BOOK).has_point(at):
		close()
	elif at.y > BOOK.y - FOLD - 8.0 and (at.x < FOLD + 8.0 or at.x > BOOK.x - FOLD - 8.0):
		_turn(-1.0 if at.x < 0.5 * BOOK.x else 1.0)


func _turn(way: float) -> void:
	if way > 0.0 and has_next() or way < 0.0 and _page > 0:
		_show_page(_page + int(way), way)


func _to_book(pos: Vector2) -> Vector2:
	return _book.transform.affine_inverse() * pos


func _picture_at(pos: Vector2) -> Picture:
	var at := _to_book(pos)
	for picture in _pictures:
		if not picture.entry.torn and picture.box.grow(4.0).has_point((at - picture.home).rotated(-picture.tilt)):
			return picture
	return null


func _lift(picture: Picture) -> void:
	_lifted = picture
	var under := picture.home + Vector2(0.0, 0.5 * picture.box.size.y + 12.0)
	_tear.position = Vector2(under.x - 0.5 * _tear.size.x, minf(under.y, BOOK.y - _tear.size.y - 8.0))
	_tear.visible = true


func _drop() -> void:
	_lifted = null
	_tear.visible = false


func _on_tear() -> void:
	if _lifted == null:
		return
	_lifted.entry.torn = true
	_torn.append(_lifted.entry)
	_drop()
	_reglue.visible = true


func _on_reglue() -> void:
	_torn.pop_back().torn = false
	_reglue.visible = not _torn.is_empty()


# --- Hacia el lienzo --------------------------------------------------------------------


func _choose(picture: Picture) -> void:
	_picture_of(picture.entry)
	_flying = picture
	_flown = 0.0
	_flight = Flight.GOING
	_flyer.visible = true
	_flyer.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS


func _fly(delta: float, is_drawing: bool) -> void:
	_flown += delta
	match _flight:
		Flight.GOING:
			if _flown >= FLY_TIME:
				_flown = FLY_TIME
				_flyer.queue_redraw()
				work_chosen.emit(_flying.entry.path)
		Flight.WAITING:
			mouse_filter = MOUSE_FILTER_IGNORE # Debajo ya se puede pintar
			if _flown >= SETTLE.x and (not is_drawing or _flown >= SETTLE.y):
				_flight = Flight.FADING
				_flown = 0.0
		Flight.FADING:
			if _flown >= FADE_TIME:
				_flight = Flight.NONE
				_flyer.visible = false
				visible = false
		Flight.BACK:
			if _flown >= FLY_TIME:
				_flight = Flight.NONE
				_flyer.visible = false
				_flying.no = 1.0
	_flyer.queue_redraw()


func _draw_flyer() -> void:
	if _flying == null or _flight == Flight.NONE:
		return
	var grown := 1.0
	if _flight == Flight.GOING:
		grown = smoothstep(0.0, 1.0, _flown / FLY_TIME)
	elif _flight == Flight.BACK:
		grown = 1.0 - smoothstep(0.0, 1.0, _flown / FLY_TIME)
	var fade := 1.0 - _flown / FADE_TIME if _flight == Flight.FADING else 1.0
	var place := landing(_flying.entry.head, size)
	var area := _flying.box.size * _book.scale.x
	var box := area.lerp(place, grown)
	_flyer.draw_set_transform((_book.transform * _flying.home).lerp(0.5 * size, grown), _flying.tilt * (1.0 - grown))
	var frame := FRAME * (1.0 - grown)
	_draw_beyond(_flying.entry.texture, box, fade * smoothstep(0.75, 1.0, grown))
	_flyer.draw_rect(Rect2(-0.5 * box, box), Color(1.0, 1.0, 1.0, fade if frame > 0.0 else 0.0))
	_draw_view(_flyer, _flying.entry.texture, Rect2(-0.5 * box, box).grow(-frame), _flying.creature, fade)


## Al llegar, lo que la miniatura no tapa de una ventana con otra forma: sus bordes, estirados. Debajo se está cambiando el lienzo.
func _draw_beyond(texture: Texture2D, box: Vector2, shown: float) -> void:
	if texture == null or shown <= 0.0:
		return
	var source := texture.get_size()
	for axis in 2:
		var gap := 0.5 * (size[axis] - box[axis])
		if gap < 0.5:
			continue
		for far: bool in [false, true]:
			var strip := Rect2(-0.5 * box, box)
			strip.position[axis] = 0.5 * box[axis] if far else -0.5 * box[axis] - gap
			strip.size[axis] = gap
			var edge := Rect2(Vector2.ZERO, source)
			edge.position[axis] = source[axis] - 1.0 if far else 0.0
			edge.size[axis] = 1.0
			_flyer.draw_texture_rect_region(texture, strip, edge, Color(1.0, 1.0, 1.0, shown))


## Lo que medirá la miniatura de una obra sobre su lienzo, ya abierta en una ventana de `window`.
static func landing(head: Dictionary, window: Vector2) -> Vector2:
	if not head.has("canvas"):
		return window
	var canvas := Work.canvas_of(head)
	var room := Work.room_of(head)
	return WorkCover.framed(canvas, room) * Painting.zoom_for(canvas, room, window)
