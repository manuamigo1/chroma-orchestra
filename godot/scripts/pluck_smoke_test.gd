extends Control
## Prueba manual del Slice 20a: pulsar cuerdas de arpa y celesta con el lápiz, ajustar el tacto y oír volver lo tocado.
## No es el lienzo: ni guarda, ni tiene goma, ni comparte nada con él salvo stylus_input.gd.

const Bow := preload("res://scripts/bow.gd")
const SLOTS := 128
const HARP := 0 # Capas del motor
const CELESTA := 1
const BACKING: Array[int] = [0, 1] # Cello y viola, en las capas 2 y 3
const ROLES: Array[int] = [2, 4]
const COLOURS: Array[Color] = [Color(0.98, 0.72, 0.32), Color(0.56, 0.86, 1.0)]
const RING_TIME := 0.45 # s que brilla una gota al sonar

## Lo que se ajusta: clave en set_pluck_feel(), nombre, mínimo, máximo y por cuánto se multiplica para enseñarlo.
const KNOBS := [
	["wait", "Espera del ataque: %d ms", 0.0, 0.06, 1000.0],
	["curve", "Curva de presión: %d %% (menos = lo flojo se oye más)", 0.3, 1.5, 100.0],
	["gap", "Entre cuerdas de un barrido: %d ms", 0.004, 0.04, 1000.0],
	["pulse", "Ajuste al pulso al volver: %d %%", 0.0, 1.0, 100.0],
]


## Un gesto ya tocado, tal como lo dio BowTake.
class Drop:
	var slot := 0
	var layer := 0
	var tone := 0
	var section := 0
	var beat := 0.0 ## Donde se tocó
	var settles := false ## Con la música en marcha
	var placed := 0.0 ## Donde vuelve
	var points := PackedFloat32Array()
	var path := PackedVector2Array()
	var notes := PackedFloat32Array() ## list_plucks()


var _layer := HARP
var _tone := 0
var _playing := false
var _scene := 0
var _replace_in := 0.0
var _drops: Array[Drop] = []
var _live: Drop
var _take: RefCounted
var _from := 0 # µs
var _length := 0.0
var _last := Vector2.ZERO
var _usual := {}
var _sliders := {}
var _labels := {}

@onready var _audio: AudioBridge = $AudioBridge
@onready var _stylus: Node = $StylusInput
var _status: Label
var _play_button: Button
var _knobs: Control


func _ready() -> void:
	_usual = _audio.get_pluck_feel()
	_build()
	if not _audio.start_audio():
		_status.text = "Sin salida de audio"
		set_process(false)
		return
	for layer in ROLES.size():
		_audio.add_pluck_layer(layer, ROLES[layer])
	_stylus.sampled.connect(_on_sampled)
	_set_scene(1)


func _process(delta: float) -> void:
	if _live and _stylus.current.is_down: # Con el lápiz quieto también se mide
		_measure(_stylus.current.pressure)
	if not _live and _audio.get_active_scene() != _scene: # Los acordes son otros, y los beats también
		_scene = _audio.get_active_scene()
		_clear()
	if not _live and _replace_in > 0.0:
		_replace_in -= delta
		if _replace_in <= 0.0:
			for drop in _drops:
				_put(drop)
	queue_redraw()


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_pressed() or event.is_echo():
		return
	if event.keycode == KEY_SPACE:
		_toggle_play()
	elif event.keycode == KEY_Z and event.ctrl_pressed:
		_undo()
	elif event.keycode == KEY_TAB:
		_knobs.visible = not _knobs.visible


# --- Tocar


func _on_sampled(sample: Object) -> void:
	if sample.is_down and not _live:
		_begin(sample.pos, sample.pressure)
	elif sample.is_down:
		_length += _last.distance_to(sample.pos)
		_last = sample.pos
		_live.path.append(sample.pos)
		_measure(sample.pressure)
		_audio.move_bow(_height(), sample.pressure, _pan())
	elif _live:
		_finish()


func _begin(at: Vector2, pressure: float) -> void:
	if _drops.size() == SLOTS:
		_audio.clear_bow(_drops.pop_front().slot)
	var used := {}
	for drop in _drops:
		used[drop.slot] = true
	_live = Drop.new()
	while used.has(_live.slot):
		_live.slot += 1
	var place := _audio.get_section_place()
	_live.layer = _layer
	_live.tone = _tone
	_live.section = place.section
	_live.beat = place.beat
	_live.settles = _playing
	_live.path = PackedVector2Array([at])
	_last = at
	_length = 0.0
	_from = Time.get_ticks_usec()
	_audio.lower_bow(_live.slot, _layer, _tone, _height(), pressure, _pan())
	_take = ClassDB.instantiate("BowTake")
	_take.begin(_bpm(), 0.0, _height(), pressure, _pan(), 0.0, _audio.get_pluck_feel().wait)


func _finish() -> void:
	_audio.lift_bow()
	_measure(0.0)
	_live.points = _take.finish()
	_drops.append(_live)
	_put(_live)
	var strengths := PackedStringArray()
	for i in range(2, mini(_live.notes.size(), 4 * 8), 4):
		strengths.append("%d" % roundi(100.0 * _live.notes[i]))
	_status.text = "%d ms · %d notas · fuerza %s · %d de %d gestos" % [
			(Time.get_ticks_usec() - _from) / 1000, _live.notes.size() / 4, " ".join(strengths), _drops.size(), SLOTS]
	_live = null


func _measure(pressure: float) -> void:
	_take.add((Time.get_ticks_usec() - _from) / 1e6, _height(), pressure, _pan(), _length)


func _bpm() -> float:
	return _audio.get_scenes()[_audio.get_active_scene()].bpm


func _height() -> float:
	return clampf(1.0 - _last.y / size.y, 0.0, 1.0)


func _pan() -> float:
	return clampf(2.0 * _last.x / size.x - 1.0, -1.0, 1.0)


## Lo deja en su beat, con el tacto de ahora.
func _put(drop: Drop) -> void:
	drop.placed = _audio.settle_pluck(drop.beat) if drop.settles else drop.beat
	_audio.set_bow(drop.slot, drop.layer, drop.section, drop.placed, drop.tone, drop.points)
	drop.notes = _audio.list_plucks(_audio.get_active_scene(), ROLES[drop.layer], drop.section, drop.placed, drop.tone, drop.points)


func _undo() -> void:
	if _live or _drops.is_empty():
		return
	_audio.clear_bow(_drops.pop_back().slot)


func _clear() -> void:
	while not _live and not _drops.is_empty():
		_undo()


# --- Mandos


func _toggle_play() -> void:
	_playing = not _playing
	_audio.set_playing(_playing)
	_play_button.text = "Pausa" if _playing else "Play"


func _set_scene(id: int) -> void:
	_audio.set_scene(id) # En marcha, entra en el compás siguiente


func _set_backing(on: bool) -> void:
	for i in BACKING.size():
		if on:
			_audio.add_stroke(2 + i, BACKING[i], 0.0)
		else:
			_audio.remove_stroke(2 + i)


func _set_knob(key: String, value: float) -> void:
	_audio.set_pluck_feel({key: value})
	for knob in KNOBS:
		if knob[0] == key:
			_labels[key].text = knob[1] % roundi(value * knob[4])
	_replace_in = 0.15 # No a cada paso del mando: son hasta 128 gestos


func _reset_knobs() -> void:
	for key in _sliders:
		_sliders[key].value = _usual[key]


# --- Pantalla


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.035, 0.04, 0.06))
	var piece: PackedFloat64Array = _audio.get_section_place().piece
	for drop in _drops:
		_draw_drop(drop, piece)
	if _live:
		_draw_path(_live.path, COLOURS[_live.layer], 0.5)
		draw_circle(_last, 5.0 + 20.0 * _stylus.current.pressure, Color(COLOURS[_live.layer], 0.35))


func _draw_drop(drop: Drop, piece: PackedFloat64Array) -> void:
	var colour := COLOURS[drop.layer]
	_draw_path(drop.path, colour, 0.16)
	var bpm: float = _bpm()
	var bow := {section = drop.section, beat = drop.placed, points = drop.points}
	var passes := Bow.since_start(bow, piece, Bow.length(bow) + RING_TIME * bpm / 60.0, true) if _playing else PackedFloat64Array()
	for i in range(0, drop.notes.size(), 4):
		var glow := 0.0
		for started in passes:
			var since := (started - drop.notes[i]) * 60.0 / bpm
			if since >= 0.0 and since < RING_TIME:
				glow = 1.0 - since / RING_TIME
		var at := _along(drop.path, drop.notes[i + 1])
		var radius := 4.0 + 16.0 * drop.notes[i + 2]
		draw_circle(at, radius * (1.0 + 0.5 * glow), Color(colour.lerp(Color.WHITE, 0.6 * glow), 0.45 + 0.55 * glow))


func _draw_path(path: PackedVector2Array, colour: Color, alpha: float) -> void:
	if path.size() > 1:
		draw_polyline(path, Color(colour, alpha), 1.5, true)


func _along(path: PackedVector2Array, place: float) -> Vector2:
	for i in range(1, path.size()):
		var step := path[i - 1].distance_to(path[i])
		if place <= step and step > 0.0:
			return path[i - 1].lerp(path[i], place / step)
		place -= step
	return path[-1]


func _build() -> void:
	var top := HBoxContainer.new()
	top.position = Vector2(12, 12)
	top.add_theme_constant_override("separation", 10)
	add_child(top)
	_play_button = _button(top, "Play", _toggle_play)
	_choice(top, ["Arpa", "Celesta"], func(i: int) -> void: _layer = i)
	_choice(top, ["Color del instrumento", "Tierras", "Cuerpo", "Luces"], func(i: int) -> void: _tone = i)
	_choice(top, ["Brasas", "Alba", "Bruma", "Marea", "Constelación"], _set_scene).select(1)
	var backing := CheckButton.new()
	backing.text = "Cello y viola"
	backing.focus_mode = FOCUS_NONE
	backing.toggled.connect(_set_backing)
	top.add_child(backing)
	_button(top, "Deshacer", _undo)
	_button(top, "Limpiar", _clear)

	# La altura es la de toda la ventana, como en el lienzo: así las cuerdas están igual de juntas. Tab despeja las graves.
	var knobs := GridContainer.new()
	_knobs = knobs
	knobs.mouse_filter = MOUSE_FILTER_IGNORE
	knobs.columns = 2
	knobs.add_theme_constant_override("h_separation", 28)
	add_child(knobs)
	for knob in KNOBS:
		var column := VBoxContainer.new()
		column.mouse_filter = MOUSE_FILTER_IGNORE
		var label := Label.new()
		var slider := HSlider.new()
		slider.custom_minimum_size = Vector2(420, 20)
		slider.focus_mode = FOCUS_NONE
		slider.min_value = knob[2]
		slider.max_value = knob[3]
		slider.step = 0.001
		slider.value = _usual[knob[0]]
		slider.value_changed.connect(func(value: float) -> void: _set_knob(knob[0], value))
		label.text = knob[1] % roundi(slider.value * knob[4])
		column.add_child(label)
		column.add_child(slider)
		knobs.add_child(column)
		_sliders[knob[0]] = slider
		_labels[knob[0]] = label
	_button(knobs, "Valores por defecto", _reset_knobs)
	_status = Label.new()
	_status.text = "Toca o arrastra. Espacio: Play. Ctrl+Z: deshacer. Tab: esconder los mandos."
	knobs.add_child(_status)
	knobs.set_anchors_and_offsets_preset(PRESET_BOTTOM_LEFT, PRESET_MODE_MINSIZE, 12)
	knobs.grow_vertical = GROW_DIRECTION_BEGIN


func _button(to: Container, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = FOCUS_NONE
	button.pressed.connect(action)
	to.add_child(button)
	return button


func _choice(to: Container, names: Array[String], action: Callable) -> OptionButton:
	var choice := OptionButton.new()
	for text in names:
		choice.add_item(text)
	choice.focus_mode = FOCUS_NONE
	choice.item_selected.connect(action)
	to.add_child(choice)
	return choice
