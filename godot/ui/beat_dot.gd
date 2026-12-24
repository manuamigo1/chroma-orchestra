extends Control
## Gota que late con el reloj maestro.

const PaperSheet := preload("res://ui/paper_sheet.gd")

const COLOR := [Color("d2654a"), Color("ffd9a0")] # De día y de noche

var night := 0.0:
	set(value):
		if night != value:
			night = value
			queue_redraw()
var pulse := 0.0: ## 1 en el beat y decae hasta el siguiente
	set(value):
		if not is_equal_approx(pulse, value):
			pulse = value
			queue_redraw()


func _draw() -> void:
	var color := PaperSheet.shade(COLOR, night)
	draw_circle(size * 0.5, 6.0 + 3.0 * pulse, Color(color, 0.20 * pulse), true, -1.0, true)
	draw_circle(size * 0.5, 3.4 + 1.4 * pulse, Color(color, 0.40 + 0.60 * pulse), true, -1.0, true)
