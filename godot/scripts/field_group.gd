extends RefCounted
## Un campo tal como lo sienten los trazos de una misma simetría (mirror.gd). Todas las copias de un trazo son la misma
## malla, así que empujar una es empujar el original desde donde caería el lápiz: aquí están esos sitios.
##
## Cerca de un eje, el empuje y su reflejo se cruzan, y la cinta se plegaría sobre sí misma. Por eso se frena lo justo
## (`share`): el trazo cede menos cuanto más cerca del centro. Lejos de los ejes es 1 y todo es como sin copias.

const ForceField := preload("res://scripts/force_field.gd")
const Mirror := preload("res://scripts/mirror.gd")

## Lo que puede encogerse la cinta: con 1 se plegaría. Un empuje solo, a tope de su correa, llega a 0,79.
const MAX_SQUEEZE := 0.81
const OPPOSED_SQUEEZE := 0.5 # Donde dos reflejos se oponen. Ahí la cinta además gira, y sus bordes se pisarían antes
const SAMPLE_STEP := 0.26 # Dónde se mide, en radios del campo: con una rejilla más abierta se escapa algún pliegue
const SAMPLE_REACH := 0.85

static var _samples := _make_samples()

var fold := 1
var center := Vector2.ZERO
var first := 0 ## Su sitio en los arrays del shader
var positions := PackedVector2Array()
var drags := PackedVector2Array()
var share := 1.0

var _copies: Array[Transform2D] = []


func _init(p_fold := 1, p_center := Vector2.ZERO, p_first := 0) -> void:
	fold = p_fold
	center = p_center
	first = p_first
	_copies = Mirror.copies(fold, center)


## Lo que dice al shader qué campos son los suyos.
func span() -> Vector2:
	return Vector2(first, fold)


func follow(field: ForceField) -> void:
	positions.resize(fold)
	drags.resize(fold)
	# Las copias son un grupo: deshacer cada una da otra de ellas, y basta con recorrerlas todas.
	for k in fold:
		positions[k] = _copies[k] * field.position
		drags[k] = _copies[k].basis_xform(field.drag)
	share = _measure_share(field.radius, field.drag.length()) if field.strength > 0.0 else 1.0
	for k in fold:
		drags[k] *= share


func _measure_share(radius: float, length: float) -> float:
	var near: Array[int] = [0]
	for k in range(1, fold):
		if positions[k].distance_squared_to(positions[0]) < 4.0 * radius * radius:
			near.append(k)
	if near.size() == 1 or length < 0.01:
		return 1.0
	var kept := 1.0
	var furthest := length
	for sample in _samples: # Alrededor de uno: en los demás pasa lo mismo, reflejado
		var at := positions[0] + sample * radius
		var pull := Vector2.ZERO
		var weight := 0.0
		var stretch := Vector3.ZERO # xx, yy y xy de lo que se estira ahí la cinta
		for k in near:
			var away := at - positions[k]
			var distance := away.length()
			if distance >= radius:
				continue
			var drag := drags[k]
			var reached := ForceField.falloff(distance, radius)
			weight += reached
			pull += drag * reached
			var slope := away * ForceField.falloff_slope(distance, radius) / maxf(distance, 0.001)
			stretch += Vector3(drag.x * slope.x, drag.y * slope.y, 0.5 * (drag.x * slope.y + drag.y * slope.x))
		furthest = maxf(furthest, pull.length())
		var squeeze := Vector2(0.5 * (stretch.x - stretch.y), stretch.z).length() - 0.5 * (stretch.x + stretch.y)
		var agreed := pull.length() / maxf(length * weight, 0.001) # 1 si todos tiran a la vez; 0 si se anulan
		var limit := lerpf(OPPOSED_SQUEEZE, MAX_SQUEEZE, minf(agreed, 1.0))
		if squeeze > limit:
			kept = minf(kept, limit / squeeze)
	return minf(length / furthest, kept)


static func _make_samples() -> PackedVector2Array:
	var grid := PackedVector2Array()
	for i in range(-6, 7):
		for j in range(-6, 7):
			var at := Vector2(i + 0.5 * j, 0.5 * sqrt(3.0) * j) * SAMPLE_STEP
			if at.length() <= SAMPLE_REACH:
				grid.append(at)
	return grid
