extends Control
## Portada: un panorama ilustrado que va del día a la noche, con las criaturas de los biomas dormidas en su sitio.
## Al tocar una, el dibujo se acerca, una mancha de agua deja ver su lienzo y ella vuela a la barra. Desde el toque
## ya se puede pintar.
##
## Las láminas las pinta tools/bake_art.py; aquí solo se mueven, con paralaje. Todo se dibuja en `_stage`, en
## unidades del dibujo (el suelo, anclado abajo) y sin HDR, para que los colores salgan como en papel.

signal chosen(biome: SceneLibrary.Biome)
signal departed(biome: SceneLibrary.Biome) ## La elegida echa a volar: es el momento de enseñar la barra
signal landed(clock: float)
signal sound_pressed
signal book_pressed

const SceneLibrary := preload("res://scripts/scene_library.gd")
const Papers := preload("res://scripts/papers.gd")
const Creature := preload("res://ui/creature.gd")
const PaperSheet := preload("res://ui/paper_sheet.gd")
const IconButton := preload("res://ui/icon_button.gd")

const ART := "res://art/cover/"
const HEIGHT := 900.0 # Del dibujo, sin el cielo que sobra
const MIN_WIDTH := 1250.0
const CENTER_X := 0.487 # Del título
# Con quién se mueve cada lámina: paralaje.
const DEPTH := {"sky": 0.15, "far": 0.35, "mid": 0.6, "near": 1.0, "front": 1.6}
const PARALLAX := Vector2(12.0, 6.0)
# Sitio de cada criatura: x (del ancho), y (o distancia al suelo, si es negativa), tamaño y profundidad.
const CAST := {
	"cloud": [0.100, 372.0, 82.0, 0.35],
	"sun": [0.278, 566.0, 86.0, 0.45],
	"snail": [0.150, -28.0, 76.0, 1.0],
	"popcorn": [0.362, -38.0, 74.0, 1.0],
	"star": [0.604, 452.0, 62.0, 1.0],
	"jelly": [0.662, 690.0, 72.0, 1.0],
	"flame": [0.790, -28.0, 72.0, 1.0],
	"cat": [0.906, 462.0, 64.0, 1.0],
}
# Dónde acaba por abajo cada dibujo, y su centro, en su tamaño: el nombre va siempre justo debajo, sin tocarlo. El del sol,
# en la colina que lo tapa; el del gato, bajo el cuerpo y no bajo la cola.
const FEET := {
	"cloud": Vector2(0.02, 0.55), "sun": Vector2(0.02, 0.56), "snail": Vector2(0.12, 0.74), "popcorn": Vector2(0.0, 0.99),
	"star": Vector2(0.0, 0.74), "jelly": Vector2(0.0, 0.94), "flame": Vector2(0.0, 0.87), "cat": Vector2(0.03, 0.97),
	"flower": Vector2(0.0, 0.98),
}
const TAG_GAP := 7.0
const TAG_RISE := 44.0 # De la línea del nombre al borde de arriba de su papelito, y al de abajo
const TAG_DROP := 14.0
const MEADOW: Array[float] = [0.485, 0.045, 0.555, 0.965, 0.245, 0.725, 0.425, 0.855] # Las flores, por el prado
const STRINGS := [["c8325a", "ff8fb0"], ["e8622f", "ffb27a"], ["d99a1c", "ffe08a"], ["4f9a4a", "8df0c4"], ["3f6fb8", "8fc8ff"]]
const NOTES := 12
const DAY_MOTES := 13 # Vilanos; el resto, luciérnagas
const MOTES := 34

const GRAVITY := 14.0
const PEEK_PAUSE := Vector2(0.8, 2.2) # s, al azar
const PEEK_TIME := 1.9
const DEPART := 0.90 # s desde el toque
const FLIGHT_TIME := 0.60
const LEAVE_TIME := 1.75
const OPEN_TIME := 0.35
const LANDING_UNIT := 21.0 # px: el tamaño de la criatura en la barra
const SOUND_SIZE := Vector2(148.0, 44.0) # px
const SOUND_EDGE := 20.0
# El cuaderno, en la otra esquina: alto y estrecho, para que la C del título tenga aire también en 4:3.
const BOOK_SIZE := Vector2(84.0, 72.0)
const BOOK_EDGE := 16.0
const BOOK_VIEW := Rect2(10.0, 9.0, 64.0, 36.0)
const CREAM := Color(0.975, 0.945, 0.865, 0.88) # Sobre el blanco de PaperSheet: deja pasar algo de cielo

@export var font: Font

## Una criatura en su sitio.
class Actor:
	var biome: SceneLibrary.Biome
	var spot: Array
	var seed_value := randf() * 9.0
	var place := Vector2.ZERO # En reposo, con el paralaje
	var at := Vector2.ZERO # Donde se la ve
	var awake := 0.0
	var joy := 0.0
	var hop := 0.0
	var speed := 0.0
	var startled := false
	var glow := Sprite2D.new()
	var creature := Creature.new()
	var tag := Node2D.new()
	var snores: Array[Sprite2D] = [Sprite2D.new(), Sprite2D.new()]

var _actors: Array[Actor] = []
var _width := 1700.0 # Del dibujo
var _top := 0.0 # Cielo de más
var _scale := 1.0 # px por unidad
var _look := Vector2.ZERO # px
var _parallax := Vector2.ZERO
var _clock := 0.0
var _hovered: Actor
var _pressed: Actor
var _peeking: Actor # Sin nadie cerca, cada poco una abre un ojo
var _peek_left := 1.4
var _leaving: Actor
var _leave_time := 0.0
var _flight_from := Vector2.ZERO
var _flight_unit := 1.0
var _shown := 1.0

var _info: Dictionary
var _tags: Dictionary
var _tag_sheet: Texture2D = load(ART + "tags.webp")
var _stage := SubViewport.new()
var _screen := ColorRect.new()
var _view := Node2D.new()
var _sheets := {}
var _staff := Node2D.new()
var _thread := Node2D.new()
var _signs := Node2D.new() # Los nombres, por delante de colinas y criaturas
var _motes := Node2D.new()
var _title := Node2D.new()
var _letters: Array[Sprite2D] = []
var _halos: Array[Sprite2D] = []
var _lifts := PackedFloat32Array()
var _grain := TextureRect.new()
var _sound := IconButton.new()
var _sound_name := Label.new()
var _book := IconButton.new()
var _book_view := TextureRect.new()
var _flyer: Creature
var _string_amp := PackedFloat32Array([0, 0, 0, 0, 0])
var _string_at := PackedFloat32Array([0, 0, 0, 0, 0])
var _string_side := PackedFloat32Array([0, 0, 0, 0, 0])
var _soft := GradientTexture2D.new()


func _ready() -> void:
	resized.connect(_arrange)
	mouse_exited.connect(func() -> void: _hovered = null)


func setup(biomes: Array[SceneLibrary.Biome]) -> void:
	_info = (load(ART + "cover.json") as JSON).data
	_tags = (load(ART + "tags.json") as JSON).data
	_soft.gradient = Gradient.new()
	_soft.gradient.colors = PackedColorArray([Color.WHITE, Color(1, 1, 1, 0)])
	_soft.fill = GradientTexture2D.FILL_RADIAL
	_soft.fill_from = Vector2(0.5, 0.5)
	_soft.fill_to = Vector2(1.0, 0.5)
	_soft.width = 128
	_soft.height = 128
	_stage.disable_3d = true
	_stage.use_hdr_2d = false
	_stage.gui_disable_input = true
	_stage.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	add_child(_stage)
	_stage.add_child(_view)
	for sheet: String in DEPTH:
		var node := Sprite2D.new()
		node.centered = false
		node.texture = load(ART + sheet + ".webp")
		_sheets[sheet] = node
	var far_cast := Node2D.new()
	var near_cast := Node2D.new()
	for node: Node2D in [_sheets.sky, _staff, _sheets.far, far_cast, _sheets.mid, _sheets.near, _thread, near_cast, _signs,
			_motes, _sheets.front, _title]:
		_view.add_child(node)
	var free := 0
	for biome in biomes:
		var actor := Actor.new()
		actor.biome = biome
		var taken := _actors.any(func(other: Actor) -> bool: return other.biome.creature == biome.creature)
		if CAST.has(biome.creature) and not taken:
			actor.spot = CAST[biome.creature]
		else:
			var x := MEADOW[free] if free < MEADOW.size() else fposmod(0.09 + 0.618 * free, 1.0) * 0.9 + 0.05
			actor.spot = [x, 42.0 if free % 2 else 6.0, 54.0, 1.0]
			free += 1
		_cast(actor, far_cast if actor.spot[3] < 1.0 else near_cast)
	_build_title()
	_staff.draw.connect(_draw_staff)
	_thread.draw.connect(_draw_thread)
	_motes.draw.connect(_draw_motes)
	_grain.texture = load(ART + "paper.png")
	_grain.stretch_mode = TextureRect.STRETCH_TILE
	_grain.material = ShaderMaterial.new()
	_grain.material.shader = preload("res://shaders/cover_paper.gdshader")
	_stage.add_child(_grain)
	_screen.material = ShaderMaterial.new()
	_screen.material.shader = preload("res://shaders/cover.gdshader")
	_screen.material.set_shader_parameter("stage", _stage.get_texture())
	Papers.dress_noise(_screen.material)
	_screen.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_screen)
	_build_sound()
	_build_book()
	_arrange()


## Nadie ha elegido todavía.
func is_waiting() -> bool:
	return visible and _leaving == null


## Desde dónde se extiende el bioma elegido.
func takeoff() -> Vector2:
	return global_position + _to_screen(_leaving.at)


## Vuelve la portada, sobre el dibujo, que ya está guardado.
func open() -> void:
	_leaving = null
	_hovered = null
	_pressed = null
	_leave_time = 0.0
	_shown = 0.0
	visible = true
	mouse_filter = MOUSE_FILTER_STOP
	for actor in _actors:
		actor.creature.visible = true
	_stage.render_target_update_mode = SubViewport.UPDATE_ALWAYS


## Se quita de golpe: lo que hay encima ya la tapa.
func close() -> void:
	visible = false
	_stage.render_target_update_mode = SubViewport.UPDATE_DISABLED


## El botón del cuaderno, con la última obra en la tapa. Sin ninguna, no está.
func show_book(has_works: bool, front: Texture2D) -> void:
	_book.visible = has_works
	_book_view.texture = front
	_book_view.queue_redraw()


## Dónde está, para que el cuaderno salga de él.
func book_center() -> Vector2:
	return _book.global_position + 0.5 * BOOK_SIZE


## `target` es el centro del sitio de la elegida en la barra.
func update(delta: float, target: Vector2) -> void:
	if not visible or _actors.is_empty():
		return
	_clock += delta
	_shown = minf(_shown + delta / OPEN_TIME, 1.0)
	var aim := Vector2.ZERO if _leaving != null else -(_look / size - Vector2.ONE * 0.5) * 2.0
	_parallax = _parallax.lerp(aim, 1.0 - exp(-3.0 * delta))
	_peek(delta)
	for actor in _actors:
		_act(actor, delta)
	_place_view()
	_float_title(delta)
	for drawing in [_staff, _thread, _motes]:
		drawing.queue_redraw()
	if _leaving != null:
		_leave(delta, target)
	_screen.material.set_shader_parameter("fade", _shown)
	_sound.modulate.a = _shown * (1.0 - smoothstep(0.0, 0.3, _leave_time))
	_sound.visible = _sound.modulate.a > 0.0
	_sound.mouse_filter = MOUSE_FILTER_STOP if _leaving == null else MOUSE_FILTER_IGNORE
	_book.modulate.a = _sound.modulate.a
	_book.mouse_filter = _sound.mouse_filter
	_book.scale = _book.scale.lerp(Vector2.ONE * (1.05 if _book.is_hovered() else 1.0), 1.0 - exp(-14.0 * delta))


# --- Montaje ------------------------------------------------------------------------


func _cast(actor: Actor, layer: Node2D) -> void:
	_actors.append(actor)
	actor.creature.setup(actor.biome, actor.spot[2])
	actor.glow.texture = _soft
	actor.glow.scale = Vector2.ONE * actor.spot[2] * 4.2 / _soft.width
	if actor.creature.night:
		actor.glow.material = CanvasItemMaterial.new()
		actor.glow.material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	actor.tag.draw.connect(_draw_tag.bind(actor))
	for node: Node2D in [actor.glow, actor.creature] + actor.snores:
		layer.add_child(node)
	_signs.add_child(actor.tag)
	for snore in actor.snores:
		snore.texture = load(ART + "z.png")


func _build_title() -> void:
	var sheet: Texture2D = load(ART + "title.webp")
	var title: Dictionary = _info.title
	var cell: Vector2 = Vector2(title.cell[0], title.cell[1]) * _info.px
	for i in title.letters.size():
		var letter: Dictionary = title.letters[i]
		var halo := Sprite2D.new()
		halo.texture = _soft
		halo.visible = letter.night
		halo.scale = Vector2.ONE * (240.0 if letter.moon else 124.0) / _soft.width
		_title.add_child(halo)
		_halos.append(halo)
	for i in title.letters.size():
		var letter: Dictionary = title.letters[i]
		var sprite := Sprite2D.new()
		sprite.texture = sheet
		sprite.region_enabled = true
		sprite.region_rect = Rect2(Vector2(i % 5, i / 5) * cell, cell)
		sprite.centered = false
		sprite.offset = Vector2(letter.x - letter.mid, -title.base) * _info.px
		_title.add_child(sprite)
		_letters.append(sprite)
	_lifts.resize(_letters.size())


## Entrar en silencio: el mismo botón que en la barra, arriba a la derecha, sobre un papelito de noche.
func _build_sound() -> void:
	_sound.size = SOUND_SIZE
	_sound.night = 1.0
	_sound.icon_shift = -0.5 * SOUND_SIZE.x + 28.0
	_sound.pressed.connect(sound_pressed.emit)
	var sheet := PaperSheet.new()
	sheet.margins = Vector2.ZERO
	sheet.radius = 18.0
	sheet.night = 1.0
	sheet.size = SOUND_SIZE
	_sound_name.position.x = 50.0
	_sound_name.size = Vector2(SOUND_SIZE.x - 60.0, SOUND_SIZE.y)
	_sound_name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_sound_name.mouse_filter = MOUSE_FILTER_IGNORE
	_sound_name.add_theme_font_override("font", font)
	_sound_name.add_theme_font_size_override("font_size", 14)
	_sound_name.add_theme_color_override("font_color", PaperSheet.ink_at(1.0))
	_sound.add_child(sheet)
	_sound.add_child(_sound_name)
	add_child(_sound)
	show_muted(false)


func _build_book() -> void:
	_book.size = BOOK_SIZE
	_book.pivot_offset = 0.5 * BOOK_SIZE
	_book.visible = false
	_book.pressed.connect(book_pressed.emit)
	var sheet := PaperSheet.new()
	sheet.margins = Vector2.ZERO
	sheet.radius = 15.0
	sheet.seed_value = 3.0
	sheet.size = BOOK_SIZE
	sheet.self_modulate = CREAM
	_book_view.position = BOOK_VIEW.position
	_book_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_book_view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_book_view.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_book_view.size = BOOK_VIEW.size
	_book_view.mouse_filter = MOUSE_FILTER_IGNORE
	_book_view.draw.connect(func() -> void:
			_book_view.draw_rect(Rect2(Vector2.ZERO, BOOK_VIEW.size), Color(Creature.INK, 0.8), false, 1.4, true))
	var title := Label.new()
	title.text = "Cuaderno"
	title.position.y = BOOK_VIEW.end.y + 1.0
	title.size = Vector2(BOOK_SIZE.x, BOOK_SIZE.y - title.position.y - 3.0)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.mouse_filter = MOUSE_FILTER_IGNORE
	title.add_theme_font_override("font", font)
	title.add_theme_font_size_override("font_size", 13)
	title.add_theme_color_override("font_color", PaperSheet.ink_at(0.0))
	for part: Control in [sheet, _book_view, title]:
		_book.add_child(part)
	add_child(_book)


func show_muted(muted: bool) -> void:
	_sound.icon_kind = IconButton.Icon.MUTED if muted else IconButton.Icon.SOUND
	_sound_name.text = "En silencio" if muted else "Con sonido"


func _arrange() -> void:
	if _actors.is_empty() or size.x < 1.0 or size.y < 1.0:
		return
	_stage.size = size.ceil()
	_screen.size = size
	_screen.material.set_shader_parameter("size", size)
	_grain.size = size
	_width = maxf(MIN_WIDTH, HEIGHT * size.x / size.y)
	_scale = size.x / _width
	_top = size.y / _scale - HEIGHT
	_look = 0.5 * size
	_sound.position = Vector2(size.x - SOUND_SIZE.x - SOUND_EDGE, SOUND_EDGE)
	_book.position = Vector2.ONE * BOOK_EDGE


# --- Cada fotograma --------------------------------------------------------------------


func _place_view() -> void:
	var zoom := 1.0
	var fixed := Vector2.ZERO
	if _leaving != null:
		var near := smoothstep(0.25, 1.35, _leave_time)
		zoom = 1.0 + 1.7 * near * near
		fixed = _leaving.place
	_view.scale = Vector2.ONE * _scale * zoom
	_view.position = (Vector2(0.0, _top) + fixed * (1.0 - zoom)) * _scale
	for sheet: String in _sheets:
		var node: Sprite2D = _sheets[sheet]
		var rows: Array = _info.layers[sheet]
		var stretch := Vector2(_width / _info.width, 1.0)
		var y: float = rows[0]
		if sheet == "sky" and _top > _info.sky: # En una pantalla muy alta, el cielo se estira
			stretch.y = (rows[1] + _top + _info.margin) / (rows[1] - rows[0])
			y = -_top - _info.margin
		node.scale = stretch / _info.px
		node.position = Vector2(-_info.margin * stretch.x, y) + _parallax * PARALLAX * DEPTH[sheet]


func _to_screen(at: Vector2) -> Vector2:
	return _view.position + at * _view.scale


func _to_drawing(pos: Vector2) -> Vector2:
	return pos / _scale - Vector2(0.0, _top)


## Altura del prado en una fracción del ancho.
func _ground(x: float) -> float:
	var at: float = clampf(x, 0.0, 1.0) * (_info.near.size() - 1)
	return lerpf(_info.near[int(at)], _info.near[mini(int(at) + 1, _info.near.size() - 1)], fposmod(at, 1.0))


func _act(actor: Actor, delta: float) -> void:
	var spot := actor.spot
	var kind := actor.biome.creature
	var y: float = spot[1] if spot[1] > 100.0 else _ground(spot[0]) + spot[1]
	actor.place = Vector2(spot[0] * _width, y) + _parallax * spot[3] * Vector2(12.0, 6.0)
	var noticed := actor == _hovered or actor == _leaving
	var target := 1.0 if noticed else (0.62 if actor == _peeking else 0.0)
	if noticed and actor.awake < 0.4 and not actor.startled:
		actor.speed = 3.2
		actor.startled = true
	if target == 0.0:
		actor.startled = false
	actor.awake = lerpf(actor.awake, target, 1.0 - exp(-delta * (11.0 if target > 0.0 else 4.0)))
	actor.joy = lerpf(actor.joy, 1.0 if actor == _leaving else (0.6 if actor == _hovered else 0.0), 1.0 - exp(-8.0 * delta))
	var step := minf(delta, 0.05)
	actor.hop += actor.speed * step
	actor.speed -= GRAVITY * step
	if actor.hop < 0.0:
		actor.hop = 0.0
		actor.speed = -0.42 * actor.speed if actor.speed < -1.2 else 0.0

	var at := actor.place + _swing(actor)
	if kind in ["cloud", "jelly"]:
		at.y += 6.0 * sin(0.9 * _clock + actor.seed_value)
	if kind == "cloud":
		at += Vector2(10.0 * sin(0.23 * _clock), -10.0 * actor.awake)
	at.y -= 58.0 * actor.awake if kind == "sun" else 34.0 * actor.hop # El sol sale de detrás de la colina
	actor.at = at
	var landing := clampf(-0.12 * actor.speed, 0.0, 1.0) if actor.hop < 0.05 else 0.0
	var creature := actor.creature
	creature.position = at
	creature.awake = actor.awake
	creature.joy = actor.joy
	creature.look = ((_to_drawing(_look) - actor.place) / 120.0).limit_length()
	creature.unit = spot[2] * (1.0 + 0.16 * actor.awake)
	creature.squash = 1.0 + 0.022 * sin(1.25 * _clock + actor.seed_value) - 0.10 * landing + 0.05 * clampf(0.2 * actor.speed, 0.0, 1.0)
	creature.animate(delta)
	var lit := 0.30 + 0.45 * actor.awake if creature.night else 0.55 * actor.awake
	actor.glow.position = at
	actor.glow.modulate = Color(actor.biome.body if creature.night else actor.biome.body.lerp(Color.WHITE, 0.5), lit)
	var calm := 1.0 - smoothstep(0.0, 0.3, _leave_time)
	for i in actor.snores.size():
		var snore := actor.snores[i]
		var u := fposmod(0.22 * _clock + 0.5 * i + actor.seed_value, 1.0)
		snore.visible = actor.awake < 0.35 and _leaving == null
		snore.position = at + Vector2(spot[2] * (0.62 + 0.30 * u) + 5.0 * sin(7.0 * u), -spot[2] * (0.50 + 0.75 * u))
		snore.scale = Vector2.ONE * (9.0 + 8.0 * u) / 40.0
		snore.modulate = Color(Color("e8e0ff"), 0.75 * sin(PI * u)) if creature.night else Color(Color("3a2f45"), 0.62 * sin(PI * u))
	var tag_size := (15.5 + 4.5 * actor.awake) / 20.0
	var feet: Vector2 = FEET[kind] * creature.unit
	actor.tag.position = Vector2(at.x + feet.x, minf(actor.place.y + feet.y + TAG_GAP + TAG_RISE * tag_size, HEIGHT - 30.0))
	actor.tag.rotation = 0.03 * sin(9.0 * actor.seed_value)
	actor.tag.scale = Vector2.ONE * tag_size
	actor.tag.modulate.a = calm


func _swing(actor: Actor) -> Vector2:
	if actor.biome.creature != "star":
		return Vector2.ZERO
	var tilt := sin(0.9 * _clock)
	return Vector2(7.0 * tilt * (1.0 + 1.8 * actor.awake), -absf(2.0 * tilt))


func _peek(delta: float) -> void:
	_peek_left -= delta
	if _hovered != null or _leaving != null:
		_peeking = null
		_peek_left = 1.0
	elif _peek_left <= 0.0:
		_peeking = _actors.pick_random() if _peeking == null else null
		_peek_left = PEEK_TIME if _peeking != null else randf_range(PEEK_PAUSE.x, PEEK_PAUSE.y)


## Las letras flotan, y las que tienen el lápiz cerca se levantan.
func _float_title(delta: float) -> void:
	var fit: float = minf(62.0, 0.0385 * _width) / _info.title.size
	var base := 176.0 - 0.45 * _top
	var pen := _to_drawing(_look)
	_title.modulate.a = 1.0 - smoothstep(0.0, 0.35, _leave_time)
	for i in _letters.size():
		var letter: Dictionary = _info.title.letters[i]
		var x: float = CENTER_X * _width + (letter.mid - CENTER_X * _info.width) * fit
		var close := exp(-pow((pen.x - x) / 46.0, 2.0) - pow((pen.y - base + 40.0) / 80.0, 2.0))
		_lifts[i] = lerpf(_lifts[i], close, 1.0 - exp(-10.0 * delta))
		var at := Vector2(x, base + 3.5 * sin(0.8 * _clock + 0.7 * i) - 13.0 * _lifts[i])
		_letters[i].position = at
		_letters[i].rotation = 0.030 * sin(0.6 * _clock + 1.9 * i) + 0.02 * (i * 7 % 3 - 1)
		_letters[i].scale = Vector2.ONE * fit / _info.px
		_halos[i].position = at - Vector2(0.0, 36.0)
		_halos[i].modulate = Color(Color(letter.color), 0.40 if letter.moon else 0.26)


func _string_y(i: int, x: float) -> float: # El pentagrama ondea; cerca del lápiz, cada cuerda vibra
	var u := x / _width
	var y := 300.0 + 26.0 * sin(u * 7.2 + _clock * 0.22) + 15.0 * sin(u * 15.0 - _clock * 0.31) \
			+ (i - 2) * (11.0 + 5.0 * sin(u * 5.0 + 1.0 + _clock * 0.1)) - 0.25 * _top
	if _string_amp[i] > 0.05:
		y += _string_amp[i] * sin(_clock * (34.0 + 5.0 * i)) * exp(-pow((x - _string_at[i]) / 210.0, 2.0))
	return y


static func _night_at(x: float) -> float:
	return smoothstep(0.40, 0.66, x)


func _draw_staff() -> void:
	var pen := _to_drawing(_look)
	for i in STRINGS.size():
		var y := _string_y(i, pen.x)
		var side := signf(pen.y - y)
		if _string_side[i] != 0.0 and side != _string_side[i] and absf(pen.y - y) < 60.0:
			_string_amp[i] = 8.0
			_string_at[i] = pen.x
		_string_side[i] = side
		_string_amp[i] *= 0.965
		var line := PackedVector2Array()
		var colors := PackedColorArray()
		var x := -20.0
		while x < _width + 34.0:
			var u := x / _width
			line.append(Vector2(x, _string_y(i, x)))
			var color := Color(STRINGS[i][0]).lerp(Color(STRINGS[i][1]), smoothstep(0.42, 0.62, u))
			color.a = 0.15 + 0.50 * clampf(u / 0.10, 0.0, 1.0) + 0.10 * smoothstep(0.42, 0.62, u) - 0.30 * smoothstep(0.62, 1.0, u)
			colors.append(color)
			x += 14.0
		_staff.draw_polyline_colors(line, colors, 3.0 + 0.12 * _string_amp[i], true)
	for i in NOTES: # Notas que viajan por las cuerdas
		var u := fposmod(_chance(i) + _clock * (0.008 + 0.006 * _chance(i + 3)), 1.0)
		var q := i % STRINGS.size()
		var x := lerpf(-20.0, _width + 20.0, u)
		var at := Vector2(x, _string_y(q, x))
		var night := _night_at(u)
		var color := Color(STRINGS[q][0]).lerp(Color(STRINGS[q][1]), night)
		var ink := Creature.INK_NIGHT if night > 0.5 else Creature.INK
		var stem := Color("e8e0ff") if night > 0.5 else Creature.INK
		if night > 0.4:
			_staff.draw_circle(at, 13.0, Color(color, 0.35 * night), true, -1.0, true)
		_staff.draw_set_transform(at, -0.35 + 0.1 * sin(_clock + i), Vector2(1.0, 0.78))
		_staff.draw_circle(Vector2.ZERO, 8.6, ink, true, -1.0, true)
		_staff.draw_circle(Vector2.ZERO, 6.4, color, true, -1.0, true)
		_staff.draw_set_transform(Vector2.ZERO)
		_staff.draw_line(at + Vector2(6.5, -3.0), at + Vector2(7.5, -32.0), stem, 2.4, true)
		if i % 2:
			_staff.draw_polyline(PackedVector2Array([at + Vector2(7.5, -32.0), at + Vector2(10.4, -27.5), at + Vector2(13.0, -23.0),
					at + Vector2(15.0, -15.0)]), stem, 3.0, true)


## El hilo del que cuelga la estrella.
func _draw_thread() -> void:
	for actor in _actors:
		if actor.biome.creature == "star" and actor.creature.visible:
			var from := Vector2(_info.branch[0] * _width / _info.width, _info.branch[1]) + _parallax * PARALLAX
			_thread.draw_line(from, actor.place + _swing(actor) - Vector2(0.0, 0.62 * actor.spot[2]), Color("e9dcff"), 2.0, true)


func _draw_motes() -> void:
	for i in MOTES:
		var day := i < DAY_MOTES
		var u := fposmod(0.5 * _chance(i) + 0.006 * _clock * (1.0 + _chance(i + 5)), 0.5) if day else 0.55 + 0.45 * _chance(i + 0.5)
		var at := Vector2(u * _width + 22.0 * sin(0.4 * _clock + i),
				lerpf(420.0 if day else 560.0, 850.0, _chance(i + 0.7)) + 20.0 * sin(0.55 * _clock + 2.0 * i))
		if day:
			var seen := 0.8 * sin(TAU * u)
			for k in 5:
				var a := 0.55 * k - 2.7
				_motes.draw_line(at, at + 7.0 * Vector2(cos(a + 0.2 * sin(_clock + i)), sin(a)), Color(1.0, 0.99, 0.94, seen), 1.6, true)
			_motes.draw_line(at, at + Vector2(-1.0, 7.0), Color(0.43, 0.33, 0.27, 0.8 * seen), 1.4, true)
		else:
			var glow := pow(0.5 + 0.5 * sin(1.1 * _clock + 1.7 * i), 3.0)
			_motes.draw_texture_rect(_soft, Rect2(at - Vector2.ONE * 15.0, Vector2.ONE * 30.0), false, Color(0.88, 0.94, 0.46, 0.55 * glow))
			_motes.draw_circle(at, 2.6, Color(1.0, 0.95, 0.62, 0.9 * glow), true, -1.0, true)


## El papelito con el nombre: rotulado a mano o, si el bioma no tiene uno, escrito.
func _draw_tag(actor: Actor) -> void:
	var title := actor.biome.title
	if _tags.tags.has(title):
		var cell := Vector2(_tags.cell[0], _tags.cell[1])
		var detail: float = _tag_sheet.get_width() / (cell.x * _tags.columns)
		var at := int(_tags.tags[title].cell)
		var columns := int(_tags.columns)
		actor.tag.draw_texture_rect_region(_tag_sheet, Rect2(Vector2(-0.5 * cell.x, -_tags.base), cell),
				Rect2(Vector2(at % columns, at / columns) * cell * detail, cell * detail))
		return
	var night := 1.0 if actor.creature.night else 0.0
	var letters := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 24)
	var box := Rect2(-0.5 * letters.x - 15.0, -31.0, letters.x + 30.0, 43.0)
	PaperSheet.paint(actor.tag, box, 16.0, actor.seed_value, night)
	actor.tag.draw_string(font, Vector2(-0.5 * letters.x, -1.0), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 24, PaperSheet.ink_at(night))


static func _chance(n: float) -> float:
	return fposmod(sin(n * 127.1 + 311.7) * 43758.5453, 1.0)


# --- Elegir ------------------------------------------------------------------------------


func _leave(delta: float, target: Vector2) -> void:
	var before := _leave_time
	_leave_time += delta
	var open := smoothstep(0.42, 1.65, _leave_time)
	_screen.material.set_shader_parameter("center", _to_screen(_leaving.place))
	_screen.material.set_shader_parameter("reach", 1.35 * size.length() * open * open)
	if before < DEPART and _leave_time >= DEPART:
		_flight_from = _to_screen(_leaving.at)
		_flight_unit = _leaving.creature.unit * _view.scale.x
		_leaving.creature.visible = false
		_flyer = Creature.new()
		_flyer.setup(_leaving.biome, _flight_unit)
		_flyer.take_over(_leaving.creature.clock())
		_flyer.awake = 1.0
		_flyer.joy = 1.0
		_flyer.z_index = 10 # Por encima de la barra
		add_child(_flyer)
		departed.emit(_leaving.biome)
	if _flyer != null:
		var flown := smoothstep(0.0, 1.0, (_leave_time - DEPART) / FLIGHT_TIME)
		_flyer.position = _flight_from.lerp(_flyer.centred(target - global_position), flown) - Vector2(0.0, 0.12 * size.y * sin(PI * flown))
		_flyer.unit = lerpf(_flight_unit, LANDING_UNIT, flown)
		_flyer.animate(delta)
		if flown >= 1.0:
			landed.emit(_flyer.clock())
			_flyer.queue_free()
			_flyer = null
	if _leave_time >= LEAVE_TIME and _flyer == null:
		visible = false
		_screen.material.set_shader_parameter("reach", 0.0)
		_stage.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _gui_input(event: InputEvent) -> void:
	if _leaving != null:
		return
	if event is InputEventMouseMotion:
		_look = event.position
		_hovered = _actor_at(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_look = event.position
		_hovered = _actor_at(event.position)
		if event.pressed:
			_pressed = _hovered
			return
		var picked := _pressed if _pressed == _hovered else null
		_pressed = null
		if picked != null:
			_choose(picked)
		elif event.device == InputEvent.DEVICE_ID_EMULATION:
			_hovered = null # Un dedo no se queda flotando


func _choose(actor: Actor) -> void:
	_leaving = actor
	_hovered = null
	_leave_time = 0.0
	actor.speed = 5.0
	mouse_filter = MOUSE_FILTER_IGNORE # Desde ya se puede pintar
	chosen.emit(actor.biome)


## La criatura o su nombre, que también se puede tocar.
func _actor_at(pos: Vector2) -> Actor:
	var at := _to_drawing(pos)
	var nearest: Actor = null
	var best := 1.0
	for actor in _actors:
		var reach: Vector2 = Vector2(1.15, 1.35) * actor.spot[2]
		var distance: float = ((at - actor.place) / reach).length()
		if Rect2(actor.tag.position - Vector2(60.0, 30.0), Vector2(120.0, 44.0)).has_point(at):
			distance = minf(distance, 0.8)
		if distance < best:
			best = distance
			nearest = actor
	return nearest


## Dónde tocar para elegir un bioma, en pantalla.
func spot_of(biome: SceneLibrary.Biome) -> Vector2:
	for actor in _actors:
		if actor.biome == biome:
			return global_position + _to_screen(actor.at)
	return Vector2.INF
