extends Control
## Verificación manual del Slice 1b: Play/Stop, modulación en vivo y reloj de audio.

const BEATS_PER_BAR := 4
const EXPRESSION := 0.8

var _layer := -1
var _playing := false

@onready var _audio: AudioBridge = $AudioBridge
@onready var _play_button: Button = %PlayButton
@onready var _slider: HSlider = %ModulationSlider
@onready var _modulation_label: Label = %ModulationLabel
@onready var _beat_label: Label = %BeatLabel


func _ready() -> void:
	_play_button.pressed.connect(_on_play_pressed)
	_slider.value_changed.connect(_on_modulation_changed)
	if _audio.start_audio():
		_layer = _audio.add_demo_stroke()
	if _layer < 0:
		_play_button.disabled = true
		_slider.editable = false
		_beat_label.text = "Sin salida de audio"
		set_process(false)
		return
	_on_modulation_changed(_slider.value)


func _process(_delta: float) -> void:
	var beat := _audio.get_clock_beat()
	var whole := floori(beat)
	@warning_ignore("integer_division")
	var bar := whole / BEATS_PER_BAR + 1
	_beat_label.text = "Compás %d · Beat %d   (%.2f)" % [bar, whole % BEATS_PER_BAR + 1, beat]


func _on_play_pressed() -> void:
	_playing = not _playing
	_audio.set_playing(_playing)
	_play_button.text = "Stop" if _playing else "Play"


## 0 = oscuro y lejano (filtro cerrado, mucha reverb); 1 = brillante y cercano.
func _on_modulation_changed(value: float) -> void:
	var cutoff := lerpf(0.15, 1.0, value)
	var reverb := lerpf(0.6, 0.12, value)
	_audio.update_layer_modulation(_layer, cutoff, reverb, EXPRESSION)
	_modulation_label.text = "Filtro %d %%  ·  Reverb %d %%" % [roundi(cutoff * 100), roundi(reverb * 100)]
