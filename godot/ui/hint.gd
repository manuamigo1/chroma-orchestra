extends PanelContainer
## Aviso breve sobre un botón de la barra: su nombre y qué se hace con él. Sale tras una pausa
## con el lápiz encima, y nunca mientras se pinta ni con el dedo, que no puede flotar.

const Toolbar := preload("res://ui/toolbar.gd")

const PAUSE := 0.5 # s
const NEXT_PAUSE := 0.12 # Al pasar de un botón a otro con un aviso a la vista
const WARM_TIME := 0.4 # s que dura esa confianza tras apagarse
const FADE_IN := 0.09 # Constantes de tiempo, en segundos
const FADE_OUT := 0.05
const GAP := 9.0 # px hasta la barra
const RISE := 6.0 # px que sube al aparecer
const SCREEN_MARGIN := 12.0

var _pointed: Control # Bajo el lápiz
var _waited := 0.0
var _warm := 0.0
var _of: Control # El botón del que habla
var _level := 0.0

@onready var _name: Label = %Name
@onready var _text: Label = %Text


func _ready() -> void:
	visible = false


## `allowed` es falso mientras el lápiz está apoyado o si no hay lápiz ni ratón.
func update(delta: float, toolbar: Toolbar, allowed: bool) -> void:
	var button := toolbar.hovered if allowed and toolbar.is_visible_in_tree() else null
	if button != _pointed:
		_pointed = button
		_waited = 0.0
	_waited += delta
	_warm = WARM_TIME if _level > 0.5 else _warm - delta
	var due := button != null and _waited >= (NEXT_PAUSE if _warm > 0.0 else PAUSE)
	if due and _of != button:
		_of = button
		_level = 0.0
	var shown := due and _of == button
	_level = lerpf(_level, 1.0 if shown else 0.0, 1.0 - exp(-delta / (FADE_IN if shown else FADE_OUT)))
	visible = _level > 0.01
	if not visible:
		return
	if shown: # El texto puede cambiar con el lápiz encima: Pausa y Música son el mismo botón
		var hint := toolbar.hint_of(_of)
		_name.text = hint[0]
		_text.text = hint[1]
	modulate.a = _level
	reset_size()
	var screen := get_viewport_rect().size
	var box := _of.get_global_rect()
	position = Vector2(clampf(box.get_center().x - 0.5 * size.x, SCREEN_MARGIN, screen.x - size.x - SCREEN_MARGIN),
			toolbar.get_global_rect().position.y - GAP - size.y + RISE * (1.0 - _level)).round()
