extends Node2D
## Los remolinos del lienzo y el gesto que los maneja:
##   Tocar un hueco   -> crea uno; arrastrar sin soltar decide su tamaño
##   Arrastrar un núcleo -> lo mueve
##   Tocar un núcleo  -> lo borra

const ForceField := preload("res://scripts/force_field.gd")
const VortexField := preload("res://scripts/vortex_field.gd")
const CanvasBackground := preload("res://scripts/canvas_background.gd")

const MAX_VORTICES := ForceField.MAX_FIELDS - 1 # El campo 0 es el gesto manual
const GRAB_DISTANCE := 32.0 # px desde el núcleo
const DRAG_THRESHOLD := 12.0 # Por debajo, el contacto cuenta como un toque

signal added(vortex: VortexField)
signal removed(vortex: VortexField)
signal rejected ## No caben más

@export var marker_material: ShaderMaterial ## De noche, luz
@export var ink_material: ShaderMaterial ## En papel, lápiz

var fields: Array[VortexField] = [] ## Incluye los que aún se están apagando

var _markers := {} # VortexField -> [ColorRect, ColorRect]: de noche y en papel
var _held: VortexField
var _is_new := false # El contacto que lo creó sigue apoyado
var _dragging := false
var _press_pos := Vector2.ZERO
var _grab_offset := Vector2.ZERO


func update(delta: float, beat: float) -> void:
	for vortex: VortexField in fields.duplicate():
		vortex.update(delta, beat)
		if vortex.is_gone():
			_drop(vortex)
			continue
		for marker: ColorRect in _markers[vortex]:
			marker.size = Vector2.ONE * 2.0 * vortex.radius
			marker.position = vortex.position - marker.size * 0.5
			marker.set_instance_shader_parameter(&"spin", vortex.spin)
			marker.set_instance_shader_parameter(&"tightness", vortex.push)
			marker.set_instance_shader_parameter(&"level", vortex.strength)
			marker.set_instance_shader_parameter(&"radius", vortex.radius)


func count() -> int:
	return fields.reduce(func(sum: int, vortex: VortexField) -> int:
			return sum + int(not vortex.vanishing), 0)


# --- Gesto ---------------------------------------------------------------------


func press(pos: Vector2) -> void:
	_press_pos = pos
	_dragging = false
	_held = _core_at(pos)
	_is_new = _held == null
	if _is_new:
		_held = _create(pos)
	if _held != null:
		_grab_offset = _held.position - pos


func drag_to(pos: Vector2) -> void:
	if _held == null:
		return
	var distance := _press_pos.distance_to(pos)
	_dragging = _dragging or distance > DRAG_THRESHOLD
	if not _dragging:
		return
	if _is_new:
		_held.target_radius = distance
	else:
		_held.position = pos + _grab_offset


func release() -> void:
	if _held != null and not _is_new and not _dragging:
		remove(_held)
	_held = null


## Suelta sin borrar: el contacto pasa a ser otra cosa.
func cancel() -> void:
	_held = null


## El contacto no iba con los remolinos: si acaba de crear uno, lo quita.
func abort() -> void:
	if _held != null and _is_new:
		remove(_held)
	_held = null


func remove(vortex: VortexField) -> void:
	if vortex.vanishing:
		return
	if vortex == _held:
		_held = null
	vortex.vanishing = true
	removed.emit(vortex)


## Borra el que tenga el núcleo a menos de `reach`, sin avisar: quien lo pide lo guarda para restore().
func erase_at(pos: Vector2, reach: float) -> VortexField:
	var vortex := _core_at(pos, reach)
	if vortex != null:
		vortex.vanishing = true
	return vortex


func restore(vortex: VortexField) -> void:
	vortex.vanishing = false
	if vortex in fields:
		return
	for other: VortexField in fields.duplicate():
		if fields.size() >= MAX_VORTICES and other.vanishing: # Uno que aún se apagaba le deja el sitio
			_drop(other)
	fields.append(vortex)
	_add_markers(vortex)


func _drop(vortex: VortexField) -> void:
	for marker: ColorRect in _markers[vortex]:
		marker.queue_free()
	fields.erase(vortex)
	_markers.erase(vortex)


func clear() -> void:
	for vortex in fields:
		remove(vortex)


func _create(pos: Vector2) -> VortexField:
	if fields.size() >= MAX_VORTICES:
		rejected.emit()
		return null
	var vortex := VortexField.new()
	vortex.position = pos
	fields.append(vortex)
	_add_markers(vortex)
	added.emit(vortex)
	return vortex


func _add_markers(vortex: VortexField) -> void:
	_markers[vortex] = []
	for paint: Array in [[marker_material, CanvasBackground.LIGHT_LAYER], [ink_material, CanvasBackground.INK_LAYER]]:
		var marker := ColorRect.new()
		marker.material = paint[0]
		marker.visibility_layer = paint[1]
		marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
		marker.set_instance_shader_parameter(&"level", 0.0)
		_markers[vortex].append(marker)
		add_child(marker)


func _core_at(pos: Vector2, reach := GRAB_DISTANCE) -> VortexField:
	var nearest: VortexField = null
	var best := reach
	for vortex in fields:
		var distance := vortex.position.distance_to(pos)
		if not vortex.vanishing and distance <= best:
			best = distance
			nearest = vortex
	return nearest
