@tool
extends Control
## Papel recortado a mano, con doble línea de lápiz; de noche, el mismo recorte en papel oscuro y tiza. Va
## detrás del contenido de la barra, la tira, el selector de fondos y los avisos.

const SHEET := [Color("fffaf0"), Color("221b45")] # De día y de noche
const INK := [Color("3a2f45"), Color("f4ecda")]
const PICKED := [Color("ffdf9e"), Color("5a4a9c")]
const SHADOW := [Color(0.36, 0.24, 0.20, 0.26), Color(0.016, 0.008, 0.08, 0.55)]

@export var radius := 22.0
@export var margins := Vector2(12.0, 7.0) ## px que sobresale de su caja
@export var seed_value := 1.0

## Con color propio va sin líneas ni sombra; transparente, es una hoja.
@export var paint_as := Color.TRANSPARENT:
	set(value):
		paint_as = value
		queue_redraw()

var night := 0.0: ## 0 de día, 1 de noche
	set(value):
		if night != value:
			night = value
			queue_redraw()


func _init() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	show_behind_parent = true
	resized.connect(queue_redraw)


static func shade(pair: Array, amount: float) -> Color:
	return pair[0].lerp(pair[1], amount)


## El trazo de lápiz o de tiza. Cambia de golpe a mitad de camino: fundido a la vez que el papel, habría un
## momento en el que no se leería nada.
static func ink_at(amount: float) -> Color:
	return shade(INK, smoothstep(0.44, 0.56, amount))


func _draw() -> void:
	paint(self, Rect2(-margins, size + 2.0 * margins), radius, seed_value, night, paint_as)


## Lo mismo para quien no tiene una hoja propia: el botón elegido, por ejemplo.
static func paint(canvas: CanvasItem, box: Rect2, corner: float, seed_: float, dark: float, fill := Color.TRANSPARENT, fade := 1.0) -> void:
	if box.size.x < 4.0 or box.size.y < 4.0:
		return
	corner = minf(corner, 0.5 * minf(box.size.x, box.size.y))
	var edge := cut(box, corner, seed_)
	var sheet := fill
	if fill.a == 0.0:
		sheet = shade(SHEET, dark)
		var shadow := shade(SHADOW, dark)
		for i in 5: # Sombra blanda
			var spread := cut(box.grow(6.0 - 2.4 * i), corner + 6.0 - 2.4 * i, seed_)
			for j in spread.size():
				spread[j].y += 4.0
			canvas.draw_colored_polygon(spread, Color(shadow, 0.26 * shadow.a * fade))
	canvas.draw_colored_polygon(edge, Color(sheet, sheet.a * fade))
	if fill.a > 0.0:
		return
	var ink := ink_at(dark)
	edge.append(edge[0])
	canvas.draw_polyline(edge, Color(ink, fade), 1.7, true)
	var second := cut(box.grow(-2.6), corner - 2.0, seed_ + 5.0)
	second.append(second[0])
	canvas.draw_polyline(second, Color(ink, 0.30 * fade), 1.0, true)


## Rectángulo redondeado con el pulso de unas tijeras.
static func cut(box: Rect2, corner: float, seed_: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	var low := box.position + Vector2.ONE * corner
	var high := box.end - Vector2.ONE * corner
	var middles: Array[Vector2] = [Vector2(high.x, low.y), high, Vector2(low.x, high.y), low]
	for side in 4:
		for i in 7:
			points.append(middles[side] + Vector2.from_angle((side - 1) * PI * 0.5 + i / 6.0 * PI * 0.5) * corner)
		var from := points[-1]
		var to := middles[(side + 1) % 4] + Vector2.from_angle(side * PI * 0.5) * corner
		var steps := maxi(roundi(from.distance_to(to) / 13.0), 1)
		for i in range(1, steps):
			points.append(from.lerp(to, float(i) / steps))
	for i in range(points.size() - 1, -1, -1): # En una pastilla no hay lados rectos: dos arcos se tocan
		if points[i].distance_squared_to(points[i - 1]) < 0.05:
			points.remove_at(i)
	var center := box.get_center()
	for i in points.size(): # Un temblor suave: unas ondas lentas, no un ruido
		var walk := points[i].x * 0.045 + points[i].y * 0.071
		points[i] += center.direction_to(points[i]) * 0.75 * (sin(walk + seed_ * 2.1) + 0.6 * sin(walk * 2.3 + seed_ * 5.7))
	return points
