extends PanelContainer
## Barra inferior. Solo muestra el estado y avisa de lo que se pulsa. Lo que hace cada botón lo
## cuenta hint.gd con los textos de aquí.

signal pattern_selected(id: int)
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
const SceneLibrary := preload("res://scripts/scene_library.gd")

# Lo que se hace con cada cosa, en pocas palabras y sin tecnicismos.
const INSTRUMENT_HINTS: Array[String] = ["arrastra para dibujar los graves", "arrastra para dibujar un fondo cálido",
		"arrastra para dibujar cascadas de notas", "arrastra para dibujar una melodía", "arrastra para dibujar destellos"]
const MODE_HINTS: Array[String] = ["toca para cambiar a deformar lo pintado", "empuja los trazos; toca para volver a pintar",
		"toca para volver a pintar", "toca para volver a pintar"]
const CREATURE_ZOOM := 0.34

const RECOLOR_TIME := 0.5

@onready var _instrument_label: Label = %InstrumentLabel
@onready var _mode_button: Button = %ModeButton
@onready var _vortex_button: IconButton = %VortexButton
@onready var _erase_button: IconButton = %EraseButton
@onready var _undo_button: IconButton = %UndoButton
@onready var _clear_button: IconButton = %ClearButton
@onready var _play_button: IconButton = %PlayButton
@onready var _scenes_button: IconButton = %ScenesButton
@onready var _beat_dot: BeatDot = %BeatDot
@onready var _count_label: Label = %CountLabel

var hovered: Control ## El botón que tiene el lápiz encima, si no se acaba de pulsar

var _recolor: Tween
var _hints := {} # Control -> [nombre, qué se hace]
var _creature: SceneCard # La del bioma que suena: es el botón de la tira


func _ready() -> void:
	var group := ButtonGroup.new()
	for id in Palette.NAMES.size():
		var swatch := IconButton.new()
		swatch.custom_minimum_size = Vector2(34, 36)
		swatch.flat = true
		swatch.focus_mode = Control.FOCUS_NONE
		swatch.toggle_mode = true
		swatch.button_group = group
		swatch.tint = Palette.OWN[0][id]
		_explain(swatch, Palette.NAMES[id], INSTRUMENT_HINTS[id])
		# Sin el recuadro del tema: el anillo ya marca el elegido.
		for style in ["pressed", "hover", "hover_pressed"]:
			swatch.add_theme_stylebox_override(style, StyleBoxEmpty.new())
		%Swatches.add_child(swatch)
		swatch.button_pressed = id == 0
		swatch.pressed.connect(func() -> void:
				_show_instrument(id)
				pattern_selected.emit(id))
	_show_instrument(0)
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
	_explain(_erase_button, "Goma", "borra un trazo o da la vuelta al lápiz")
	_explain(_undo_button, "Deshacer", "vuelve un paso atrás")
	_explain(_clear_button, "Limpiar", "vacía el lienzo, sin vuelta atrás")
	_explain(_scenes_button, "Biomas", "toca la criatura activa para otra melodía")
	_explain_touch(true)
	show_mode(Mode.PAINT)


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


func _show_instrument(id: int) -> void:
	_instrument_label.text = Palette.NAMES[id]


func show_mode(mode: Mode) -> void:
	_mode_button.text = MODE_NAMES[mode]
	_explain(_mode_button, MODE_NAMES[mode], MODE_HINTS[mode])
	_vortex_button.set_pressed_no_signal(mode == Mode.VORTEX)
	_erase_button.set_pressed_no_signal(mode == Mode.ERASE)


## Los colores de la escena que suena, con una transición.
func show_palette(palette: PackedColorArray) -> void:
	if _recolor != null:
		_recolor.kill() # Otra escena entró antes de terminar
	_recolor = create_tween().set_parallel()
	for id in palette.size():
		_recolor.tween_property(%Swatches.get_child(id), "tint", palette[id], RECOLOR_TIME)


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
	_creature.position = 0.5 * (_scenes_button.size - _creature.size)
	_creature.hovered = _scenes_button.is_hovered()
	_creature.pressed = _scenes_button.button_pressed and _scenes_button.is_hovered() and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	_creature.animate(delta, beat_phase, 0.0)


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


func show_vortex_count(count: int, maximum: int) -> void:
	_count_label.text = "%d/%d" % [count, maximum]
	_explain(_count_label, "Remolinos", "caben %d girando a la vez" % maximum)


func show_can_undo(can_undo: bool, can_clear: bool) -> void:
	_undo_button.disabled = not can_undo
	_clear_button.disabled = not can_clear


func show_pulse(pulse: float) -> void:
	_beat_dot.pulse = pulse


## Aviso de que no caben más trazos o remolinos.
func flash_count() -> void:
	_count_label.modulate = Color(1.0, 0.45, 0.35)
	create_tween().tween_property(_count_label, "modulate", Color.WHITE, 0.6)
