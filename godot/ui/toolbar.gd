extends "res://ui/hinted_bar.gd"
## Barra inferior: un papel recortado, claro de día y oscuro de noche. Solo muestra el estado y avisa de lo que
## se pulsa. Lo que hace cada botón lo cuenta hint.gd con los textos de aquí. La música tiene cuatro herramientas
## y una gota con el pigmento cargado, que abre la caja de acuarelas (paint_box.gd). Al pintar el paisaje dejan su
## sitio a las herramientas mudas; la gota sigue ahí, con los colores del paisaje. Con los matices, a los tres pinceles
## que se pasan por encima de los trazos, que no llevan color.

signal brush_selected(brush: int)
signal pigment_pressed
signal land_pressed
signal tool_selected(tool: int)
signal paper_pressed
signal mirror_pressed
signal mode_pressed
signal shades_pressed
signal shade_selected(kind: int)
signal erase_pressed
signal undo_pressed
signal redo_pressed
signal clear_pressed
signal play_pressed
signal replay_pressed
signal sound_pressed
signal balance_pressed
signal scenes_pressed
signal touch_start_toggled(enabled: bool)
signal meter_asked ## Se ha mantenido pulsado el contador: es el gesto del medidor (diagnostics.gd)

enum Mode { PAINT, DEFORM, ERASE }

const MODE_NAMES: Array[String] = ["Pintar", "Deformar", "Borrar"]

const IconButton := preload("res://ui/icon_button.gd")
const BeatDot := preload("res://ui/beat_dot.gd")
const Palette := preload("res://scripts/stroke_palette.gd")
const Brushes := preload("res://scripts/brushes.gd")
const SceneCard := preload("res://ui/scene_card.gd")
const PaperSheet := preload("res://ui/paper_sheet.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const LandShape := preload("res://scripts/land_shape.gd")
const Papers := preload("res://scripts/papers.gd")
const Shades := preload("res://scripts/shades.gd")
const Mirror := preload("res://scripts/mirror.gd")

# Lo que se hace con cada cosa, en pocas palabras y sin tecnicismos.
const BRUSH_HINTS: Array[String] = ["los graves; uno largo y bajo lo sostiene todo",
		"un fondo cálido: arriba, un hilo; en el centro, lleno; abajo, la raíz",
		"una melodía; si es corta, se repite", "cascadas de notas; con un color claro, destellos"]
const BOW_HINT := "frota mientras dibujas: la altura es la nota y la presión, su fuerza; luego vuelve en su sitio"
const BLOW_HINT := "sopla mientras dibujas: la altura es la nota y la presión, el aire; luego vuelve en su sitio"
const PLUCK_HINT := "cada toque es una nota y, al arrastrar, suenan las que cruzas; luego vuelven en su sitio"
const PIGMENT_HINTS: Array[String] = ["tierras, notas firmes; toca para abrir la caja", "cuerpo, notas cálidas; toca para abrir la caja",
		"luces, notas que brillan; toca para abrir la caja"]
const LAND_PIGMENT_HINT := "suaves, para que la música se vea; toca para abrir la caja"
const TOOL_HINTS: Array[String] = ["una aguada libre", "pasadas anchas y suaves", "dibuja la cima y se rellena sola",
		"arrastra y crece", "dibuja un contorno y se rellena solo", "para bocetar y perfilar; la goma lo borra por partes"]
const TOOL_ICONS: Array[IconButton.Icon] = [IconButton.Icon.BLOT, IconButton.Icon.SKY, IconButton.Icon.HILL, IconButton.Icon.GRASS, IconButton.Icon.FIGURE,
		IconButton.Icon.GRAPHITE]
const MODE_HINTS: Array[String] = ["empuja lo pintado; un toque corto o el clic derecho lo apaga o lo enciende", "un toque en un trazo lo apaga o lo enciende; pulsa aquí para volver a pintar",
		"toca para volver a pintar"]
const SHADE_HINTS: Array[String] = ["pásala por encima de un trazo: lo moja y le da espacio", "pásalo por encima de un trazo: se repite y se aleja",
		"pásala por encima de un trazo: tiembla y se despeina"]
## Por simetría, en el orden de Mirror.FOLDS.
const MIRROR_HINTS: Array[String] = ["lo que pintes se queda como lo pintas", "lo que pintes se repite al otro lado",
		"lo que pintes se repite a los lados, arriba y abajo", "lo que pintes gira en seis pétalos", "lo que pintes gira en ocho pétalos"]
const DROP_SIZES: Array[float] = [21.0, 30.0, 36.0] # px de la gota, según la punta cargada
const CREATURE_ZOOM := 0.72

const METER_HOLD := 1.5 # s
const RECOLOR_TIME := 0.5

@onready var _instrument_label: Label = %InstrumentLabel
@onready var _pigment_button: IconButton = %PigmentButton
@onready var _land_button: IconButton = %LandButton
@onready var _paper_button: IconButton = %PaperButton
@onready var _mirror_button: IconButton = %MirrorButton
@onready var _mode_button: IconButton = %ModeButton
@onready var _shades_button: IconButton = %ShadesButton
@onready var _erase_button: IconButton = %EraseButton
@onready var _undo_button: IconButton = %UndoButton
@onready var _redo_button: IconButton = %RedoButton
@onready var _clear_button: IconButton = %ClearButton
@onready var _play_button: IconButton = %PlayButton
@onready var _replay_button: IconButton = %ReplayButton
@onready var _sound_button: IconButton = %SoundButton
@onready var _balance_button: IconButton = %BalanceButton
@onready var _scenes_button: IconButton = %ScenesButton
@onready var _beat_dot: BeatDot = %BeatDot
@onready var _count_label: Label = %CountLabel

var _night := 0.0
var _light := Palette.box(Palette.OWN[0]) # Los pigmentos del bioma, de noche y en papel
var _ink := Palette.box(Palette.OWN_INK[0], true)
var _land := Papers.at(0).land # Los del paisaje en este fondo
var _on_land := false
var _on_shades := false
var _shade := 0
var _tool := 0
var _land_pigment := LandShape.NATURAL_COLOR[0]
var _brush := 0
var _touches: Array[Brushes.Touch] = [Brushes.Touch.LOOP, Brushes.Touch.LOOP, Brushes.Touch.LOOP, Brushes.Touch.LOOP] # El de cada herramienta
var _pigments: Array[int] = Brushes.HOME_PIGMENT.duplicate() # El de cada herramienta
var _alert: Tween
var _hold: Tween # Lo que falta para pedir el medidor
var _recolor: Tween
var _awaiting := false
var _creature: SceneCard # La del bioma que suena: es el botón de la tira


func _ready() -> void:
	_fill(%Swatches, 4, func(swatch: IconButton, id: int) -> void:
			swatch.mark = Brushes.MEDIUM[id]
			swatch.icon_size = 34.0
			swatch.pressed.connect(brush_selected.emit.bind(id)))
	_pigment_button.pressed.connect(pigment_pressed.emit)
	_fill(%Tools, TOOL_ICONS.size(), func(tool: IconButton, id: int) -> void:
			tool.icon_kind = TOOL_ICONS[id]
			_explain(tool, LandShape.TITLES[id], TOOL_HINTS[id])
			tool.pressed.connect(tool_selected.emit.bind(id)))
	_fill(%Shades, Shades.COUNT, func(brush: IconButton, kind: int) -> void:
			brush.icon_kind = IconButton.Icon.WATER + kind as IconButton.Icon
			brush.icon_size = 30.0
			_explain(brush, Shades.TITLES[kind], SHADE_HINTS[kind])
			brush.pressed.connect(shade_selected.emit.bind(kind)))
	_land_button.pressed.connect(land_pressed.emit)
	_paper_button.pressed.connect(paper_pressed.emit)
	_mirror_button.pressed.connect(mirror_pressed.emit)
	_mode_button.pressed.connect(mode_pressed.emit)
	_shades_button.pressed.connect(shades_pressed.emit)
	_erase_button.pressed.connect(erase_pressed.emit)
	_undo_button.pressed.connect(undo_pressed.emit)
	_redo_button.pressed.connect(redo_pressed.emit)
	_clear_button.pressed.connect(clear_pressed.emit)
	_play_button.pressed.connect(play_pressed.emit)
	_replay_button.pressed.connect(replay_pressed.emit)
	_sound_button.pressed.connect(sound_pressed.emit)
	_balance_button.pressed.connect(balance_pressed.emit)
	_scenes_button.pressed.connect(scenes_pressed.emit)
	%TouchButton.toggled.connect(func(on: bool) -> void:
			_explain_touch(on)
			touch_start_toggled.emit(on))
	_count_label.gui_input.connect(_on_count_input)
	_explain(_paper_button, "Fondo", "cambia de papel o de cielo; la música sigue igual")
	_explain(_balance_button, "Equilibrio", "da más o menos voz a cada instrumento, o guarda tu música")
	_explain(_replay_button, "Volver a ver", "tu pieza se pinta sola, con su música; ahí se guarda en vídeo")
	_explain(_undo_button, "Deshacer", "vuelve un paso atrás, también después de Limpiar")
	_explain(_redo_button, "Rehacer", "devuelve lo que acabas de deshacer")
	_explain(_scenes_button, "Biomas", "toca la criatura activa para otra melodía")
	_explain_touch(true)
	show_mode(Mode.PAINT)
	show_land(false)
	show_shades(false, 0)
	show_mirror(1)
	show_muted(false)
	_wear()


func _on_count_input(event: InputEvent) -> void:
	if event is not InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT: # El dedo llega también como ratón
		return
	if _hold != null:
		_hold.kill()
	if event.pressed:
		_hold = create_tween()
		_hold.tween_interval(METER_HOLD)
		_hold.tween_callback(meter_asked.emit)


## Llena un grupo de botones en el que solo se elige uno.
func _fill(row: HBoxContainer, count: int, dress: Callable) -> void:
	var group := ButtonGroup.new()
	for id in count:
		var button := IconButton.new()
		button.custom_minimum_size = Vector2(40, 42)
		button.toggle_mode = true
		button.button_group = group
		row.add_child(button)
		button.button_pressed = id == 0
		dress.call(button, id)


func _explain_touch(on: bool) -> void:
	_explain(%TouchButton, "Al tocar", "el trazo suena nada más apoyar el lápiz" if on else "apagado: el trazo suena al levantar el lápiz")


func _show_name() -> void:
	if _on_shades:
		_instrument_label.text = Shades.TITLES[_shade]
	else:
		_instrument_label.text = LandShape.TITLES[_tool] if _on_land else _brush_title(_brush)


func _brush_title(brush: int) -> String:
	var by_night := _night > 0.5
	var title := (Brushes.NIGHT_TITLES if by_night else Brushes.TITLES)[brush]
	match _touches[brush]:
		Brushes.Touch.BOW:
			title += " · soplo" if Brushes.blows(brush) else " · arco"
		Brushes.Touch.PLUCK: # Los puntos y las gotas
			title += " · sueltos" if by_night else " · sueltas"
	return title


func _explain_brushes() -> void:
	for id in BRUSH_HINTS.size():
		var hint: String = {Brushes.Touch.BOW: BLOW_HINT if Brushes.blows(id) else BOW_HINT, Brushes.Touch.PLUCK: PLUCK_HINT}.get(_touches[id], BRUSH_HINTS[id])
		_explain(%Swatches.get_child(id), _brush_title(id), hint)


## La herramienta en uso, el pigmento que recuerda cada una y su punta: la gota es tan grande como ella. Con el
## toque de arco, un hilo la cruza; con el de gotas sueltas, la acompañan otras dos. `touches`, el de cada una.
func show_brush(brush: int, pigments: Array[int], nib: Brushes.Nib, touches: Array[Brushes.Touch]) -> void:
	_touches = touches.duplicate()
	_explain_brushes()
	_pigment_button.is_strung = touches[brush] == Brushes.Touch.BOW
	_pigment_button.is_loose = touches[brush] == Brushes.Touch.PLUCK
	_pigment_button.icon_size = DROP_SIZES[nib]
	_brush = brush
	_pigments = pigments.duplicate()
	_mark(%Swatches, brush)
	_tint_brushes()
	_show_name()


## Lo mismo en el paisaje: la herramienta muda, su color y su punta; -1 si no tiene.
func show_tool(tool: int, pigment: int, nib: int) -> void:
	_pigment_button.is_strung = false
	_pigment_button.is_loose = false
	_pigment_button.icon_size = DROP_SIZES[nib if nib >= 0 else Brushes.Nib.NORMAL]
	_tool = tool
	_land_pigment = pigment
	_mark(%Tools, tool)
	_tint_brushes()
	_show_name()


## Marca uno del grupo y desmarca los demás: sin señal, el grupo no lo hace solo.
func _mark(row: HBoxContainer, id: int) -> void:
	for button: IconButton in row.get_children():
		button.set_pressed_no_signal(button.get_index() == id)


func show_paints_open(open: bool) -> void:
	_pigment_button.set_pressed_no_signal(open)


func show_balance_open(open: bool) -> void:
	_balance_button.set_pressed_no_signal(open)


func balance_button_center() -> Vector2:
	return _balance_button.get_global_rect().get_center()


## Lo que lleva hecho la canción que se guarda, también con la hoja cerrada; -1 si no hay ninguna.
func show_saving(progress: float) -> void:
	_balance_button.progress = progress


func announce_saved(file: String) -> void:
	if file.is_empty():
		_announce("No se ha podido guardar", "prueba en otra carpeta", _balance_button)
	else:
		_announce("Música guardada", file, _balance_button)


func pigment_button_center() -> Vector2:
	return _pigment_button.get_global_rect().get_center()


func _tint_brushes() -> void:
	for id in _pigments.size():
		%Swatches.get_child(id).tint = _color_of(_pigments[id])
	_pigment_button.tint = _loaded_color()
	_explain(_pigment_button, "Color", LAND_PIGMENT_HINT if _on_land else PIGMENT_HINTS[Palette.row_of(_pigments[_brush])])


## El color de la gota: el que lleva la herramienta en uso.
func _loaded_color() -> Color:
	return Papers.swatch(_land[_land_pigment], _night) if _on_land else _color_of(_pigments[_brush])


func show_mode(mode: Mode) -> void:
	_mode_button.set_pressed_no_signal(mode == Mode.DEFORM)
	_explain(_mode_button, "Deformar", MODE_HINTS[mode] if mode <= Mode.DEFORM else MODE_HINTS[Mode.PAINT])
	_erase_button.set_pressed_no_signal(mode == Mode.ERASE)


## Se pinta el paisaje mudo o la música.
func show_land(on: bool) -> void:
	_on_land = on
	_show_row()
	_tint_brushes()
	_land_button.set_pressed_no_signal(on)
	if on:
		_explain(_land_button, "Volver a la música", "los trazos vuelven a sonar")
	else:
		_explain(_land_button, "Paisaje", "pinta el fondo en silencio, por debajo de la música")
	_explain(_clear_button, "Limpiar", "borra el paisaje; la música se queda" if on else "borra los trazos con sus matices; el paisaje se queda")
	_show_name()


## Se pintan matices sobre los trazos, y con cuál.
func show_shades(on: bool, shade: int) -> void:
	_on_shades = on
	_shade = shade
	_show_row()
	_mark(%Shades, shade)
	_shades_button.set_pressed_no_signal(on)
	if on:
		_explain(_shades_button, "Volver a pintar", "los matices se quedan en sus trazos")
		_explain(_erase_button, "Goma", "quita solo %s; el trazo se queda" % _named(shade))
	else:
		_explain(_shades_button, "Matices", "agua, eco y brisa para los trazos que ya has pintado")
		_explain(_erase_button, "Goma", "frota para borrar y aprieta para abarcar más; o da la vuelta al lápiz")
	_show_name()


func _named(shade: int) -> String:
	return ["el agua", "el eco", "la brisa"][shade]


## Los pinceles que tocan: los de la música, los del paisaje o los de los matices.
func _show_row() -> void:
	%Swatches.visible = not _on_land and not _on_shades
	%Tools.visible = _on_land
	%Shades.visible = _on_shades
	_pigment_button.visible = not _on_shades
	%TouchButton.visible = not _on_land # El paisaje no suena, y su sitio hace falta


func show_papers_open(open: bool) -> void:
	_paper_button.set_pressed_no_signal(open)


## La piel de la barra: 0 papel, 1 noche. `land` son los colores del paisaje en el fondo actual.
func show_night(night: float, land: PackedColorArray) -> void:
	if night == _night and land == _land:
		return
	_night = night
	_land = land
	_wear()


func _wear() -> void:
	%Sheet.night = _night
	_beat_dot.night = _night
	var ink := PaperSheet.ink_at(_night)
	for button: IconButton in find_children("*", "Button", true, false):
		button.night = _night
	for label: Label in [_instrument_label, _count_label]:
		label.add_theme_color_override("font_color", Color(ink, 0.78))
	for i in range(1, 6):
		get_node("Row/Separator%d/Line" % i).color = Color(ink, 0.28)
	_explain_brushes()
	_show_name()
	if _recolor == null or not _recolor.is_running():
		_tint_brushes()


## Un pigmento en la piel actual: tinta o luz.
func _color_of(id: int) -> Color:
	return _ink[id].lerp(_light[id], _night)


## Los colores de la escena que suena, con una transición.
func show_palette(light: PackedColorArray, ink: PackedColorArray) -> void:
	_light = light
	_ink = ink
	if _recolor != null:
		_recolor.kill() # Otra escena entró antes de terminar
	_recolor = create_tween().set_parallel()
	for button: IconButton in %Swatches.get_children() + [_pigment_button]:
		var from := button.tint
		_recolor.tween_method(func(t: float) -> void:
				var to := _loaded_color() if button == _pigment_button else _color_of(_pigments[button.get_index()])
				button.tint = from.lerp(to, t), 0.0, 1.0, RECOLOR_TIME)


func show_scenes_open(open: bool) -> void:
	_scenes_button.set_pressed_no_signal(open)


## Punto que late mientras una escena espera al compás; transparente si no hay ninguna.
func show_queued_scene(color: Color, pulse: float) -> void:
	_scenes_button.badge = Color(color, color.a * (0.35 + 0.65 * pulse))


## La criatura del bioma que suena, despierta, hace de botón de la tira.
func show_creature(biome: SceneLibrary.Biome) -> void:
	if _creature != null:
		if _creature.biome == biome:
			return
		_creature.queue_free()
	_creature = SceneCard.new()
	_creature.setup(biome, null)
	_creature.set_zoom(CREATURE_ZOOM)
	_creature.is_active = true
	_creature.show_behind_parent = true # El aviso de la cola va por encima
	_scenes_button.add_child(_creature)
	_creature.celebrate()


## Un saltito: ha entrado otra sección de la pieza.
func cheer() -> void:
	if _creature != null and not _awaiting:
		_creature.celebrate()


## `beat_phase` como en scene_card.gd.
func animate(delta: float, beat_phase: float) -> void:
	if _creature == null:
		return
	_creature.fade = 0.0 if _awaiting else 1.0
	_creature.position = 0.5 * (_scenes_button.size - _creature.size)
	_creature.hovered = _scenes_button.is_hovered()
	_creature.pressed = _scenes_button.button_pressed and _scenes_button.is_hovered() and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	_creature.animate(delta, beat_phase, 0.0)


## Su sitio está vacío: viene volando desde la portada.
func await_creature() -> void:
	_awaiting = true


func land_creature(clock: float) -> void:
	_awaiting = false
	if _creature != null:
		_creature.take_over(clock)
		_creature.celebrate()


func scenes_button_center() -> Vector2:
	return _scenes_button.get_global_rect().get_center()


## `waiting`: todavía no ha empezado, porque espera a Play o al primer trazo.
func show_playing(playing: bool, waiting: bool) -> void:
	_play_button.icon_kind = IconButton.Icon.PAUSE if playing else IconButton.Icon.PLAY
	if playing:
		_explain(_play_button, "Pausa", "la música espera; puedes seguir pintando")
	elif waiting:
		_explain(_play_button, "Música", "empieza al tocar aquí o con tu primer trazo")
	else:
		_explain(_play_button, "Reanudar", "la música sigue donde estaba")


func show_muted(muted: bool) -> void:
	_sound_button.icon_kind = IconButton.Icon.MUTED if muted else IconButton.Icon.SOUND
	_sound_button.set_pressed_no_signal(muted)
	if muted:
		_explain(_sound_button, "En silencio", "el dibujo sigue vivo; toca para volver a oírlo")
	else:
		_explain(_sound_button, "Sonido", "toca para quedarte en silencio; el dibujo sigue vivo")


func show_stroke_count(count: int, maximum: int, layers: int, max_layers: int) -> void:
	_count_label.text = "1 trazo" if count == 1 else "%d trazos" % count
	_explain(_count_label, "Trazos", "los cercanos de una herramienta suenan juntos: %d de %d grupos. Caben %d"
			% [layers, max_layers, maximum])


func show_shape_count(count: int, maximum: int, lines: bool) -> void:
	var word := "línea" if lines else "forma"
	_count_label.text = "1 " + word if count == 1 else "%d %ss" % [count, word]
	_explain(_count_label, "Paisaje", "las %ss no suenan. Caben %d" % [word, maximum])


func show_can_undo(can_undo: bool, can_redo: bool, can_clear: bool) -> void:
	_undo_button.disabled = not can_undo
	_redo_button.disabled = not can_redo
	_clear_button.disabled = not can_clear


func show_can_replay(can_replay: bool) -> void:
	_replay_button.disabled = not can_replay


func show_pulse(pulse: float) -> void:
	_beat_dot.pulse = pulse


## Aviso de que no caben más.
func flash_count() -> void:
	if _alert != null:
		_alert.kill()
	_count_label.modulate = Color(1.0, 0.35, 0.25)
	_alert = create_tween()
	_alert.tween_property(_count_label, "modulate", Color.WHITE, 0.6)


## Un matiz ha pasado por donde no había nada que tocar.
func announce_missed(shade: int, lifting: bool) -> void:
	_announce(Shades.TITLES[shade], "aquí no hay nada que quitar" if lifting else "se pinta encima de un trazo", %Shades.get_child(shade))


## La simetría de lo próximo que se pinte: el botón la lleva dibujada y pasa a la siguiente.
func show_mirror(fold: int) -> void:
	var place := Mirror.FOLDS.find(fold)
	_mirror_button.icon_kind = IconButton.Icon.MIRROR_1 + place as IconButton.Icon
	_mirror_button.set_pressed_no_signal(fold > 1)
	if fold > 1:
		var next := Mirror.FOLDS[(place + 1) % Mirror.FOLDS.size()]
		_explain(_mirror_button, "Simetría %dx" % fold, "%s; toca para %s" % [MIRROR_HINTS[place], "pasar a %dx" % next if next > 1 else "quitarla"])
	else:
		_explain(_mirror_button, "Simetría", "repite en espejo lo que pintes; lo ya pintado no cambia")


func announce_mirror(fold: int) -> void:
	_announce("Simetría %dx" % fold if fold > 1 else "Sin simetría", MIRROR_HINTS[Mirror.FOLDS.find(fold)], _mirror_button)


## Lo que se acaba de limpiar, para decirlo junto al botón.
func announce_cleared(land: bool, other_left: bool) -> void:
	var left := ("Deshacer lo devuelve; otro toque se lleva también los trazos" if land
			else "Deshacer los devuelve; otro toque se lleva también el paisaje")
	_announce("Paisaje borrado" if land else "Trazos borrados",
			left if other_left else "el lienzo queda en blanco; Deshacer lo devuelve", _clear_button)
