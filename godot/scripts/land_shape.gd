extends RefCounted
## Una forma del paisaje mudo: mancha, cielo, colina, hierba o silueta; el Grafito es una línea (graphite_line.gd). Como los trazos musicales, es un
## objeto vectorial, pero no suena: no conoce el puente de audio ni tiene capa. Aquí está su geometría;
## el color lo pone shaders/landscape.gdshader según el fondo. Con simetría (mirror.gd), su máscara lleva también las
## copias: sigue siendo una sola forma.

enum Tool { BLOT, SKY, HILL, GRASS, FIGURE, GRAPHITE } # Van en los archivos: no se reordenan

const TITLES: Array[String] = ["Mancha", "Cielo", "Colina", "Hierba", "Silueta", "Grafito"]
const NATURAL_COLOR: Array[int] = [5, 5, 6, 7, 8, 3] # El de la caja que le va de entrada: uno de los del fondo

const DEPTHS: Array[int] = [2, 0, 1, 2, 2, 2] # Detrás, el cielo; delante de él, las colinas; y las demás, por orden de creación

const MIN_STEP := 4.0 # px entre dos puntos
const CLOSED_STEP := 6.0 # Lo mismo en las formas que se rellenan
const MIN_LENGTH := 40.0 # Menos es un roce, salvo en mancha y cielo
const FOLLOW := 0.8
const PRESSURE_FOLLOW := 0.4
const BLOT_RADIUS := Vector2(5.0, 74.0) # Según la presión
const SKY_RADIUS := Vector2(40.0, 165.0)
const SKY_STRETCH := Vector2(1.25, 0.80)
const GRASS_HEIGHT := Vector2(12.0, 92.0)
const SKY_STEP := 14.0 # px entre dos pasadas
const BLADE_STEP := 2.6
const ROOM := 26.0 # px de aire: el borde se corre al pintarlo
const FLANK := 0.34 # Lo que se abre la falda de una colina, por px de altura
const SKIRT := 2.0 # Lo que sigue una colina fuera de la obra, en veces su lado mayor: más de lo que enseña ninguna ventana

var tool := Tool.BLOT
var color := 0 ## Su sitio en la caja del paisaje (Papers.Paper.land)
var seed_value := 0.0
var points := PackedVector2Array()
var pressures := PackedFloat32Array()
var copies: Array[Transform2D] ## Dónde se repite; ella es la primera
var room := Vector2.ZERO ## Lo que se sale de la obra por cada lado, de lo que se veía al pintarla

var _canvas := Vector2.ONE # El tamaño de la obra
var _box := Rect2()
var _stamps := PackedVector3Array() # Mancha y cielo: centro y radio
var _blades := PackedVector2Array() # Hierba: triángulos
var _stems := PackedVector2Array() # Y pie y punta de cada brizna, para la goma
var _bodies: Array[PackedVector2Array] = [] # Colina y silueta: contornos sin cruces
var _skirt: Array[PackedVector2Array] = [] # Lo que sigue una colina fuera de la obra, con todas sus copias, y cuánto carga cada punto
var _skirt_shades: Array[PackedColorArray] = []
var _skirt_box := Rect2()
var _walked := 0.0


func _init(kind: Tool, pigment: int, canvas: Vector2, placed: Array[Transform2D] = [Transform2D.IDENTITY]) -> void:
	copies = placed
	tool = kind
	color = pigment
	_canvas = canvas


func extend_to(pos: Vector2, pressure: float) -> bool:
	if points.is_empty():
		points.append(pos)
		pressures.append(pressure)
		_box = Rect2(pos, Vector2.ZERO)
		if tool <= Tool.SKY:
			_stamp(pos, pressure)
		return true
	var distance := points[-1].distance_to(pos)
	if distance < (CLOSED_STEP if tool in [Tool.HILL, Tool.FIGURE] else MIN_STEP):
		return false
	var from := points[-1]
	var pressed := pressures[-1]
	points.append(from.lerp(pos, FOLLOW))
	pressures.append(lerpf(pressed, pressure, PRESSURE_FOLLOW))
	_walked += from.distance_to(points[-1])
	_grow(from, pressed, points[-1], pressures[-1])
	return true


## Una forma guardada: la misma, punto a punto, sin volver a suavizar lo que ya lo está.
func remake(where: PackedVector2Array, pressed: PackedFloat32Array) -> void:
	extend_to(where[0], pressed[0])
	for i in range(1, where.size()):
		points.append(where[i])
		pressures.append(pressed[i])
		_walked += where[i - 1].distance_to(where[i])
		if tool not in [Tool.HILL, Tool.FIGURE] or i == where.size() - 1: # El contorno solo se cierra una vez
			_grow(where[i - 1], pressed[i - 1], where[i], pressed[i])


func is_long_enough() -> bool:
	return tool <= Tool.SKY or _walked > MIN_LENGTH


## Lo que ocupa de lo que se ve (`view`, en unidades de la obra), con el aire que necesita su borde. La vista solo recorta: la
## geometría no depende de la ventana.
func area(view: Rect2) -> Rect2:
	var full := _box
	for copy in copies:
		full = full.merge(copy * _box)
	if not _skirt.is_empty() and not Rect2(Vector2.ZERO, _canvas).encloses(view):
		full = full.merge(_skirt_box)
	var from := view.position.floor() # A píxeles enteros: con los picos de una vista a otra escala, faltaría un trozo en el borde
	full = full.grow(ROOM).intersection(Rect2(from, view.end.ceil() - from))
	return Rect2(full.position.floor(), full.size.ceil().max(Vector2.ONE))


## Lo que se ha pintado, sin contar lo que se añade para que una colina llegue al suelo.
func extent() -> Rect2:
	if tool != Tool.HILL:
		return _box
	var box := Rect2(points[0], Vector2.ZERO)
	for point in points:
		box = box.expand(point)
	return box


## Lo que se sale de una obra de `size` por el lado que más, con sus copias y sin contar lo que quede fuera de `seen`.
func room_in(seen: Rect2, size: Vector2) -> Vector2:
	var most := Vector2.ZERO
	for copy in copies:
		most = most.max(overhang(copy * extent(), seen, size))
	return most


## Lo que asoma `box` fuera de una obra de `size`, en cada eje. Se redondea hacia arriba, pero nunca pasa de lo que se ve.
static func overhang(box: Rect2, seen: Rect2, size: Vector2) -> Vector2:
	var shown := box.intersection(seen)
	if not shown.has_area():
		return Vector2.ZERO
	return (-shown.position).max(shown.end - size).max(Vector2.ZERO).ceil().min(0.5 * (seen.size - size).max(Vector2.ZERO))


## Pinta la máscara en `canvas`: blanco donde hay forma.
func draw_mask(canvas: CanvasItem, soft: Texture2D) -> void:
	for i in _skirt.size():
		canvas.draw_polygon(_skirt[i], _skirt_shades[i])
	for i in range(copies.size() - 1, -1, -1): # La que se ha dibujado, encima
		canvas.draw_set_transform_matrix(copies[i])
		_draw_one(canvas, soft)
	canvas.draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw_one(canvas: CanvasItem, soft: Texture2D) -> void:
	match tool:
		Tool.BLOT:
			for stamp in _stamps:
				canvas.draw_circle(Vector2(stamp.x, stamp.y), stamp.z, Color.WHITE)
		Tool.SKY:
			for i in _stamps.size():
				var stamp := _stamps[i]
				var reach := stamp.z * SKY_STRETCH
				# Cada pasada pone poco: entre todas llegan casi a cubrir, como un aerógrafo.
				var passes := maxf(2.0 * reach.x / SKY_STEP * 0.6, 1.0)
				var amount := 0.5 if i == 0 else 1.0 - pow(0.06, 1.0 / passes)
				canvas.draw_texture_rect(soft, Rect2(Vector2(stamp.x, stamp.y) - reach, 2.0 * reach), false, Color(1, 1, 1, amount))
		Tool.GRASS:
			if not _blades.is_empty():
				RenderingServer.canvas_item_add_triangle_array(canvas.get_canvas_item(), PackedInt32Array(range(_blades.size())),
						_blades, PackedColorArray([Color.WHITE]))
		_:
			for body in _bodies:
				canvas.draw_polygon(body, _shades_of(body))


## El pigmento se aclara hacia abajo.
func _shades_of(body: PackedVector2Array) -> PackedColorArray:
	var top := _box.position.y
	var drop := maxf(_canvas.y - top, 1.0)
	var shades := PackedColorArray()
	for point in body:
		shades.append(Color(1.0, lerpf(1.0, 0.08, clampf((point.y - top) / drop, 0.0, 1.0)), 0.0))
	return shades


## Lo que hay debajo no se ve.
func hides() -> bool:
	return tool in [Tool.HILL, Tool.FIGURE]


## Lo que necesita el shader para reflejar también la aguada: el centro y cuántos ejes.
func mirror() -> Vector3:
	if copies.size() == 1:
		return Vector3.ZERO
	var center := Vector2.ZERO # La media de las copias de un punto cualquiera está siempre en el eje; con varios, en su cruce
	for copy in copies:
		center += copy.origin / copies.size()
	return Vector3(center.x, center.y, 0.5 * copies.size())


## ¿Hay forma, o una de sus copias, a menos de `radius` de ahí? Las copias son un grupo: deshacer cada una da otra.
func touches(pos: Vector2, radius: float) -> bool:
	return (copies.any(func(copy: Transform2D) -> bool: return _touches_one(copy * pos, radius))
			or _skirt.any(func(part: PackedVector2Array) -> bool: return _is_near(part, pos, radius)))


func _touches_one(pos: Vector2, radius: float) -> bool:
	if not _box.grow(radius).has_point(pos):
		return false
	match tool:
		Tool.BLOT, Tool.SKY:
			for stamp in _stamps:
				var to := pos - Vector2(stamp.x, stamp.y)
				# El cielo se desvanece hacia fuera: cuenta donde se ve.
				if (to.length() < stamp.z + radius if tool == Tool.BLOT
						else (to / SKY_STRETCH).length() < 0.8 * stamp.z + radius):
					return true
		Tool.GRASS:
			for i in range(0, _stems.size(), 2):
				if pos.distance_to(Geometry2D.get_closest_point_to_segment(pos, _stems[i], _stems[i + 1])) < radius:
					return true
		_:
			return _bodies.any(func(body: PackedVector2Array) -> bool: return _is_near(body, pos, radius))
	return false


static func _is_near(body: PackedVector2Array, pos: Vector2, radius: float) -> bool:
	if Geometry2D.is_point_in_polygon(pos, body):
		return true
	if radius > 0.0:
		for i in body.size():
			if pos.distance_to(Geometry2D.get_closest_point_to_segment(pos, body[i - 1], body[i])) < radius:
				return true
	return false


func _grow(from: Vector2, pressed: float, to: Vector2, pressure: float) -> void:
	var distance := from.distance_to(to)
	match tool:
		Tool.BLOT, Tool.SKY:
			var steps := maxi(ceili(distance / (5.0 if tool == Tool.BLOT else SKY_STEP)), 1)
			if tool == Tool.SKY and distance < SKY_STEP: # Las pasadas se reparten por distancia, no por muestra
				var last := Vector2(_stamps[-1].x, _stamps[-1].y)
				if last.distance_to(to) < SKY_STEP:
					return
			for i in range(1, steps + 1):
				var t := float(i) / steps
				_stamp(from.lerp(to, t), lerpf(pressed, pressure, t))
		Tool.GRASS:
			var lean_to := clampf((to.x - from.x) / 12.0, -1.0, 1.0)
			for i in maxi(roundi(distance / BLADE_STEP), 1):
				_blade(from.lerp(to, float(i) / maxf(distance / BLADE_STEP, 1.0)), pressure, lean_to)
		_:
			_close()


func _stamp(pos: Vector2, pressure: float) -> void:
	var margins := BLOT_RADIUS if tool == Tool.BLOT else SKY_RADIUS
	var radius := lerpf(margins.x, margins.y, _felt(pressure))
	_stamps.append(Vector3(pos.x, pos.y, radius))
	var reach := radius * (SKY_STRETCH if tool == Tool.SKY else Vector2.ONE)
	_box = _box.merge(Rect2(pos - reach, 2.0 * reach))


func _blade(root: Vector2, pressure: float, lean_to: float) -> void:
	var n := _stems.size() * 0.5 + seed_value * 31.0
	root.y += 6.0 * _chance(n)
	var height := lerpf(GRASS_HEIGHT.x, GRASS_HEIGHT.y, _felt(pressure)) * (0.5 + 0.75 * _chance(n * 1.7))
	var lean := (lean_to * 0.32 + (_chance(n * 2.3) - 0.5) * 0.75) * height
	var width := 1.5 + 0.034 * height
	var tip := root + Vector2(lean, -height)
	var before: Array[Vector2] = [root - Vector2(width, 0.0), root + Vector2(width, 0.0)]
	for i in range(1, 6): # Los dos bordes, dos curvas que se juntan en la punta
		var t := i / 5.0
		var left := _bezier(root - Vector2(width, 0.0), root + Vector2(-0.4 * width + 0.22 * lean, -0.62 * height), tip, t)
		var right := _bezier(root + Vector2(width, 0.0), root + Vector2(0.9 * width + 0.30 * lean, -0.55 * height), tip, t)
		_blades.append_array([before[0], before[1], left, before[1], right, left])
		before = [left, right]
	_stems.append(root)
	_stems.append(tip)
	_box = _box.merge(Rect2(minf(root.x, tip.x) - width, tip.y, absf(lean) + 2.0 * width, height + 2.0))


## Cierra el contorno: la silueta, sobre sí misma; la colina, bajando hasta el suelo por los dos lados.
func _close() -> void:
	var line := points
	if tool == Tool.HILL:
		line = _down_to_ground()
	if line.size() < 3:
		return
	var smooth := PackedVector2Array([line[0]])
	for i in range(1, line.size() - 1):
		var start := smooth[-1]
		var middle := 0.5 * (line[i] + line[i + 1])
		smooth.append(_bezier(start, line[i], middle, 0.5))
		smooth.append(middle)
	smooth.append(line[-1])
	_bodies.clear()
	# Un contorno que se cruza no se puede rellenar tal cual: se separa en partes sin cruces, y los huecos
	# que deja una lazada cuentan como forma. Al repasar el contorno, unir deja en blanco lo que se rodea dos
	# veces; ensanchar una pizca, no: entre los dos lo llenan todo.
	var parts := Geometry2D.merge_polygons(smooth, PackedVector2Array())
	parts.append_array(Geometry2D.offset_polygon(smooth, 0.1))
	for part in parts:
		if not Geometry2D.is_polygon_clockwise(part) and not Geometry2D.triangulate_polygon(part).is_empty():
			_bodies.append(part)
	_box = Rect2(line[0], Vector2.ZERO)
	for point in line:
		_box = _box.expand(point)
	if tool == Tool.HILL:
		_spread_skirt(line[0], line[-1])


## Lo que sigue la colina fuera de la obra, para que en una ventana de otra forma llegue también al borde: hacia abajo desde las
## dos esquinas de su pie y, si nace en un lado, hacia ese lado. Es siempre lo mismo, se vea o no. Dentro de la obra no pone
## nada: se le recorta a cada copia, y su contorno sigue siendo el de siempre.
func _spread_skirt(left: Vector2, right: Vector2) -> void:
	_skirt.clear()
	_skirt_shades.clear()
	var far := SKIRT * maxf(_canvas.x, _canvas.y)
	var parts: Array[Rect2] = []
	var start := points[0] if points[0].x <= points[-1].x else points[-1]
	var end := points[-1] if points[0].x <= points[-1].x else points[0]
	var from_side := start.x <= 30.0
	var to_side := end.x >= _canvas.x - 30.0
	var foot := left.y - 4.0 # Montado un poco sobre el cuerpo: que no quede una rendija
	var from := minf(left.x, start.x) - far if from_side else left.x
	var to := maxf(right.x, end.x) + far if to_side else right.x
	parts.append(Rect2(from, foot, to - from, far))
	if from_side:
		parts.append(Rect2(from, start.y, start.x - from, foot - start.y))
	if to_side:
		parts.append(Rect2(end.x, end.y, to - end.x, foot - end.y))
	var whole: Array[PackedVector2Array] = []
	for part in parts:
		if part.size.x > 0.0 and part.size.y > 0.0:
			for band in _bands(part):
				whole.append(band)
	# Pintada ya en el margen, lo que hay debajo de la línea hasta donde empieza el cuerpo.
	for i in points.size() - 1:
		var a := points[i]
		var b := points[i + 1]
		if from_side and minf(a.x, b.x) < 0.0 or to_side and maxf(a.x, b.x) > _canvas.x:
			if absf(a.x - b.x) > 0.5 and maxf(a.y, b.y) < foot:
				whole.append(PackedVector2Array([a, b, Vector2(b.x, foot), Vector2(a.x, foot)]))
	var inside := PackedVector2Array([Vector2.ZERO, Vector2(_canvas.x, 0.0), _canvas, Vector2(0.0, _canvas.y)])
	for copy in copies:
		var back := copy.affine_inverse()
		for part in whole:
			for piece in Geometry2D.clip_polygons(copy * part, inside):
				if Geometry2D.is_polygon_clockwise(piece) or Geometry2D.triangulate_polygon(piece).is_empty():
					continue
				_skirt.append(piece)
				_skirt_shades.append(_shades_of(back * piece))
				for point in piece:
					_skirt_box = Rect2(point, Vector2.ZERO) if _skirt.size() == 1 and point == piece[0] else _skirt_box.expand(point)


## Partido donde el pigmento deja de aclararse: dentro de cada trozo, cambia por igual.
func _bands(part: Rect2) -> Array[PackedVector2Array]:
	var bands: Array[PackedVector2Array] = []
	var cuts := [part.position.y, clampf(_canvas.y, part.position.y, part.end.y), part.end.y]
	for i in 2:
		if cuts[i + 1] - cuts[i] > 0.01:
			bands.append(PackedVector2Array([Vector2(part.position.x, cuts[i]), Vector2(part.end.x, cuts[i]), Vector2(part.end.x, cuts[i + 1]), Vector2(part.position.x, cuts[i + 1])]))
	return bands


func _down_to_ground() -> PackedVector2Array:
	var top := points.duplicate()
	if top[0].x > top[-1].x:
		top.reverse()
	var ground := _canvas.y + 30.0
	# Girada, sus lados tienen que llegar a cualquier esquina de la obra.
	var beyond := Vector2.ONE * 0.5 * _canvas.length() - 0.5 * _canvas if copies.size() > 4 else Vector2.ZERO
	var line := PackedVector2Array()
	var start := top[0]
	var end := top[-1]
	if start.x > 30.0:
		for i in 13:
			var t := i / 12.0
			line.append(Vector2(start.x - (_canvas.y - start.y) * FLANK * pow(1.0 - t, 1.6), lerpf(ground, start.y, pow(t, 0.75))))
	else:
		line.append_array([Vector2(-30.0 - beyond.x, ground), Vector2(-30.0 - beyond.x, start.y)])
	line.append_array(top)
	if end.x < _canvas.x - 30.0:
		for i in range(1, 13):
			var t := i / 12.0
			line.append(Vector2(end.x + (_canvas.y - end.y) * FLANK * pow(t, 1.6), lerpf(end.y, ground, 1.0 - pow(1.0 - t, 0.75))))
	else:
		line.append_array([Vector2(_canvas.x + 30.0 + beyond.x, end.y), Vector2(_canvas.x + 30.0 + beyond.x, ground)])
	if beyond.y > 0.0:
		line.insert(0, Vector2(line[0].x, ground + beyond.y))
		line.append(Vector2(line[-1].x, ground + beyond.y))
	return line


static func _felt(pressure: float) -> float:
	return pow(clampf(pressure, 0.0, 1.0), 0.84)


static func _chance(n: float) -> float:
	return fposmod(sin(n * 127.1 + 311.7) * 43758.5453, 1.0)


static func _bezier(a: Vector2, b: Vector2, c: Vector2, t: float) -> Vector2:
	return a.lerp(b, t).lerp(b.lerp(c, t), t)
