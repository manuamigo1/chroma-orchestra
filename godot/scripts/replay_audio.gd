extends Node
## El puente de una obra que solo se mira: contesta por dónde va la música y no hace caso de lo que se le pide, porque la
## pieza ya está tocada (replay.gd). Quien lo lleva pone el momento antes de cada paso.

const LAYERS := 12

var beat := 0.0
var section := 0
var place := {section = 0, beat = 0.0, piece = PackedFloat64Array(), scene = -1, bpm = 120.0} ## Como AudioBridge.get_section_place()
var levels := PackedFloat32Array() ## Lo que suena cada capa

var _bridge: Node # El que ha tocado la pieza: conoce sus escenas


func _init() -> void:
	levels.resize(LAYERS)


## `score` es la partitura escrita, y `bridge`, el puente que la ha tocado.
func move_to(seconds: float, score: Node, bridge: Node) -> void:
	_bridge = bridge
	beat = score.beat_at(seconds)
	section = score.section_at(seconds)
	place = score.section_place_at(seconds)
	levels = bridge.get_replay_levels(seconds)


func get_clock_beat() -> float:
	return beat


func get_section() -> int:
	return section


func get_section_place() -> Dictionary:
	return place


func get_layer_levels() -> PackedFloat32Array:
	return levels


func set_scene(_id: int) -> bool:
	return true


func add_stroke(_id: int, _pattern: int, _pan: float, _muted := false) -> bool:
	return true


func remove_stroke(_id: int) -> void:
	pass


func touch_layer(_id: int) -> void:
	pass


func set_layer_gesture(_id: int, _shift: int, _density: float, _held: bool, _cycle: float, _tone: int, _voicing: int, _mirror_voice: bool) -> void:
	pass


func set_layer_mask(_id: int, _mask: int) -> void:
	pass


func set_layer_muted(_id: int, _muted: bool) -> void:
	pass


func add_bow_layer(_id: int, _role: int) -> bool:
	return true


func add_pluck_layer(_id: int, _role: int) -> bool:
	return true


## Las notas de un gesto no dependen de por dónde vaya la música: las sabe el puente de verdad.
func list_plucks(scene: int, role: int, in_section: int, at: float, tone: int, points: PackedFloat32Array, mask := 0xFFFFFFFF, start := -1.0) -> PackedFloat32Array:
	return _bridge.list_plucks(scene, role, in_section, at, tone, points, mask, start)


func lower_bow(_slot: int, _id: int, _tone: int, _height: float, _pressure: float, _pan: float) -> void:
	pass


func lift_bow() -> void:
	pass


func set_bow(_slot: int, _id: int, _section: int, _beat: float, _tone: int, _points: PackedFloat32Array, _mask: int, _muted := false) -> bool:
	return true


func set_bow_mask(_slot: int, _mask: int) -> void:
	pass


func set_bow_muted(_slot: int, _muted: bool) -> void:
	pass


func clear_bow(_slot: int) -> void:
	pass


func set_layer_pan(_id: int, _pan: float, _spread: float) -> void:
	pass


func update_layer_modulation(_id: int, _cutoff: float, _reverb: float, _expression: float, _tremolo: float, _wobble: float) -> void:
	pass


func set_layer_sends(_id: int, _water: float, _echo: float, _breeze: float) -> void:
	pass


func set_instrument_level(_role: int, _level: float) -> void:
	pass


func set_role_cues(_role: int, _enabled: bool) -> void:
	pass
