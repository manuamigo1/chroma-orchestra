extends PanelContainer
## Aviso breve sobre un botón de la barra o de la tira: su nombre y qué se hace con él. Sale tras una pausa
## con el lápiz encima, y nunca mientras se pinta ni con el dedo, que no puede flotar. También cuenta, sin
## esperar, lo que acaba de hacer un botón.

const HintedBar := preload("res://ui/hinted_bar.gd")
const PaperSheet := preload("res://ui/paper_sheet.gd")

const PAUSE := 0.5 # s
const NEXT_PAUSE := 0.12 # Al pasar de un botón a otro con un aviso a la vista
const WARM_TIME := 0.4 # s que dura esa confianza tras apagarse
const FADE_IN := 0.09 # Constantes de tiempo, en segundos
const FADE_OUT := 0.05
const NEWS_TIME := 3.2 # s que se queda lo que acaba de pasar
const GAP := 15.0 # px hasta la barra
const RISE := 6.0 # px que sube al aparecer
const SCREEN_MARGIN := 12.0

var ceiling := INF ## Lo que acaba de pasar se cuenta por encima de aquí: así no tapa la hoja abierta

var _pointed: Control # Bajo el lápiz
var _waited := 0.0
var _warm := 0.0
var _of: Control # El botón del que habla
var _level := 0.0
var _news_left := 0.0
var _teller: HintedBar # Quien lo ha contado

@onready var _name: Label = %Name
@onready var _text: Label = %Text


func _ready() -> void:
	visible = false


func tell(bar: HintedBar) -> void:
	_news_left = NEWS_TIME
	_teller = bar
	_of = bar.announced_at
	_level = 0.0


## El aviso va al revés que la barra: tinta sobre papel, papel sobre tinta.
func show_night(night: float) -> void:
	$Sheet.paint_as = PaperSheet.ink_at(night)
	var letters := PaperSheet.shade(PaperSheet.SHEET, night)
	_name.add_theme_color_override("font_color", letters)
	_text.add_theme_color_override("font_color", Color(letters, 0.86))


## `allowed` es falso mientras el lápiz está apoyado o si no hay lápiz ni ratón.
func update(delta: float, bar: HintedBar, allowed: bool) -> void:
	var button := bar.hovered if allowed and bar.is_visible_in_tree() else null
	if button != _pointed:
		_pointed = button
		_waited = 0.0
	_waited += delta
	_news_left -= delta
	if not allowed: # Ya está pintando
		_news_left = 0.0
	_warm = WARM_TIME if _level > 0.5 else _warm - delta
	var due := button != null and _waited >= (NEXT_PAUSE if _warm > 0.0 else PAUSE)
	var news := _news_left > 0.0 and _teller == bar
	if due and _of != button:
		_of = button
		_level = 0.0
		news = false
		_news_left = 0.0
	var shown := due and _of == button or news
	_level = lerpf(_level, 1.0 if shown else 0.0, 1.0 - exp(-delta / (FADE_IN if shown else FADE_OUT)))
	visible = _level > 0.01
	if not visible:
		return
	if shown: # El texto puede cambiar con el lápiz encima: Pausa y Música son el mismo botón
		var hint := bar.announcement if news else bar.hint_of(_of)
		_name.text = hint[0]
		_text.text = hint[1]
	modulate.a = _level
	reset_size()
	var screen := get_viewport_rect().size
	var box := _of.get_global_rect()
	position = Vector2(clampf(box.get_center().x - 0.5 * size.x, SCREEN_MARGIN, screen.x - size.x - SCREEN_MARGIN),
			minf(bar.get_global_rect().position.y, ceiling if news else INF) - GAP - size.y + RISE * (1.0 - _level)).round()
