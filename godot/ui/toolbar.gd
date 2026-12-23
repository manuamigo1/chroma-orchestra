extends PanelContainer
## Barra inferior. Solo muestra el estado y avisa de lo que se pulsa.

signal pattern_selected(id: int)
signal mode_pressed
signal vortex_pressed
signal undo_pressed
signal clear_pressed
signal play_pressed
signal touch_start_toggled(enabled: bool)

enum Mode { PAINT, DEFORM, VORTEX }

const MODE_NAMES: Array[String] = ["Pintar", "Deformar", "Remolino"]

const IconButton := preload("res://ui/icon_button.gd")
const BeatDot := preload("res://ui/beat_dot.gd")
const Palette := preload("res://scripts/stroke_palette.gd")

@onready var _instrument_label: Label = %InstrumentLabel
@onready var _mode_button: Button = %ModeButton
@onready var _vortex_button: IconButton = %VortexButton
@onready var _undo_button: IconButton = %UndoButton
@onready var _clear_button: IconButton = %ClearButton
@onready var _play_button: IconButton = %PlayButton
@onready var _beat_dot: BeatDot = %BeatDot
@onready var _count_label: Label = %CountLabel


func _ready() -> void:
	var group := ButtonGroup.new()
	for id in Palette.NAMES.size():
		var swatch := IconButton.new()
		swatch.custom_minimum_size = Vector2(34, 36)
		swatch.flat = true
		swatch.focus_mode = Control.FOCUS_NONE
		swatch.toggle_mode = true
		swatch.button_group = group
		swatch.tint = Palette.FLAME[id]
		swatch.tooltip_text = Palette.NAMES[id]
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
	_undo_button.pressed.connect(undo_pressed.emit)
	_clear_button.pressed.connect(clear_pressed.emit)
	_play_button.pressed.connect(play_pressed.emit)
	%TouchButton.toggled.connect(touch_start_toggled.emit)


func _show_instrument(id: int) -> void:
	_instrument_label.text = Palette.NAMES[id]


func show_mode(mode: Mode) -> void:
	_mode_button.text = MODE_NAMES[mode]
	_vortex_button.set_pressed_no_signal(mode == Mode.VORTEX)


func show_playing(playing: bool) -> void:
	_play_button.icon_kind = IconButton.Icon.PAUSE if playing else IconButton.Icon.PLAY
	_play_button.tooltip_text = "Pausa" if playing else "Reanudar"


func show_stroke_count(count: int, maximum: int, layers: int, max_layers: int) -> void:
	_count_label.text = "1 trazo" if count == 1 else "%d trazos" % count
	_count_label.tooltip_text = ("Capas de audio: %d/%d\nLos trazos cercanos del mismo color comparten capa. Caben %d trazos."
			% [layers, max_layers, maximum])


func show_vortex_count(count: int, maximum: int) -> void:
	_count_label.text = "%d/%d" % [count, maximum]
	_count_label.tooltip_text = "Remolinos"


func show_can_undo(can_undo: bool) -> void:
	_undo_button.disabled = not can_undo
	_clear_button.disabled = not can_undo


func show_pulse(pulse: float) -> void:
	_beat_dot.pulse = pulse


## Aviso de que no caben más trazos o remolinos.
func flash_count() -> void:
	_count_label.modulate = Color(1.0, 0.45, 0.35)
	create_tween().tween_property(_count_label, "modulate", Color.WHITE, 0.6)
