extends PanelContainer
## Barra inferior: un papel recortado, claro de día y oscuro de noche. Solo muestra el estado y avisa de lo que
## se pulsa. Lo que hace cada botón lo cuenta hint.gd con los textos de aquí. Al pintar el paisaje, los
## materiales de la música dejan su sitio a las herramientas mudas y a sus colores.

signal pattern_selected(id: int)
signal land_pressed
signal tool_selected(tool: int)
signal drop_selected(color: int)
signal paper_pressed
signal mode_pressed
signal vortex_pressed
signal erase_pressed
signal undo_pressed
signal clear_pressed
signal play_pressed
signal scenes_pressed
signal touch_start_toggled(enabled: bool)

enum Mode { PAINT, DEFORM, VORTEX, ERASE }

const MODE_NAMES: Array[String] = ["Pintar", "Deformar", "Remolino", "Borrar"]

const IconButton := preload("res://ui/icon_button.gd")
const BeatDot := preload("res://ui/beat_dot.gd")
const Palette := preload("res://scripts/stroke_palette.gd")
const SceneCard := preload("res://ui/scene_card.gd")
const PaperSheet := preload("res://ui/paper_sheet.gd")
const SceneLibrary := preload("res://scripts/scene_library.gd")
const LandShape := preload("res://scripts/land_shape.gd")

# Lo que se hace con cada cosa, en pocas palabras y sin tecnicismos.
const INK_HINTS: Array[String] = ["carboncillo para dibujar los graves", "acuarela para dibujar un fondo cálido",
		"plumilla para dibujar cascadas de notas", "lápiz para dibujar una melodía", "gotas para dibujar destellos"]
const LIGHT_HINTS: Array[String] = ["arrastra para dibujar los graves", "arrastra para dibujar un fondo cálido",
		"arrastra para dibujar cascadas de notas", "arrastra para dibujar una melodía", "arrastra para dibujar destellos"]
const TOOL_HINTS: Array[String] = ["una aguada libre", "pasadas anchas y suaves", "dibuja la cima y se rellena sola",
		"arrastra y crece", "dibuja un contorno y se rellena solo"]
const MODE_HINTS: Array[String] = ["toca y empuja con el lápiz lo que has pintado", "empuja los trazos; toca para volver a pintar",
		"toca para volver a pintar", "toca para volver a pintar"]
const CREATURE_ZOOM := 0.72

const RECOLOR_TIME := 0.5

@onready var _instrument_label: Label = %InstrumentLabel
@onready var _land_button: IconButton = %LandButton
@onready var _paper_button: IconButton = %PaperButton
@onready var _mode_button: IconButton = %ModeButton
@onready var _vortex_button: IconButton = %VortexButton
@onready var _erase_button: IconButton = %EraseButton
@onready var _undo_button: IconButton = %UndoButton
@onready var _clear_button: IconButton = %ClearButton
@onready var _play_button: IconButton = %PlayButton
@onready var _scenes_button: IconButton = %ScenesButton
@onready var _beat_dot: BeatDot = %BeatDot
@onready var _count_label: Label = %CountLabel

signal announced

var announcement: Array ## [título, texto] de lo que acaba de pasar
var announced_at: Control
var hovered: Control ## El botón que tiene el lápiz encima, si no se acaba de pulsar

var _night := 0.0
var _light := Palette.OWN[0] # Los colores del bioma, de noche y en papel
var _ink := Palette.OWN_INK[0]
var _mute := PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]) # Los del paisaje en este fondo
var _on_land := false
var _tool := 0
var _role := 0
var _alert: Tween
var _recolor: Tween
var _hints := {} # Control -> [nombre, qué se hace]
var _awaiting := false
var _creature: SceneCard # La del bioma que suena: es el botón de la tira


func _ready() -> void:
	_fill(%Swatches, 5, func(swatch: IconButton, id: int) -> void:
			swatch.mark = id
			swatch.icon_size = 34.0
			swatch.tint = _ink[id]
			swatch.pressed.connect(func() -> void:
					_role = id
					_show_name()
					pattern_selected.emit(id)))
	_fill(%Tools, 5, func(tool: IconButton, id: int) -> void:
			tool.icon_kind = IconButton.Icon.BLOT + id as IconButton.Icon
			_explain(tool, LandShape.TITLES[id], TOOL_HINTS[id])
			tool.pressed.connect(func() -> void:
					_tool = id
					_show_name()
					show_drop(LandShape.NATURAL_COLOR[id])
					tool_selected.emit(id)))
	_fill(%Drops, 4, func(drop: IconButton, id: int) -> void:
			drop.mark = IconButton.DROP
			drop.icon_size = 26.0
			drop.custom_minimum_size.x = 32.0
			_explain(drop, "Color", "los del paisaje son suaves, para que la música se vea")
			drop.pressed.connect(drop_selected.emit.bind(id)))
	_land_button.pressed.connect(land_pressed.emit)
	_paper_button.pressed.connect(paper_pressed.emit)
	_mode_button.pressed.connect(mode_pressed.emit)
	_vortex_button.pressed.connect(vortex_pressed.emit)
	_erase_button.pressed.connect(erase_pressed.emit)
	_undo_button.pressed.connect(undo_pressed.emit)
	_clear_button.pressed.connect(clear_pressed.emit)
	_play_button.pressed.connect(play_pressed.emit)
	_scenes_button.pressed.connect(scenes_pressed.emit)
	%TouchButton.toggled.connect(func(on: bool) -> void:
			_explain_touch(on)
			touch_start_toggled.emit(on))
	_explain(_vortex_button, "Remolino", "toca el lienzo para dejar uno girando; tócalo otra vez para quitarlo")
	_explain(_erase_button, "Goma", "frota para borrar y aprieta para abarcar más; o da la vuelta al lápiz")
	_explain(_paper_button, "Fondo", "cambia de papel o de cielo; la música sigue igual")
	_explain(_undo_button, "Deshacer", "vuelve un paso atrás")
	_explain(_scenes_button, "Biomas", "toca la criatura activa para otra melodía")
	_explain_touch(true)
	show_mode(Mode.PAINT)
	show_land(false)
	_wear()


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


## Nombre y explicación de un botón. La primera vez, también empieza a seguir al lápiz.
func _explain(control: Control, title: String, text: String) -> void:
	if not _hints.has(control):
		control.mouse_entered.connect(func() -> void: hovered = control)
		control.mouse_exited.connect(func() -> void:
				if hovered == control:
					hovered = null)
		if control is Button: # Pulsado, ya no hace falta explicarlo
			control.pressed.connect(func() -> void: hovered = null)
	_hints[control] = [title, text]


func _explain_touch(on: bool) -> void:
	_explain(%TouchButton, "Al tocar", "el trazo suena nada más apoyar el lápiz" if on else "apagado: el trazo suena al levantar el lápiz")


## [nombre, qué se hace] de un botón.
func hint_of(control: Control) -> Array:
	return _hints[control]


func _show_name() -> void:
	_instrument_label.text = LandShape.TITLES[_tool] if _on_land else Palette.NAMES[_role]


func show_mode(mode: Mode) -> void:
	_mode_button.set_pressed_no_signal(mode == Mode.DEFORM)
	_explain(_mode_button, "Deformar", MODE_HINTS[mode] if mode <= Mode.DEFORM else MODE_HINTS[Mode.PAINT])
	_vortex_button.set_pressed_no_signal(mode == Mode.VORTEX)
	_erase_button.set_pressed_no_signal(mode == Mode.ERASE)


## Se pinta el paisaje mudo o la música.
func show_land(on: bool) -> void:
	_on_land = on
	%Swatches.visible = not on
	%Tools.visible = on
	%Drops.visible = on
	_land_button.set_pressed_no_signal(on)
	if on:
		_explain(_land_button, "Volver a la música", "los trazos vuelven a sonar")
	else:
		_explain(_land_button, "Paisaje", "pinta el fondo en silencio, por debajo de la música")
	_explain(_clear_button, "Limpiar", "borra el paisaje; la música se queda" if on else "borra los trazos y sus remolinos; el paisaje se queda")
	_show_name()


func show_drop(id: int) -> void:
	%Drops.get_child(id).set_pressed_no_signal(true)


func show_papers_open(open: bool) -> void:
	_paper_button.set_pressed_no_signal(open)


## La piel de la barra: 0 papel, 1 noche. `mute` son los colores del paisaje en el fondo actual.
func show_night(night: float, mute: PackedColorArray) -> void:
	if night == _night and mute == _mute:
		return
	_night = night
	_mute = mute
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
	for id in _mute.size():
		%Drops.get_child(id).tint = _mute[id].lightened(0.25 * _night)
	for id in 5:
		_explain(%Swatches.get_child(id), Palette.NAMES[id], (LIGHT_HINTS if _night > 0.5 else INK_HINTS)[id])
	if _recolor == null or not _recolor.is_running():
		for id in 5:
			%Swatches.get_child(id).tint = _color_of(id)


## El del instrumento en la piel actual: pigmento o luz.
func _color_of(id: int) -> Color:
	return _ink[id].lerp(_light[id], _night)


## Los colores de la escena que suena, con una transición.
func show_palette(light: PackedColorArray, ink: PackedColorArray) -> void:
	_light = light
	_ink = ink
	if _recolor != null:
		_recolor.kill() # Otra escena entró antes de terminar
	_recolor = create_tween().set_parallel()
	for id in light.size():
		var swatch: IconButton = %Swatches.get_child(id)
		var from := swatch.tint
		_recolor.tween_method(func(t: float) -> void: swatch.tint = from.lerp(_color_of(id), t), 0.0, 1.0, RECOLOR_TIME)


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


func show_stroke_count(count: int, maximum: int, layers: int, max_layers: int) -> void:
	_count_label.text = "1 trazo" if count == 1 else "%d trazos" % count
	_explain(_count_label, "Trazos", "los cercanos del mismo color suenan juntos: %d de %d grupos. Caben %d trazos"
			% [layers, max_layers, maximum])


func show_shape_count(count: int, maximum: int) -> void:
	_count_label.text = "1 forma" if count == 1 else "%d formas" % count
	_explain(_count_label, "Paisaje", "las formas no suenan. Caben %d" % maximum)


func show_vortex_count(count: int, maximum: int) -> void:
	_count_label.text = "%d/%d" % [count, maximum]
	_explain(_count_label, "Remolinos", "caben %d girando a la vez" % maximum)


func show_can_undo(can_undo: bool, can_clear: bool) -> void:
	_undo_button.disabled = not can_undo
	_clear_button.disabled = not can_clear


func show_pulse(pulse: float) -> void:
	_beat_dot.pulse = pulse


## Aviso de que no caben más.
func flash_count() -> void:
	if _alert != null:
		_alert.kill()
	_count_label.modulate = Color(1.0, 0.35, 0.25)
	_alert = create_tween()
	_alert.tween_property(_count_label, "modulate", Color.WHITE, 0.6)


## Lo que se acaba de limpiar, para decirlo junto al botón.
func announce_cleared(land: bool, other_left: bool) -> void:
	var done := "Paisaje borrado" if land else "Trazos borrados"
	announcement = [done, ("toca otra vez y se van también los trazos" if land else "toca otra vez y se va también el paisaje")
			if other_left else "el lienzo está en blanco otra vez"]
	announced_at = _clear_button
	announced.emit()
