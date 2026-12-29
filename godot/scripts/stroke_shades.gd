extends Node2D
## El dibujo de los matices de un trazo: Agua, Eco y Brisa. Va debajo de él y no lo toca. Sus piezas solo existen
## cuando hacen falta.
##
## Agua, Brisa y todo lo de noche se pintan sobre una rejilla alrededor del trazo (stroke_halo.cpp). El Eco en papel es
## la propia cinta, repetida tres veces a un lado.

const Shades := preload("res://scripts/shades.gd")
const StrokePaints := preload("res://scripts/stroke_paints.gd")

enum { HALO_NIGHT, HALO_INK, REPEATS }

const FAR: Array[float] = [1.0, 1.86, 2.6] # A cuántos pasos queda cada repetición
const ECHO_GAP := Vector2(0.95, 8.0) # Un paso: parte del ancho del trazo, más unos px
const NO_ECHO := 0.02 # Desde aquí hacia abajo, una repetición no pinta. Como en echo_dry.gdshader y echo_water.gdshader
const ECHO_SLANT := 0.28 # Se desvía un poco, para que no parezca un doble del trazo

var _paints: StrokePaints
var _light_layer := 0
var _ink_layer := 0
var _meshes: Array[ArrayMesh] = [ArrayMesh.new(), ArrayMesh.new(), ArrayMesh.new()]
var _aura: Node2D
var _wash: Node2D
var _breeze: Node2D
var _echoes: Array[Node2D] = [] # De la más lejana a la más cercana
var _copies: Array[Transform2D] = [Transform2D.IDENTITY] # Las del trazo (mirror.gd)
var _light := {} # Los parámetros que conocen sus shaders, por si una pieza nace después
var _ink := {}


func setup(paints: StrokePaints, light_layer: int, ink_layer: int) -> void:
	_paints = paints
	_light_layer = light_layer
	_ink_layer = ink_layer
	visibility_layer = light_layer | ink_layer


func tell_light(parameter: StringName, value: Variant) -> void:
	_light[parameter] = value
	if _aura != null:
		_aura.set_instance_shader_parameter(parameter, value)


func tell_ink(parameter: StringName, value: Variant) -> void:
	_ink[parameter] = value
	for piece: Node2D in [_wash, _breeze] + _echoes:
		if piece != null:
			piece.set_instance_shader_parameter(parameter, value)


## Dónde se repite el trazo y, con él, sus matices.
func show_copies(copies: Array[Transform2D]) -> void:
	_copies = copies
	for piece: Node2D in [_aura, _wash, _breeze] + _echoes:
		if piece != null:
			piece.queue_redraw()


## Rehace la rejilla de una hoja con el ancho que tiene allí el trazo. `shades` y el resto, por punto.
func rebuild_halo(in_ink: bool, points: PackedVector2Array, half_widths: PackedFloat32Array, loads: PackedFloat32Array,
		until_cut: PackedFloat32Array, shades: Array[PackedFloat32Array]) -> void:
	var arrays: Array = ClassDB.class_call_static(&"StrokeHalo", &"build", points, half_widths, loads, until_cut,
			shades[Shades.WATER], shades[Shades.ECHO], shades[Shades.BREEZE])
	var mesh := _meshes[HALO_INK if in_ink else HALO_NIGHT]
	_fill(mesh, arrays)
	if in_ink:
		_wash = _dress(_wash, _paints.wash, mesh, _has(shades[Shades.WATER]))
		_breeze = _dress(_breeze, _paints.breeze(_medium()), mesh, _has(shades[Shades.BREEZE]))
		if _breeze != null:
			move_child(_breeze, -1) # Lo primero que toca el trazo es su borde peinado
	else:
		_aura = _dress(_aura, _paints.aura, mesh, true)


## Las repeticiones en papel. `arrays` es la malla de la cinta, con el Eco de cada vértice en el alfa de su color.
func rebuild_echo(arrays: Array, step: Vector2) -> void:
	if not arrays.is_empty():
		arrays[Mesh.ARRAY_INDEX] = _with_echo(arrays[Mesh.ARRAY_INDEX], arrays[Mesh.ARRAY_COLOR])
		if arrays[Mesh.ARRAY_INDEX].is_empty():
			arrays = []
	_fill(_meshes[REPEATS], arrays)
	if arrays.is_empty() and _echoes.is_empty():
		return
	var paint := _paints.echo(_medium())
	for i in FAR.size():
		if i == _echoes.size():
			_echoes.append(null)
		_echoes[i] = _dress(_echoes[i], paint, _meshes[REPEATS], not arrays.is_empty())
		_echoes[i].position = step * FAR[FAR.size() - 1 - i]
		_echoes[i].set_instance_shader_parameter(&"ghost", float(FAR.size() - i))
	if _breeze != null:
		move_child(_breeze, -1)


## Solo los triángulos con algo de Eco: los demás no pintarían nada, y las repeticiones se pagan tres veces.
static func _with_echo(indices: PackedInt32Array, amounts: PackedColorArray) -> PackedInt32Array:
	var kept := PackedInt32Array()
	for i in range(0, indices.size(), 3):
		if maxf(maxf(amounts[indices[i]].a, amounts[indices[i + 1]].a), amounts[indices[i + 2]].a) > NO_ECHO:
			kept.append_array(indices.slice(i, i + 3))
	return kept


## Hacia dónde se repite el trazo: a un lado de su dirección general, siempre hacia abajo.
static func echo_step(points: PackedVector2Array, half_widths: PackedFloat32Array, gone: PackedByteArray) -> Vector2:
	var center := Vector2.ZERO
	var size := 0.0
	var left := 0
	for i in points.size():
		if not gone[i]:
			center += points[i]
			size += half_widths[i]
			left += 1
	center /= maxi(left, 1)
	var spread := Vector3.ZERO # xx, xy, yy
	for i in points.size():
		if not gone[i]:
			var to := points[i] - center
			spread += Vector3(to.x * to.x, to.x * to.y, to.y * to.y)
	var side := Vector2.from_angle(0.5 * atan2(2.0 * spread.y, spread.x - spread.z)).orthogonal() * -1.0
	if side.y < 0.0 or (side.y < 0.15 and side.x < 0.0):
		side = -side
	return (side + side.orthogonal() * ECHO_SLANT) * (ECHO_GAP.x * size / maxi(left, 1) + ECHO_GAP.y)


func _medium() -> int:
	return int(_ink.get(&"medium", 0.0))


static func _has(values: PackedFloat32Array) -> bool:
	return Array(values).max() > 0.0


static func _fill(mesh: ArrayMesh, arrays: Array) -> void:
	mesh.clear_surfaces()
	if arrays.is_empty():
		return
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
			| Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
	mesh.custom_aabb = mesh.get_aabb().grow(200.0) # Los campos la mueven en la GPU


## La pieza, a la vista o no; la crea la primera vez que hace falta.
func _dress(piece: Node2D, paint: ShaderMaterial, mesh: ArrayMesh, wanted: bool) -> Node2D:
	wanted = wanted and mesh.get_surface_count() > 0
	if piece == null:
		if not wanted:
			return null
		piece = Node2D.new()
		piece.visibility_layer = _light_layer if paint == _paints.aura else _ink_layer
		add_child(piece)
		piece.draw.connect(func() -> void:
				if mesh.get_surface_count() > 0:
					# Las repeticiones del Eco van desplazadas: en cada copia, hacia su lado.
					var aside := Transform2D(0.0, piece.position)
					for copy in _copies:
						piece.draw_mesh(mesh, null, aside.affine_inverse() * copy * aside))
		var known := _light if paint == _paints.aura else _ink
		for parameter: StringName in known:
			piece.set_instance_shader_parameter(parameter, known[parameter])
	piece.material = paint
	piece.visible = wanted
	piece.queue_redraw()
	return piece
