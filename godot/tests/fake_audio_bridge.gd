extends Node
## Sustituto silencioso de AudioBridge que registra lo que recibe y comprueba, como el
## real, que las órdenes tienen sentido.

class Layer:
	var pattern := -1
	var pan := 0.0
	var spread := 0.0
	var cutoff := -1.0
	var reverb := -1.0
	var expression := -1.0
	var tremolo := -1.0
	var wobble := -1.0
	var sends := Vector3.ZERO
	var register_shift := 0
	var cycle := 0.0
	var tone := 0
	var voicing := 0
	var mirror_voice := false
	var mask := 0xFFFFFFFF
	var muted := false
	var masks := 0 # Veces que ha cambiado
	var density := 0.5
	var held := false
	var gestures := 0 # Veces que ha recibido uno
	var is_bowed := false # De lo que se toca a mano: ni forma, ni máscara, ni toques
	var is_plucked := false # Y de gotas sueltas

var layers := {} # layer_id -> Layer
var added := 0
var removed := 0
var touched := 0
var errors := 0
var playing := false
var muted := false
var beat := 0.0: ## Al cruzar un compás entra la escena en cola, como en el motor
	set(value):
		if floorf(value / 4.0) > floorf(beat / 4.0):
			_enter_scene()
		beat = value
var scenes: Array[Dictionary] = []
var active_scene := 0
var pending_scene := -1
var section := 0 ## La que suena, según el test; una escena nueva empieza por la A
var scene_requests := 0
var instrument_levels: Array[float] = [1.0, 1.0, 1.0, 1.0, 1.0]
var exports: Array[String] = [] ## Las rutas pedidas
var export_state := 0 ## Lo mueve el test
var export_progress := 0.0
var levels := PackedFloat32Array() ## Lo que suena cada capa, según el test


func _init() -> void:
	levels.resize(12)
	for title: String in ["Brasas", "Alba", "Bruma", "Marea", "Constelación"]:
		scenes.append({"id": scenes.size(), "name": title, "minor": false, "chords": 4, "form": PackedInt32Array([0]), "bpm": 120.0, "beats": 64.0})


# --- Repetición y vídeo. Una partitura es otro puente de estos, a 120 BPM.

var duration := 0.0
var replaying := false
var replay_playing := false
var replay_duration := 0.0
var replay_time := 0.0 ## Corre sola mientras suena
var seeks: Array[float] = []
var _is_score := false
var _begun := false # Una partitura que aún no avanza es un motor parado
var _from := 0.0 # El beat en el que empezó
var video_able := true
var video := {} ## Lo que se pidió al empezarlo
var video_state := 0
var video_frames := 0
var video_cancels := 0


func _process(delta: float) -> void:
	if replaying and replay_playing:
		replay_time = minf(replay_time + delta, replay_duration)


func new_score() -> Node:
	var score: Node = get_script().new()
	score.scenes = scenes
	score.playing = true
	score._is_score = true
	return score


func advance(seconds: float) -> void:
	_begun = true
	beat += 2.0 * seconds
	section = section_at(0.5 * (beat - _from))


func finish(beats: float) -> void:
	duration = 0.5 * (beats - _from) + 4.0


func get_duration() -> float:
	return duration


func beat_at(seconds: float) -> float:
	return _from + 2.0 * seconds


func time_at(at_beat: float) -> float:
	return 0.5 * (at_beat - _from)


func section_at(seconds: float) -> int:
	return int(fposmod(_from + 2.0 * seconds, 64.0) >= 32.0) if duration == 0.0 or seconds < duration - 4.0 else 1


func open_replay(score: Node) -> bool:
	replaying = true
	replay_duration = score.duration
	replay_time = 0.0
	replay_playing = false
	return true


func close_replay() -> void:
	replaying = false


func play_replay(on: bool) -> void:
	replay_playing = on


func seek_replay(seconds: float) -> void:
	seeks.append(seconds)
	replay_time = seconds


func get_replay_time() -> float:
	return replay_time


func get_replay_ready() -> float:
	return replay_duration


func get_replay_levels(seconds: float) -> PackedFloat32Array:
	var now := PackedFloat32Array()
	now.resize(12)
	now.fill(0.1 * fposmod(2.0 * seconds, 1.0))
	return now


func can_write_video() -> bool:
	return video_able


func start_video(score: Node, path: String, width: int, height: int) -> bool:
	if video_state == 1 or width % 2 == 1 or height % 2 == 1:
		return false
	video = {path = path, size = Vector2i(width, height), duration = score.get_duration()}
	video_state = 1
	video_frames = 0
	return true


func has_video_room() -> bool:
	return video_state == 1


func push_video_frame(rgba: PackedByteArray) -> bool:
	errors += int(video_state != 1 or rgba.size() != 4 * video.size.x * video.size.y)
	video_frames += 1
	return true


func finish_video() -> void:
	video_state = 2


func cancel_video() -> void:
	video_cancels += int(video_state == 1)
	video_state = 0


func get_video_state() -> int:
	return video_state


func start_audio() -> bool:
	return true


func set_playing(value: bool) -> void:
	playing = value
	if not playing:
		_enter_scene()


func set_muted(value: bool) -> void:
	muted = value


## Las órdenes que importan por su orden: [nombre, capa o sitio, y cómo queda si se apaga o se enciende].
var orders := []


func add_stroke(id: int, pattern: int, pan: float, is_muted := false) -> bool:
	if id < 0 or id >= 12 or layers.has(id) or pattern < 0 or pattern >= 5 or absf(pan) > 1.0:
		errors += 1
		return false
	var layer := Layer.new()
	layer.pattern = pattern
	layer.pan = pan
	layer.muted = is_muted
	layers[id] = layer
	added += 1
	orders.append([&"add", id, is_muted])
	return true


## Los trazos de arco: sitio -> [capa, sección, beat, color, puntos, tramos, apagado]. `hand` es el lápiz en vivo: [sitio, capa, color,
## altura, presión, paneo], o vacía; y `hand_path`, por dónde ha pasado cada vez.
var bows := {}
var hand := []
var hand_path := []
var lowered := 0
var bow_masks := 0 # Veces que ha cambiado una
var settled := 0 # Veces que se ha llevado un gesto al pulso
var is_between := false ## Como si acabara de entrar otra escena
var section_beat := -1.0 ## Lo que lleva la sección, según el test; si no, sale del reloj


## Una A y una B de 32 beats cada una.
func get_section_place() -> Dictionary:
	var at := section_beat if section_beat >= 0.0 else fposmod(beat, 32.0)
	var here := 32.0 * section + section_beat if section_beat >= 0.0 else beat
	if is_between: # Otra escena: lo que sonaba ya no está en su pieza
		return {"section": 0, "beat": 0.0, "piece": PackedFloat64Array([0.0, 64.0, 0.0, 32.0]), "scene": active_scene + 1, "bpm": 120.0}
	return {"section": section, "beat": at, "piece": PackedFloat64Array([here, 64.0, 0.0, 32.0]), "scene": active_scene, "bpm": 120.0}


func section_place_at(seconds: float) -> Dictionary:
	var at := beat_at(seconds)
	return {"section": section_at(seconds), "beat": fposmod(at, 32.0), "piece": PackedFloat64Array([at, 64.0, 0.0, 32.0]), "scene": active_scene, "bpm": 120.0}


func _is_bow_layer(id: int) -> bool:
	return layers.has(id) and layers[id].is_bowed


func add_bow_layer(id: int, role: int) -> bool:
	if role not in [0, 1, 3] or not add_stroke(id, role, 0.0):
		errors += int(role not in [0, 1, 3])
		return false
	layers[id].is_bowed = true
	return true


func add_pluck_layer(id: int, role: int) -> bool:
	if role not in [2, 4] or not add_stroke(id, role, 0.0):
		errors += int(role not in [2, 4])
		return false
	layers[id].is_bowed = true
	layers[id].is_plucked = true
	return true


func get_pluck_feel() -> Dictionary:
	return {"wait": 0.02, "gap": 0.012, "late": 0.1, "rebound": 0.06, "curve": 0.6, "pulse": 0.75}


## Media distancia, a la semicorchea más cercana: no es la cuenta del motor, pero se nota si se aplica dos veces o ninguna.
func settle_pluck(at: float) -> float:
	settled += 1
	return lerpf(at, roundf(4.0 * at) / 4.0, 0.5)


var other_chord := 0.0 # Los puntos de la cinta que se corre cada nota, menos la primera, en las vueltas
var listed := 0 # Veces que se ha llamado a list_plucks


## Una cuerda cada décima de altura; las que se cruzan salen de una en una. Cuatro números por nota, como el motor.
func list_plucks(id: int, role: int, _section: int, _at: float, tone: int, points: PackedFloat32Array, _mask := 0xFFFFFFFF, start := -1.0) -> PackedFloat32Array:
	listed += 1
	errors += int(id != active_scene or role not in [2, 4] or tone not in [1, 2, 3] or points.is_empty() or points.size() % 5 != 0)
	var notes := PackedFloat32Array([0.0, points[4], points[2], 10.0 * points[1]])
	for i in range(5, points.size(), 5):
		var from := roundi(10.0 * points[i - 4])
		var to := roundi(10.0 * points[i + 1])
		for step in absi(to - from):
			var way := (step + 1.0) / absi(to - from)
			notes.append_array(PackedFloat32Array([lerpf(points[i - 5], points[i], way), lerpf(points[i - 1], points[i + 4], way), points[i + 2],
					from + signi(to - from) * (step + 1)]))
	if start >= 0.0 and other_chord != 0.0: # Al volver, con otro acorde las cuerdas están en otros sitios
		for i in range(5, notes.size(), 4):
			notes[i] = minf(notes[i] + other_chord, points[-1])
	return notes


func lower_bow(slot: int, id: int, tone: int, height: float, pressure: float, pan: float) -> void:
	errors += int(slot not in range(128) or not _is_bow_layer(id) or not hand.is_empty() or bows.has(slot) or tone not in [1, 2, 3])
	hand = [slot, id, tone, height, pressure, pan]
	hand_path = [[height, pressure, pan]]
	lowered += 1


func move_bow(height: float, pressure: float, pan: float) -> void:
	errors += int(hand.is_empty() or height < 0.0 or height > 1.0 or pressure < 0.0 or pressure > 1.0 or absf(pan) > 1.0)
	hand_path.append([height, pressure, pan])


func lift_bow() -> void:
	errors += int(hand.is_empty())
	hand = []


func set_bow(slot: int, id: int, in_section: int, at: float, tone: int, points: PackedFloat32Array, mask := 0xFFFFFFFF, is_muted := false) -> bool:
	var count := points.size() / 5
	if (slot not in range(128) or not _is_bow_layer(id) or not hand.is_empty() or at < 0.0 or tone not in [1, 2, 3] or mask <= 0 or mask > 0xFFFFFFFF
			or points.size() % 5 != 0 or count < 2 or count > 128 or points[5 * (count - 1)] <= 0.0):
		errors += 1
		return false
	bows[slot] = [id, in_section, at, tone, points, mask, is_muted]
	return true


func set_bow_mask(slot: int, mask: int) -> void:
	if not bows.has(slot) or mask <= 0 or mask > 0xFFFFFFFF:
		errors += 1
		return
	bows[slot][5] = mask
	bow_masks += 1


func set_bow_muted(slot: int, is_muted: bool) -> void:
	if not bows.has(slot) or bows[slot][6] == is_muted: # El lienzo solo manda cambios
		errors += 1
		return
	bows[slot][6] = is_muted
	orders.append([&"bow", slot, is_muted])


func clear_bow(slot: int) -> void:
	errors += int(not bows.erase(slot))


func remove_stroke(id: int) -> void:
	if not layers.erase(id):
		errors += 1
	for slot: int in bows.keys():
		if bows[slot][0] == id:
			bows.erase(slot)
	removed += 1


func touch_layer(id: int) -> void:
	if not layers.has(id) or _is_bow_layer(id):
		errors += 1
	touched += 1
	orders.append([&"touch", id])


func set_layer_gesture(id: int, register_shift: int, density: float, held := false, cycle := 0.0, tone := 0, voicing := 0, mirror_voice := false) -> void:
	if (not layers.has(id) or _is_bow_layer(id) or absi(register_shift) > 7 or cycle not in [0.0, 1.0, 2.0, 4.0, 8.0]
			or density < 0.0 or density > 1.0 or tone not in range(4) or voicing not in range(4)):
		errors += 1
		return
	var layer: Layer = layers[id]
	layer.register_shift = register_shift
	layer.cycle = cycle
	layer.tone = tone
	layer.voicing = voicing
	layer.mirror_voice = mirror_voice
	layer.density = density
	layer.held = held
	layer.gestures += 1
	orders.append([&"shape", id])


## Una máscara a cero sería una capa sin trazos: el lienzo tiene que haberla quitado antes.
func set_layer_mask(id: int, mask: int) -> void:
	if not layers.has(id) or _is_bow_layer(id) or mask <= 0 or mask > 0xFFFFFFFF:
		errors += 1
		return
	layers[id].mask = mask
	layers[id].masks += 1
	orders.append([&"mask", id])


func set_layer_muted(id: int, is_muted: bool) -> void:
	if not layers.has(id) or _is_bow_layer(id) or layers[id].muted == is_muted:
		errors += 1
		return
	layers[id].muted = is_muted
	orders.append([&"mute", id, is_muted])


func clear_strokes() -> void:
	layers.clear()
	bows.clear()
	hand = []


func set_layer_pan(id: int, pan: float, spread := 0.0) -> void:
	if not layers.has(id) or absf(pan) > 1.0 or spread < 0.0 or spread > 1.0:
		errors += 1
		return
	layers[id].pan = pan
	layers[id].spread = spread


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


func set_layer_sends(id: int, water: float, echo: float, breeze: float) -> void:
	var sends := Vector3(water, echo, breeze)
	if not layers.has(id) or not sends.is_finite() or sends.clampf(0.0, 1.0) != sends:
		errors += 1
		return
	layers[id].sends = sends


func set_instrument_level(role: int, level: float) -> void:
	errors += int(role < 0 or role > 4 or level < 0.0 or level > 1.35)
	instrument_levels[role] = level


## Los papeles que no esperan a sus tramos, y en qué orden se ha pedido con las capas: [papel, activos, capas que había].
var freed := PackedInt32Array()
var cue_orders := []


func set_role_cues(role: int, enabled: bool) -> void:
	errors += int(role < 0 or role > 4 or enabled != (role in freed)) # Solo se manda lo que cambia
	cue_orders.append([role, enabled, layers.size()])
	if enabled:
		freed.remove_at(freed.find(role))
	else:
		freed.append(role)


func start_export(path: String) -> bool:
	if layers.is_empty() or export_state == 1:
		return false
	exports.append(path)
	export_state = 1
	export_progress = 0.0
	return true


func get_export_state() -> int:
	return export_state


func get_export_progress() -> float:
	return export_progress


var variation_seed := 7
var _notes := {}
var texts := {} ## id de una escena cargada -> su texto, sin el nombre


func get_variation_seed() -> int:
	return variation_seed


func set_variation_seed(value: int) -> void:
	errors += int(not layers.is_empty())
	variation_seed = value


func get_sound_version() -> int:
	return 1


func get_scene_notes(id: int) -> Array:
	return _notes.get(id, [])


func get_scene_text(id: int) -> String:
	return texts.get(id, "")


func get_clock_beat() -> float:
	return beat


func get_layer_levels() -> PackedFloat32Array:
	return levels


func get_scenes() -> Array[Dictionary]:
	return scenes


func load_scene(text: String) -> Dictionary:
	var is_piece := text.begins_with("chroma-piece 1")
	if not (is_piece or text.begins_with("chroma-scene 1")) or "chord " not in text:
		return {}
	var form := PackedInt32Array([0])
	if "section B" in text: # Sin orden escrito, A A B B
		form = [0, 0, 1, 1]
		if "form " in text:
			form = Array(text.get_slice("form ", 1).get_slice("\n", 0).split(" ")).map(func(s: String) -> int: return int(s == "B"))
	var info := {"id": scenes.size(), "name": text.get_slice("name ", 1).get_slice("\n", 0), "minor": "mode AMinor" in text,
			"chords": text.get_slice("section B", 0).count("chord "), "form": form, "bpm": 120.0, "beats": 64.0}
	if is_piece: # Lo que hace falta para repartir las capas y para empezar en la primera nota
		var parts := ["cello", "viola", "harp", "clarinet", "celesta"]
		var written := PackedInt32Array()
		var opening := INF
		var cued := PackedInt32Array()
		for line in text.get_slice("section B", 0).split("\n"):
			if line.begins_with("note "):
				var role := parts.find(line.get_slice(" ", 1))
				if role not in written:
					written.append(role)
				opening = minf(opening, line.get_slice(" ", 2).to_float())
		for role in parts.size():
			if ("\nplay %s " % parts[role]) in text:
				cued.append(role)
		if not cued.is_empty():
			info.cued = cued
		var notes := []
		var from := 0.0
		var beats := 0.0
		for line in text.split("\n"):
			var words := line.strip_edges().split(" ")
			if words[0] == "section":
				from = beats
			elif words[0] == "chord":
				beats += words[1].to_float()
			elif words[0] == "note":
				notes.append({role = parts.find(words[1]), beat = from + words[2].to_float(), beats = words[3].to_float(), midi = words[4].to_int(), velocity = words[5].to_int()})
		notes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.beat < b.beat or a.beat == b.beat and (a.role < b.role or a.role == b.role and a.midi < b.midi))
		_notes[info.id] = notes
		info.beats = beats
		written.sort()
		info.merge({"written": written, "opening": opening})
	texts[info.id] = "\n".join(Array(text.split("\n")).filter(func(line: String) -> bool: return not line.begins_with("name ")))
	scenes.append(info)
	return info


func set_scene(id: int) -> bool:
	if id < 0 or id >= scenes.size():
		errors += 1
		return false
	scene_requests += 1
	pending_scene = id
	if not playing or _is_score and not _begun:
		_enter_scene()
		beat = maxf(beat, 4.0 * floorf(beat / 4.0) + scenes[id].get("opening", 0.0)) # Parado, salta a la primera nota
		_from = beat
	return true


func get_active_scene() -> int:
	return active_scene


func get_pending_scene() -> int:
	return pending_scene


func get_section() -> int:
	return section


func _enter_scene() -> void:
	if pending_scene >= 0:
		active_scene = pending_scene
		section = 0
		pending_scene = -1
