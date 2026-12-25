extends PanelContainer
## Una barra que sabe explicar sus botones: lo que cuenta hint.gd sale de aquí.

signal announced

var announcement: Array ## [título, texto] de lo que acaba de pasar
var announced_at: Control
var hovered: Control ## El botón que tiene el lápiz encima, si no se acaba de pulsar

var _hints := {} # Control -> [nombre, qué se hace]


## [nombre, qué se hace] de un botón.
func hint_of(control: Control) -> Array:
	return _hints[control]


## Nombre y explicación de un botón. La primera vez, también empieza a seguir al lápiz.
func _explain(control: Control, title: String, text: String) -> void:
	if not _hints.has(control):
		control.mouse_entered.connect(func() -> void: hovered = control)
		control.mouse_exited.connect(func() -> void:
				if hovered == control:
					hovered = null)
		if control is Button: # Pulsado, ya no hace falta explicarlo
			control.pressed.connect(func() -> void: hovered = null)
	_hints[control] = [title, text]


func _announce(title: String, text: String, at: Control) -> void:
	announcement = [title, text]
	announced_at = at
	announced.emit()
