@tool
extends Button
## Botón de la barra con el icono dibujado a mano: sin texturas ni fuentes de iconos.

enum Icon { SWATCH, UNDO, CLEAR, PAUSE, PLAY, VORTEX }

@export var icon_kind := Icon.SWATCH:
	set(value):
		icon_kind = value
		queue_redraw()
@export var tint := Color.WHITE:
	set(value):
		tint = value
		queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	var ink := Color(tint, 0.35 if disabled else (1.0 if is_hovered() else 0.75))
	match icon_kind:
		Icon.SWATCH:
			var bright := button_pressed or is_hovered()
			for i in 5: # Resplandor
				draw_circle(center, 7.0 + 2.0 * i, Color(tint, 0.09 if bright else 0.04), true, -1.0, true)
			draw_circle(center, 7.0, tint if bright else tint.darkened(0.12), true, -1.0, true)
			draw_circle(center, 3.0, tint.lerp(Color.WHITE, 0.7 if bright else 0.2), true, -1.0, true)
			if button_pressed:
				draw_arc(center, 12.0, 0.0, TAU, 40, Color(1, 1, 1, 0.85), 1.5, true)
		Icon.UNDO:
			draw_arc(center + Vector2(0, 1), 6.5, -PI * 0.85, PI * 0.45, 24, ink, 2.0, true)
			var tip := center + Vector2(0, 1) + Vector2.from_angle(-PI * 0.85) * 6.5
			draw_colored_polygon(PackedVector2Array([
					tip + Vector2(-4.5, -3.5), tip + Vector2(4.0, -1.5), tip + Vector2(-2.5, 4.5)]), ink)
		Icon.CLEAR:
			draw_polyline(PackedVector2Array([center + Vector2(-5, -4), center + Vector2(-4, 8),
					center + Vector2(4, 8), center + Vector2(5, -4)]), ink, 1.8, true)
			draw_line(center + Vector2(-7.5, -4.5), center + Vector2(7.5, -4.5), ink, 1.8, true)
			draw_line(center + Vector2(-2.5, -7.5), center + Vector2(2.5, -7.5), ink, 1.8, true)
		Icon.PAUSE:
			draw_rect(Rect2(center + Vector2(-6, -7), Vector2(4, 14)), ink)
			draw_rect(Rect2(center + Vector2(2, -7), Vector2(4, 14)), ink)
		Icon.PLAY:
			draw_colored_polygon(PackedVector2Array([center + Vector2(-5, -8),
					center + Vector2(8, 0), center + Vector2(-5, 8)]), ink)
		Icon.VORTEX:
			if button_pressed:
				ink = Color(1.0, 0.86, 0.66)
			var spiral := PackedVector2Array()
			for i in 41:
				spiral.append(center + Vector2.from_angle(i * 0.3) * (1.0 + 0.2 * i))
			draw_polyline(spiral, ink, 1.8, true)
