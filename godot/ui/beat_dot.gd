extends Control
## Punto luminoso que late con el reloj maestro.

const COLOR := Color(1.0, 0.86, 0.66)

var pulse := 0.0: ## 1 en el beat y decae hasta el siguiente
	set(value):
		if not is_equal_approx(pulse, value):
			pulse = value
			queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	for i in 4:
		draw_circle(center, 4.0 + 2.0 * i, Color(COLOR, 0.12 * pulse), true, -1.0, true)
	draw_circle(center, 3.0 + 1.2 * pulse, Color(COLOR, 0.30 + 0.70 * pulse), true, -1.0, true)
