extends Node
## Sustituto silencioso de AudioBridge que registra lo que recibe y comprueba, como el
## real, que las órdenes tienen sentido.

class Layer:
	var pattern := -1
	var pan := 0.0
	var cutoff := -1.0
	var reverb := -1.0
	var expression := -1.0
	var tremolo := -1.0
	var wobble := -1.0

var layers := {} # layer_id -> Layer
var added := 0
var removed := 0
var touched := 0
var errors := 0
var playing := false
var beat := 0.0


func start_audio() -> bool:
	return true


func set_playing(value: bool) -> void:
	playing = value


func add_stroke(id: int, pattern: int, pan: float) -> bool:
	if id < 0 or id >= 12 or layers.has(id) or pattern < 0 or pattern >= 5 or absf(pan) > 1.0:
		errors += 1
		return false
	var layer := Layer.new()
	layer.pattern = pattern
	layer.pan = pan
	layers[id] = layer
	added += 1
	return true


func remove_stroke(id: int) -> void:
	if not layers.erase(id):
		errors += 1
	removed += 1


func touch_layer(id: int) -> void:
	if not layers.has(id):
		errors += 1
	touched += 1


func clear_strokes() -> void:
	layers.clear()


func set_layer_pan(id: int, pan: float) -> void:
	if layers.has(id):
		layers[id].pan = pan
	else:
		errors += 1


func update_layer_modulation(id: int, cutoff: float, reverb: float, expression: float,
		tremolo := 0.0, wobble := 0.0) -> void:
	if not layers.has(id):
		errors += 1
		return
	var layer: Layer = layers[id]
	layer.cutoff = cutoff
	layer.reverb = reverb
	layer.expression = expression
	layer.tremolo = tremolo
	layer.wobble = wobble


func get_clock_beat() -> float:
	return beat
