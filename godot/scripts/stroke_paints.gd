extends RefCounted
## Los materiales que comparten los trazos de una obra: la luz, la tinta y los matices. En papel hay uno por material de dibujo, con su
## propio shader (ink.gdshaderinc), y nace la primera vez que hace falta. Lo que cambia para todos (el pulso, los campos) pasa por aquí.

const Brushes := preload("res://scripts/brushes.gd")
const Papers := preload("res://scripts/papers.gd")
const ShaderVariants := preload("res://scripts/shader_variants.gd")

var light: ShaderMaterial ## De noche
var aura: ShaderMaterial ## Los matices, de noche
var wash: ShaderMaterial ## El Agua, en papel
var all: Array[ShaderMaterial] = [] ## Los que ya existen
var _breezes: Array[ShaderMaterial] = [] # Sobre lo que tapa y sobre una aguada
var _inks: Array[ShaderMaterial] = [] # Los de partida, igual
var _echoes: Array[ShaderMaterial] = []
var _own := {} # [de partida, material de dibujo] -> el suyo
var _told := {} # Lo último de cada parámetro, para los que nazcan después


## Cada obra, con los suyos: puede haber dos a la vez, en momentos distintos. `shades`, en este orden: aura, aguada, Brisa y Eco, cada
## uno de los dos últimos sobre lo que tapa y sobre una aguada.
func _init(light_paint: ShaderMaterial, dry: ShaderMaterial, water: ShaderMaterial, shades: Array[ShaderMaterial]) -> void:
	light = _add(light_paint)
	aura = _add(shades[0])
	wash = _add(shades[1])
	_breezes = [_add(shades[2]), _add(shades[3])]
	_inks = [dry, water]
	_echoes = [shades[4], shades[5]]


## La tinta de un material de dibujo (Brushes.MEDIUM y los que se tocan a mano).
func ink(medium: int) -> ShaderMaterial:
	return _own_of(_inks, medium)


func echo(medium: int) -> ShaderMaterial:
	return _own_of(_echoes, medium)


func breeze(medium: int) -> ShaderMaterial:
	return _breezes[int(Brushes.is_wash(medium))]


func tell(parameter: StringName, value: Variant) -> void:
	_told[parameter] = value
	for paint in all:
		paint.set_shader_parameter(parameter, value)


func _own_of(bases: Array[ShaderMaterial], medium: int) -> ShaderMaterial:
	var base := bases[int(Brushes.is_wash(medium))]
	var key := [base, medium]
	if not _own.has(key):
		var paint := _add(base)
		paint.shader = ShaderVariants.of(base.shader, "MEDIUM", medium)
		for parameter: StringName in _told:
			paint.set_shader_parameter(parameter, _told[parameter])
		_own[key] = paint
	return _own[key]


func _add(base: ShaderMaterial) -> ShaderMaterial:
	var paint: ShaderMaterial = base.duplicate()
	Papers.dress_noise(paint)
	all.append(paint)
	return paint
