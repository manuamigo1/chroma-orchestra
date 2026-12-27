extends "res://scripts/land_shape.gd"
## Una línea de Grafito, el lápiz mudo para bocetar y perfilar. Es una forma más del paisaje, pero no una máscara: es una
## malla fina que se pinta directamente, sin aguada (shaders/graphite.gdshader), y la goma se la lleva por tramos.
##
## Cada tramo son cuatro vértices suyos, siempre en el mismo sitio de la malla: alargarla o borrarle un trozo solo rehace los
## que cambian. Dos tramos seguidos se juntan en la bisectriz, sin pisarse, y los extremos sueltos son redondos.

const Brushes := preload("res://scripts/brushes.gd")

## Medio ancho en px, del roce a fondo, con cada punta. Finos a propósito: no son los de los pinceles.
const HALF_WIDTHS: Array[Vector2] = [Vector2(0.5, 1.5), Vector2(0.75, 3.5), Vector2(2.0, 7.0)]
const FULL_PRESSURE := 0.85 # Igual que en graphite.gdshader
const LINE_STEP := 3.0 # px entre dos puntos
const STEADY := 8.0 # Por debajo, el movimiento se suaviza contra el temblor
const EDGE_ROOM := 1.0 # px que sobresale la malla, para el borde suave
const SHARP := 1.2 # rad: un giro mayor no se junta en bisectriz, sino con dos extremos redondos
const CRUMB := 2 # Puntos: lo que quede suelto entre dos pasadas de goma y no pase de aquí, se va

var nib := Brushes.Nib.NORMAL ## Se pone antes de la primera muestra
var gone := PackedByteArray() ## Por punto, 1 si la goma se lo ha llevado. No se modifica: se sustituye
var mesh := ArrayMesh.new()

var _control := Vector2.ZERO # Última posición aceptada, ya suavizada
var _tail := Vector2.ZERO
var _tail_pressure := 0.0
var _pressed := false # Ya ha llegado una presión de verdad: la de apoyar el lápiz es supuesta
var _vertices := PackedVector2Array()
var _places := PackedVector2Array() # A lo largo y a lo ancho de su tramo
var _ends := PackedFloat32Array() # Largo del tramo y presión en sus dos puntas
var _indices := PackedInt32Array()


func extend_to(pos: Vector2, pressure: float) -> bool:
	_tail = pos
	_tail_pressure = pressure
	if points.is_empty():
		_control = pos
		_box = Rect2(pos, Vector2.ZERO)
		_add(pos, pressure)
		_show_from(0)
		return true
	if points.size() == 1: # Un punto suelto se queda con lo más que se ha apretado
		pressures[0] = maxf(pressures[0], pressure) if _pressed else pressure
		_pressed = true
	var distance := _control.distance_to(pos)
	if distance < LINE_STEP:
		if points.size() == 1:
			_show_from(0)
		return points.size() == 1
	var next := _control.lerp(pos, clampf(distance / STEADY, 0.5, 1.0))
	_curve_to(_control, (_control + next) * 0.5, lerpf(pressures[-1], pressure, PRESSURE_FOLLOW))
	_control = next
	return true


## El lápiz se levanta: llega hasta donde estaba.
func close() -> void:
	if points.size() > 1 or _control.distance_to(_tail) > 1.0:
		_curve_to(_control, _tail, _tail_pressure)
	gone.resize(points.size())


func remake(where: PackedVector2Array, pressed: PackedFloat32Array) -> void:
	points = where
	pressures = pressed
	gone.resize(points.size())
	_box = Rect2(points[0], Vector2.ZERO)
	for point in points:
		_box = _box.expand(point)
	_show_from(0)


func is_long_enough() -> bool:
	return true # Un toque deja un punto


func half_width_at(i: int) -> float:
	var reach := HALF_WIDTHS[nib]
	return lerpf(reach.x, reach.y, minf(pressures[i] / FULL_PRESSURE, 1.0))


func extent() -> Rect2:
	return _box.grow(HALF_WIDTHS[nib].y)


func is_gone() -> bool:
	return gone.count(0) == 0


func touches(pos: Vector2, radius: float) -> bool:
	return not points_in(pos, radius, func(_seen: Vector2) -> bool: return false).is_empty()


## Los puntos que quedan a menos de `radius` de ahí, en ella o en una de sus copias. `is_covered` dice si algo tapa ese sitio.
func points_in(pos: Vector2, radius: float, is_covered: Callable) -> PackedInt32Array:
	var found := {}
	var reach := radius + HALF_WIDTHS[nib].y
	for copy in copies:
		var at := copy * pos # Las copias son un grupo: deshacer cada una da otra
		if not _box.grow(reach).has_point(at):
			continue
		var back := copy.affine_inverse()
		var i := 0
		while i < points.size():
			var away := points[i].distance_to(at)
			if away > reach: # Entre dos puntos no hay más de LINE_STEP: hasta ahí no puede haber ninguno
				i += maxi(floori((away - reach) / LINE_STEP), 1)
				continue
			if not gone[i] and not found.has(i) and away <= radius + half_width_at(i) and not is_covered.call(back * points[i]):
				found[i] = true
			i += 1
	return PackedInt32Array(found.keys())


## Cómo quedaría sin esos puntos: para show_only().
func without(some: PackedInt32Array) -> PackedByteArray:
	var left := gone.duplicate() # Una copia: quien guardó la anterior para Deshacer la conserva intacta
	for i in some:
		left[i] = 1
	var from := 0
	for i in left.size() + 1:
		if i == left.size() or left[i]:
			if i - from <= CRUMB and (from > 0 or i < left.size()): # Una línea así de corta, entera, sí vale
				for crumb in range(from, i):
					left[crumb] = 1
			from = i + 1
	return left


func show_only(left: PackedByteArray) -> void:
	var before := gone
	gone = left
	for i in points.size():
		if before[i] != left[i]:
			for segment in range(maxi(i - 2, 0), mini(i + 2, _segments())):
				_shape(segment)
	_upload()


func _curve_to(control: Vector2, to: Vector2, pressure: float) -> void:
	var from := points[-1]
	var pressed := pressures[-1]
	var first := points.size()
	var steps := maxi(ceili((from.distance_to(control) + control.distance_to(to)) / LINE_STEP), 1)
	for i in range(1, steps + 1):
		var t := float(i) / steps
		var at := _bezier(from, control, to, t)
		if at.distance_squared_to(points[-1]) > 0.01:
			_add(at, lerpf(pressed, pressure, t))
	_show_from(maxi(first - 2, 0))


func _add(at: Vector2, pressure: float) -> void:
	points.append(at)
	pressures.append(pressure)
	gone.append(0)
	_box = _box.expand(at)


# --- Malla -------------------------------------------------------------------------------


func _segments() -> int:
	return maxi(points.size() - 1, 1)


func _show_from(first: int) -> void:
	var count := _segments()
	var built := _indices.size() / 6
	_vertices.resize(4 * count)
	_places.resize(4 * count)
	_ends.resize(16 * count)
	for i in range(built, count):
		_indices.append_array([4 * i, 4 * i + 1, 4 * i + 2, 4 * i + 1, 4 * i + 3, 4 * i + 2])
	for i in range(first, count):
		_shape(i)
	_upload()


func _shape(i: int) -> void:
	var from := points[i]
	var last := mini(i + 1, points.size() - 1)
	if gone[i] or gone[last]:
		for corner in 4:
			_vertices[4 * i + corner] = from
		return
	var to := points[last]
	var length := from.distance_to(to)
	var along := (to - from) / length if length > 0.0 else Vector2.RIGHT
	var across := along.orthogonal()
	var start := _side(i, i - 1, along, -1.0)
	var end := _side(last, last + 1, along, 1.0)
	for corner in 4:
		var side := start if corner < 2 else end
		var at := (from if corner < 2 else to) + (Vector2(side.x, side.y) if corner % 2 == 0 else Vector2(side.z, side.w))
		var n := 4 * i + corner
		_vertices[n] = at
		_places[n] = Vector2((at - from).dot(along), (at - from).dot(across))
		_ends[4 * n] = length
		_ends[4 * n + 1] = pressures[i]
		_ends[4 * n + 2] = pressures[last]


## Los dos vértices de una punta de un tramo, respecto a su punto (xy y zw): en la bisectriz con el tramo de al lado o, si
## no lo hay, con sitio para que acabe en redondo.
func _side(i: int, beside: int, along: Vector2, outward: float) -> Vector4:
	var room := half_width_at(i) + EDGE_ROOM
	var across := along.orthogonal() * room
	if beside >= 0 and beside < points.size() and not gone[beside]:
		var next := (points[beside] - points[i]).normalized() * outward # Hacia donde va la línea en ese otro tramo
		if absf(along.angle_to(next)) < SHARP:
			var both := along + next # La misma cuenta desde los dos tramos: si no, el redondeo los separa
			var reach := both.orthogonal() * (2.0 * room / both.length_squared())
			return Vector4(reach.x, reach.y, -reach.x, -reach.y)
	var beyond := along * outward * room
	return Vector4(beyond.x + across.x, beyond.y + across.y, beyond.x - across.x, beyond.y - across.y)


func _upload() -> void:
	mesh.clear_surfaces()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _vertices
	arrays[Mesh.ARRAY_TEX_UV] = _places
	arrays[Mesh.ARRAY_CUSTOM0] = _ends
	arrays[Mesh.ARRAY_INDEX] = _indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
