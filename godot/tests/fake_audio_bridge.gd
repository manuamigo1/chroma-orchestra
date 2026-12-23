extends Node
## Sustituto silencioso de AudioBridge que registra lo que recibe.

var layers := {}
var playing := false
var beat := 0.0
var cutoff := -1.0
var reverb := -1.0
var expression := -1.0


func start_audio() -> bool:
	return true


func set_playing(value: bool) -> void:
	playing = value


func add_demo_stroke() -> int:
	var id := 0
	while layers.has(id):
		id += 1
	layers[id] = true
	return id


func remove_stroke(id: int) -> void:
	assert(layers.erase(id))


func update_layer_modulation(id: int, c: float, r: float, e: float) -> void:
	assert(layers.has(id))
	cutoff = c
	reverb = r
	expression = e


func get_clock_beat() -> float:
	return beat
