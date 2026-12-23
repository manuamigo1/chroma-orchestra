extends Node2D
## Lienzo del Slice 1c: un trazo luminoso ligado a una capa de audio, que en modo
## Play se deforma con el lápiz.

const StylusInput := preload("res://scripts/stylus_input.gd")
const MusicalStroke := preload("res://scripts/musical_stroke.gd")
const ForceField := preload("res://scripts/force_field.gd")
const ManualForceField := preload("res://scripts/manual_force_field.gd")

enum Mode { DRAW, PLAY }

const BEATS_PER_BAR := 4
const PULSE_DECAY := 4.0 # Por beat

# Sonido del trazo en reposo; los campos suman a partir de aquí.
const REST_CUTOFF := 0.35
const REST_REVERB := 0.15
const REST_EXPRESSION := 0.55

const BEAT_ON := Color(1.0, 0.72, 0.42, 0.95)
const BEAT_OFF := Color(1.0, 1.0, 1.0, 0.16)

@export var stroke_material: ShaderMaterial

var _mode := Mode.DRAW
var _drawing: MusicalStroke # Trazo a medio dibujar
var _stroke: MusicalStroke # Trazo terminado, con su capa de audio
var _manual_field := ManualForceField.new()
var _fields: Array[ForceField] = [_manual_field] # El índice 0 es el gesto manual

# Sin tipo concreto, para que los tests puedan sustituir el puente.
@onready var _audio: Node = $AudioBridge
@onready var _stylus: StylusInput = $StylusInput
@onready var _strokes: Node2D = $Strokes
@onready var _halo: Sprite2D = $Halo
@onready var _mode_button: Button = %ModeButton
@onready var _beat_label: Label = %BeatLabel
@onready var _beat_dots: Array[Node] = %BeatDots.get_children()


func _ready() -> void:
	_stylus.sampled.connect(_on_stylus_sampled)
	_mode_button.pressed.connect(toggle_mode)
	%ClearButton.pressed.connect(clear)
	if not _audio.start_audio():
		_beat_label.text = "Sin audio"
		%BeatDots.hide()
	_show_mode()


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_pressed() and not event.is_echo() and event.keycode == KEY_SPACE:
		toggle_mode()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	var pen := _stylus.current
	_manual_field.update(delta, pen.is_down and _mode == Mode.PLAY, pen.pos, pen.pressure,
			pen.velocity.length())
	_update_modulation()
	_update_visuals()


func toggle_mode() -> void:
	_stylus.release()
	_mode = Mode.PLAY if _mode == Mode.DRAW else Mode.DRAW
	_audio.set_playing(_mode == Mode.PLAY)
	_show_mode()


func clear() -> void:
	_stylus.release()
	_remove_stroke()


func _on_stylus_sampled(sample: StylusInput.Sample) -> void:
	if _mode != Mode.DRAW:
		return
	if not sample.is_down:
		_finish_drawing()
	elif _drawing == null:
		_drawing = MusicalStroke.new()
		_drawing.material = stroke_material
		_strokes.add_child(_drawing)
		_drawing.begin(sample.pos, sample.pressure)
	else:
		_drawing.extend_to(sample.pos, sample.pressure)
		# En este slice hay un solo trazo: el nuevo sustituye al anterior en cuanto
		# deja de poder ser un toque accidental.
		if _stroke != null and _drawing.is_long_enough():
			_remove_stroke()


func _finish_drawing() -> void:
	if _drawing == null:
		return
	_drawing.finish()
	if _drawing.is_long_enough():
		_remove_stroke()
		_stroke = _drawing
		_stroke.layer_id = _audio.add_demo_stroke()
	else:
		_drawing.queue_free()
	_drawing = null


func _remove_stroke() -> void:
	if _stroke == null:
		return
	if _stroke.layer_id >= 0:
		_audio.remove_stroke(_stroke.layer_id)
	_stroke.queue_free()
	_stroke = null


func _update_modulation() -> void:
	if _stroke == null or _stroke.layer_id < 0:
		return
	var cutoff := REST_CUTOFF
	var reverb := REST_REVERB
	var expression := REST_EXPRESSION
	for field in _fields:
		if field.strength == 0.0:
			continue
		var weight := field.weight_at(_stroke.distance_to(field.position))
		cutoff += field.cutoff_depth * weight
		reverb += field.reverb_depth * weight
		expression += field.expression_depth * weight
	_audio.update_layer_modulation(_stroke.layer_id, minf(cutoff, 1.0), minf(reverb, 1.0),
			minf(expression, 1.0))


func _update_visuals() -> void:
	var beat: float = _audio.get_clock_beat()
	var pulse := exp(-PULSE_DECAY * fposmod(beat, 1.0)) if _mode == Mode.PLAY else 0.0
	stroke_material.set_shader_parameter("beat_pulse", pulse)
	_upload_fields()

	_halo.position = _manual_field.position + _manual_field.drag
	_halo.modulate.a = _manual_field.strength
	_halo.visible = _manual_field.strength > 0.0

	if %BeatDots.visible:
		var whole := floori(beat)
		@warning_ignore("integer_division")
		_beat_label.text = "Compás %d" % (whole / BEATS_PER_BAR + 1)
		for i in _beat_dots.size():
			_beat_dots[i].color = BEAT_ON if i == whole % BEATS_PER_BAR else BEAT_OFF


func _upload_fields() -> void:
	var shapes := PackedVector4Array()
	var drags := PackedVector2Array()
	shapes.resize(ForceField.MAX_FIELDS)
	drags.resize(ForceField.MAX_FIELDS)
	for i in _fields.size():
		var field := _fields[i]
		shapes[i] = Vector4(field.position.x, field.position.y, field.radius, field.strength)
		drags[i] = field.drag
	stroke_material.set_shader_parameter("field_shape", shapes)
	stroke_material.set_shader_parameter("field_drag", drags)


func _show_mode() -> void:
	_mode_button.text = "Dibujar" if _mode == Mode.DRAW else "Play"
