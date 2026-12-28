extends SceneTree
## ¿Avisa Godot de los cambios de presión con el lápiz quieto? Se prueba a mano, con la tableta y sin sonido:
## godot --path godot --script res://tests/pen_check.gd
## Hay que apoyar el lápiz, no moverlo, y apretar y aflojar unos segundos. Escape sale y deja las cuentas en la consola.
##
## Lo que importa es cuántas veces cambia la presión sin que cambie la posición: si Godot solo avisa al moverse, un arco
## quieto no se entera de que se aprieta, aunque la tableta lo mande.

const STILL := 3.0 # px: más lejos de donde se apoyó ya no es estar quieto
const ENOUGH := 10 # Cambios de presión sin moverse para darlo por bueno
const TIME := 4.0 # s apoyado antes de dar un veredicto

class Board extends Control:
	var start := Vector2.ZERO
	var last := Vector2.ZERO
	var pressure := 0.0
	var is_down := false
	var seconds := 0.0
	var heard := 0 # Avisos con el lápiz quieto
	var fixed := 0 # De esos, con la presión cambiada y la posición exacta
	var drifted := 0 # Y con la presión cambiada, moviéndose una pizca
	var strayed := false
	var low := 1.0
	var high := 0.0
	var gap := 0.0 # El rato más largo sin ningún aviso
	var history := PackedVector2Array()
	var _since := 0.0

	func _input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				start = event.position
				last = start
				pressure = -1.0
				seconds = 0.0
				heard = 0
				fixed = 0
				drifted = 0
				strayed = false
				low = 1.0
				high = 0.0
				gap = 0.0
				_since = 0.0
				history.clear()
			elif is_down:
				print(summary())
			is_down = event.pressed
		elif event is InputEventMouseMotion and is_down:
			gap = maxf(gap, _since)
			_since = 0.0
			if event.position.distance_to(start) > STILL:
				strayed = true
			if not strayed:
				heard += 1
				if pressure >= 0.0 and event.pressure != pressure:
					if event.position == last:
						fixed += 1
					else:
						drifted += 1
				low = minf(low, event.pressure)
				high = maxf(high, event.pressure)
			last = event.position
			pressure = event.pressure

	func _process(delta: float) -> void:
		if is_down:
			seconds += delta
			_since += delta
			gap = maxf(gap, _since)
			history.append(Vector2(seconds, maxf(pressure, 0.0)))
		queue_redraw()

	func verdict() -> String:
		if fixed >= ENOUGH: # Aunque después se mueva, al levantarlo por ejemplo
			return "SÍ: Godot avisa de la presión con el lápiz quieto."
		if strayed:
			return "El lápiz se ha movido: levántalo y prueba otra vez, sin moverlo."
		if seconds < TIME:
			return "Sigue apretando y aflojando sin mover el lápiz..."
		if high - low < 0.1:
			return "La presión no ha cambiado: o no se ha apretado, o Godot NO avisa con el lápiz quieto."
		return "NO del todo: la presión solo llega cuando el lápiz se mueve una pizca."

	func summary() -> String:
		return ("%s\n  %.1f s apoyado, %d avisos (%.0f por segundo), %d cambios de presión sin moverse y %d con una pizca de movimiento;"
				+ " presión de %.2f a %.2f; el mayor silencio, %.0f ms") % [verdict(), seconds, heard, heard / maxf(seconds, 0.01), fixed, drifted, minf(low, high), high, 1000.0 * gap]

	func _draw() -> void:
		var font := get_theme_default_font()
		draw_rect(Rect2(Vector2.ZERO, size), Color("1c1b22"))
		draw_multiline_string(font, Vector2(40, 60), "Apoya el lápiz aquí, déjalo quieto y aprieta y afloja durante unos segundos.\n\n" + (summary() if seconds > 0.0 else ""), HORIZONTAL_ALIGNMENT_LEFT, size.x - 80.0, 20)
		if is_down:
			draw_circle(start, 10.0 + 60.0 * maxf(pressure, 0.0), Color(1.0, 0.7, 0.4, 0.5))
		for i in range(1, history.size()): # La presión, como se ha ido recibiendo
			var a := Vector2(40.0 + 60.0 * history[i - 1].x, size.y - 40.0 - 140.0 * history[i - 1].y)
			draw_line(a, Vector2(40.0 + 60.0 * history[i].x, size.y - 40.0 - 140.0 * history[i].y), Color("8fd0ff"), 2.0)


func _initialize() -> void:
	Input.use_accumulated_input = false # Como en stylus_input.gd: un aviso por muestra
	root.size = Vector2i(1000, 600)
	root.title = "Presión con el lápiz quieto"
	var board := Board.new()
	board.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(board)


func _process(_delta: float) -> bool:
	return Input.is_key_pressed(KEY_ESCAPE)
