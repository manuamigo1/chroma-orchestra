extends RefCounted
## Reparte las 12 capas del motor entre los instrumentos. Ninguno pasa de MAX_PER_ROLE y
## siempre queda una ranura libre por cada instrumento que aún no suena. Con una pieza escrita, el papel que toca su partitura
## tiene una sola capa: dos la tocarían doblada. Lo que se toca a mano, arcos y gotas sueltas, va aparte, en una sola por papel (open_bow).

const AudioLayer := preload("res://scripts/audio_layer.gd")

const MAX_LAYERS := 12
const MAX_PER_ROLE := 3
const ROLES := 5

var layers: Array[AudioLayer] = [] ## Las que suenan, sin orden
var written := PackedInt32Array() ## Los papeles con partitura en la escena que suena


## Capa a la que debe unirse una pincelada que empieza en `pos`: la más cercana de su papel.
## Devuelve null si le toca abrir una nueva: está a más de `reach` y el reparto lo permite.
## `reach` se mide desde la pincelada que abrió cada capa; desde cualquiera, los trazos se
## encadenarían y un papel acabaría entero en una sola capa.
func find(role: int, pos: Vector2, reach: float) -> AudioLayer:
	var nearest: AudioLayer = null
	var best := INF
	var in_reach := false
	for layer in layers:
		if layer.role != role or layer.is_bowed:
			continue
		in_reach = in_reach or layer.strokes[0].distance_to(pos, reach) <= reach
		for stroke in layer.strokes:
			var distance := stroke.distance_to(pos, best)
			if nearest == null or distance < best:
				best = distance
				nearest = layer
	return null if not in_reach and _can_open(role) else nearest


## Devuelve al reparto una capa que se había quedado sin pinceladas, en su ranura si sigue
## libre. Falso si no hay ninguna.
func reopen(layer: AudioLayer) -> bool:
	if by_id(layer.id) != null:
		var other := open(layer.role)
		if other == null:
			return false
		layers.erase(other)
		layer.id = other.id
	layers.append(layer)
	return true


## Reserva la primera ranura libre. Solo si find() ha devuelto null.
func open(role: int) -> AudioLayer:
	var used := layers.map(func(layer: AudioLayer) -> int: return layer.id)
	for id in MAX_LAYERS:
		if id not in used:
			var layer := AudioLayer.new()
			layer.id = id
			layer.role = role
			layers.append(layer)
			return layer
	return null


## La de los trazos de arco de ese papel, o la de sus gotas sueltas; null si no hay.
func bow_layer(role: int) -> AudioLayer:
	for layer in layers:
		if layer.is_bowed and layer.role == role:
			return layer
	return null


## ¿Tiene o puede tener una? No cuenta entre las de su papel, pero tampoco se queda con las ranuras reservadas.
func has_room_for_bow(role: int) -> bool:
	return bow_layer(role) != null or MAX_LAYERS - layers.size() > _per_role().count(0)


func open_bow(role: int) -> AudioLayer:
	var layer := open(role) if has_room_for_bow(role) else null
	if layer != null:
		layer.is_bowed = true
	return layer


func by_id(id: int) -> AudioLayer:
	for layer in layers:
		if layer.id == id:
			return layer
	return null


func _per_role() -> PackedInt32Array:
	var per_role := PackedInt32Array()
	per_role.resize(ROLES)
	for layer in layers:
		per_role[layer.role] += int(not layer.is_bowed)
	return per_role


func _can_open(role: int) -> bool:
	var per_role := _per_role()
	if per_role[role] == 0:
		return true # Es la ranura que tenía reservada
	if role in written:
		return false
	var reserved := per_role.count(0)
	return per_role[role] < MAX_PER_ROLE and MAX_LAYERS - layers.size() > reserved
