extends Node
## Normaliza ratón, tableta y pantalla táctil a una única muestra de puntero.
##
## Solo empieza un contacto si la UI no ha consumido la pulsación; una vez empezado,
## lo sigue hasta soltar aunque pase por encima de un botón.

signal sampled(sample: Sample)

class Sample:
	var pos := Vector2.ZERO
	var pressure := 0.0 ## [0, 1]; 0 si no hay contacto
	var tilt := Vector2.ZERO ## [-1, 1] por eje; cero si el dispositivo no la da
	var velocity := Vector2.ZERO ## px/s, suavizada
	var is_down := false
	var eraser := false ## El lápiz está del revés; también antes de apoyarlo

const NO_POINTER := -2
const MOUSE := -1 # Los dedos usan su índice, de 0 en adelante

# Sin lápiz, la presión se simula: a más velocidad, trazo más fino.
const SIMULATED_SLOW := 0.7
const SIMULATED_FAST := 0.45
const SIMULATED_FULL_SPEED := 2500.0
const VELOCITY_SMOOTHING := 0.04 # s
const PEN_START_PRESSURE := 0.1
const PEN_CONFIRM_MOVES := 4

# Con el dedo (`finger_by_speed`): el recorrido es mayor que el del ratón y la presión va detrás de la velocidad, sin saltos.
const FINGER_START := 0.5 # Al apoyarlo aún no se sabe a qué velocidad va
const FINGER_SLOW := 0.95
const FINGER_FAST := 0.12
const FINGER_FULL_SPEED := 1200.0 # px/s. Con raíz: se dibuja despacio, y es ahí donde tiene que notarse
const FINGER_SMOOTHING := 0.06 # s

var current := Sample.new()
var hover_pos := Vector2.ZERO ## Donde está el puntero, apoyado o no
var can_hover := false ## Falso con el dedo, que solo está donde toca
## La presión del dedo sale siempre de su velocidad, diga lo que diga la pantalla: la Redmi da un valor fijo, se apriete lo que se
## apriete. No toca al lápiz: en Android llega como un ratón y, en iOS, como un dedo con inclinación. A false, solo para comparar.
var finger_by_speed := true

var _pointer := NO_POINTER
var _is_pen := false
var _moves_to_confirm := 0 # Movimientos que quedan para confirmar que sigue siendo un lápiz
var _previous_pos := Vector2.ZERO
var _finger := 0.0 # La presión que se le supone
var _tilted := false # Un dedo no se inclina: es un lápiz


func _ready() -> void:
	# Una muestra por evento, no una por frame: la tableta envía más de 100 por segundo.
	Input.use_accumulated_input = false


## La velocidad se mide por frame: varios eventos pueden llegar en el mismo instante.
func _process(delta: float) -> void:
	var instant := (current.pos - _previous_pos) / maxf(delta, 1e-4)
	_previous_pos = current.pos
	current.velocity = current.velocity.lerp(instant, 1.0 - exp(-delta / VELOCITY_SMOOTHING))
	if _is_finger():
		var speed := sqrt(minf(current.velocity.length() / FINGER_FULL_SPEED, 1.0))
		_finger = lerpf(_finger, lerpf(FINGER_SLOW, FINGER_FAST, speed), 1.0 - exp(-delta / FINGER_SMOOTHING))
		current.pressure = _finger
	elif current.is_down and not _is_pen:
		current.pressure = _simulated_pressure()


func _notification(what: int) -> void:
	# Si la ventana pierde el foco, el evento de soltar puede no llegar nunca.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		release()


## Termina el contacto en curso, si lo hay.
func release() -> void:
	if _pointer == NO_POINTER:
		return
	_pointer = NO_POINTER
	current.is_down = false
	current.pressure = 0.0
	sampled.emit(current)


func _unhandled_input(event: InputEvent) -> void:
	if _pointer != NO_POINTER or event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			_press(MOUSE, event.position)
	elif event is InputEventScreenTouch and event.pressed:
		_press(event.index, event.position)


func _input(event: InputEvent) -> void:
	if event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if _pointer == NO_POINTER:
		# El evento de apoyar no dice por qué lado: se sabe por el movimiento anterior.
		if event is InputEventMouseMotion:
			current.eraser = event.pen_inverted
			hover_pos = event.position
			can_hover = true
		return
	if _pointer == MOUSE:
		if event is InputEventMouseMotion:
			current.eraser = current.eraser or event.pen_inverted # Hasta levantarlo no cambia
			_move(event.position, event.pressure, event.tilt)
		elif (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT
				and not event.pressed):
			release()
	elif event is InputEventScreenDrag and event.index == _pointer:
		_move(event.position, event.pressure, event.tilt)
	elif event is InputEventScreenTouch and event.index == _pointer and not event.pressed:
		release()


func _press(pointer: int, pos: Vector2) -> void:
	_pointer = pointer
	hover_pos = pos
	if pointer != MOUSE:
		current.eraser = false
		can_hover = false
	_previous_pos = pos
	current.pos = pos
	current.velocity = Vector2.ZERO
	current.tilt = Vector2.ZERO
	current.is_down = true
	# El evento de pulsar no trae presión. Se supone el mismo dispositivo que en el
	# contacto anterior, y los primeros movimientos lo confirman o lo corrigen.
	current.pressure = PEN_START_PRESSURE if _is_pen else SIMULATED_SLOW
	_moves_to_confirm = PEN_CONFIRM_MOVES if _is_pen else 0
	_tilted = false
	_finger = FINGER_START
	if _is_finger():
		current.pressure = _finger
	sampled.emit(current)


func _move(pos: Vector2, pressure: float, tilt: Vector2) -> void:
	_tilted = _tilted or tilt != Vector2.ZERO
	if _is_finger(): # Sin tocar lo que se sabe del lápiz
		current.pos = pos
		hover_pos = pos
		current.pressure = _finger
		sampled.emit(current)
		return
	# Un ratón informa siempre de 0 o de 1 exactos; un lápiz pasa por valores intermedios.
	if (pressure > 0.0 and pressure < 1.0) or tilt != Vector2.ZERO:
		_is_pen = true
		_moves_to_confirm = 0
	elif _moves_to_confirm > 0:
		_moves_to_confirm -= 1
		_is_pen = _moves_to_confirm > 0 and pressure < 1.0
	current.pos = pos
	hover_pos = pos
	current.tilt = tilt
	current.pressure = clampf(pressure, 0.0, 1.0) if _is_pen else _simulated_pressure()
	sampled.emit(current)


func _is_finger() -> bool:
	return finger_by_speed and _pointer >= 0 and not _tilted


func _simulated_pressure() -> float:
	var speed := minf(current.velocity.length() / SIMULATED_FULL_SPEED, 1.0)
	return lerpf(SIMULATED_SLOW, SIMULATED_FAST, speed)
