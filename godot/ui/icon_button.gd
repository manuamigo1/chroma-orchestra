@tool
extends Button
## Botón de la barra. Los iconos y las marcas de los instrumentos están dibujados en blanco en art/ui/
## (tools/bake_art.py); aquí se tiñen de lápiz, de tiza o de su color.

const PaperSheet := preload("res://ui/paper_sheet.gd")

enum Icon { PLAY, PAUSE, LAND, PAPER, ERASER, UNDO, CLEAR, BLOT, SKY, HILL, GRASS, FIGURE, BOOK, DEFORM, SHADES, TOUCH, NONE, SOUND, MUTED, WATER, ECHO, BREEZE, MIRROR_1, MIRROR_2, MIRROR_4, MIRROR_6, MIRROR_8, BALANCE, EVEN, SAVE, REPLAY, FILM, BACK, REDO, GRAPHITE }

const ICONS := preload("res://art/ui/icons.png")
const MARKS := preload("res://art/ui/marks.png")
const ICON_COLUMNS := 8

@export var icon_kind := Icon.NONE:
	set(value):
		icon_kind = value
		queue_redraw()
@export var icon_size := 26.0
var icon_shift := 0.0 ## px: a un lado, para dejar sitio a un nombre
## La marca de un instrumento, de 0 a 4, o una gota; con ella no hay icono.
@export var mark := -1
@export var tint := Color.WHITE: ## El color de la marca
	set(value):
		tint = value
		queue_redraw()
## Un hilo que cruza la marca: el toque de arco.
var is_strung := false:
	set(value):
		if is_strung != value:
			is_strung = value
			queue_redraw()
## Otras dos, pequeñas, a los lados: el toque de gotas sueltas.
var is_loose := false:
	set(value):
		if is_loose != value:
			is_loose = value
			queue_redraw()
## Punto de aviso en la esquina; transparente, no se ve.
var badge := Color.TRANSPARENT:
	set(value):
		if badge != value:
			badge = value
			queue_redraw()
## Un trazo a lápiz que se va cerrando alrededor, en [0, 1]; -1, no hay.
var progress := -1.0:
	set(value):
		if progress != value:
			progress = value
			queue_redraw()
var night := 0.0:
	set(value):
		if night != value:
			night = value
			queue_redraw()


func _init() -> void:
	flat = true
	focus_mode = FOCUS_NONE
	texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	for style in ["normal", "pressed", "hover", "hover_pressed", "disabled"]:
		add_theme_stylebox_override(style, StyleBoxEmpty.new())


func _draw() -> void:
	var middle := size * 0.5
	var ink := PaperSheet.ink_at(night)
	var lively := is_hovered() and not disabled
	if lively and not button_pressed:
		middle.y -= 1.5
	if mark >= 0:
		var side := icon_size * (0.88 if button_pressed else (1.08 if lively else 1.0))
		draw_texture_rect_region(MARKS, Rect2(middle - Vector2.ONE * side * 0.5, Vector2.ONE * side), Rect2(120.0 * mark, 0.0, 120.0, 120.0), tint)
		if is_strung: # Un poco combado, y sobresale por los dos lados
			var string := PackedVector2Array()
			for i in 13:
				var t := i / 12.0
				string.append(middle + side * Vector2(lerpf(-0.56, 0.56, t), lerpf(0.36, -0.30, t) - 0.10 * sin(PI * t)))
			draw_polyline(string, ink, 1.8, true)
		if is_loose:
			for drop: Vector3 in [Vector3(-0.42, 0.20, 0.08), Vector3(0.36, -0.24, 0.10)]:
				draw_circle(middle + side * Vector2(drop.x, drop.y), side * drop.z, tint, true, -1.0, true)
		if button_pressed: # Rodeada a lápiz
			var ring := PackedVector2Array()
			for i in 41:
				var a := i / 40.0 * TAU
				var reach := 0.60 * icon_size * (1.0 + 0.045 * sin(2.0 * a + mark) + 0.03 * sin(3.0 * a + 1.0))
				ring.append(size * 0.5 + Vector2.from_angle(a) * reach)
			draw_polyline(ring, ink, 2.0, true)
	else:
		if button_pressed and toggle_mode and icon_kind != Icon.NONE:
			PaperSheet.paint(self, Rect2(Vector2.ZERO, size).grow(-1.0), 13.0, float(icon_kind), night, PaperSheet.shade(PaperSheet.PICKED, night))
		if icon_kind != Icon.NONE:
			var cell := ICONS.get_width() / float(ICON_COLUMNS)
			draw_texture_rect_region(ICONS, Rect2(middle + Vector2(icon_shift, 0.0) - Vector2.ONE * icon_size * 0.5, Vector2.ONE * icon_size),
					Rect2(Vector2(icon_kind % ICON_COLUMNS, icon_kind / ICON_COLUMNS) * cell, Vector2.ONE * cell),
					Color(ink, 0.28 if disabled else (1.0 if lively or button_pressed else 0.86)))
	if progress >= 0.0:
		var arc := PackedVector2Array()
		var steps := maxi(ceili(48.0 * progress), 1)
		for i in steps + 1:
			var a := i / float(steps) * maxf(progress, 0.02) * TAU
			arc.append(size * 0.5 + Vector2.from_angle(a - 0.5 * PI) * (0.5 * minf(size.x, size.y) - 2.0) * (1.0 + 0.03 * sin(2.0 * a) + 0.02 * sin(3.0 * a + 1.0)))
		draw_polyline(arc, ink, 2.2, true)
	if badge.a > 0.0:
		var corner := Vector2(size.x - 7.0, 7.0)
		draw_circle(corner, 5.5, Color(ink, badge.a), true, -1.0, true)
		draw_circle(corner, 4.0, badge, true, -1.0, true)
