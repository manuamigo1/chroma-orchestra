extends SceneTree
## El perfil del papel (Slice 22c), en el PC y en silencio: que cada caso enseña lo que dice y
## que la app queda como estaba. Con ventana:
## <consola> --path godot --resolution 1920x1200 --script res://tests/profile_check.gd -- --tablet --diagnostico [--only-looks | --no-looks] [--long] [--shots=<carpeta>]
## Con `--long`, las vueltas y los tiempos de la tablet; sin él, solo comprueba y las cifras no valen.

const Quiet := preload("res://tests/quiet.gd")
const Diagnostics := preload("res://scripts/diagnostics.gd")
const Profile := preload("res://scripts/profile.gd")
const Papers := preload("res://scripts/papers.gd")

var _failures := 0
var _shots := ""
var _app: Node2D


func _initialize() -> void:
	seed(22) # El grano de cada trazo es al azar: así dos pasadas se pueden comparar
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--shots="):
			_shots = argument.trim_prefix("--shots=")
	_run()


func _run() -> void:
	_app = Quiet.canvas()
	_app.works_folder = "" # Nunca las obras del usuario
	_app.memory_path = "user://test_profile.cfg"
	_app.scenes_folder = "user://no_hay"
	_app.show_welcome = false
	root.add_child(_app)
	await _seconds(0.5)
	var meter: Diagnostics
	for child in _app.get_children():
		if child is Diagnostics:
			meter = child
	var profile: Profile = meter._profile
	if "--no-looks" not in OS.get_cmdline_user_args():
		await _check_looks(meter, profile)
	if "--only-looks" in OS.get_cmdline_user_args():
		await _end()
		return
	if "--long" not in OS.get_cmdline_user_args():
		profile.rounds = 1
		profile.watch = 0.1
	profile.folder = OS.get_user_data_dir().path_join("test_profile")
	var paper: int = _app._painting.background.paper
	profile.run()
	await profile.finished
	_check(_app._painting.strokes.is_empty() and _app._painting.background.paper == paper, "Al acabar, el lienzo queda en blanco y con su fondo")
	_check(meter.visible and _app.get_node("UI").visible and _app._stylus.is_processing_unhandled_input(), "  y vuelven el medidor, la barra y el lapiz")
	_check(meter._result.visible and "COMO SE USA" in meter._result_text.text, "  con el resultado a la vista")
	_check(FileAccess.get_file_as_string(profile.path()).length() > 2000, "  y en un archivo")
	await _seconds(0.3)
	await _shot("resultado")
	DirAccess.remove_absolute(profile.path())
	DirAccess.remove_absolute(profile.folder)
	await _end()


func _end() -> void:
	_app.queue_free()
	await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_profile.cfg"))
	print("\n%s (%d fallos)" % ["TODO CORRECTO" if _failures == 0 else "HAY FALLOS", _failures])
	quit(1 if _failures > 0 else 0)


## Las mismas piezas que mide, una a una y con todo parado.
func _check_looks(meter: Diagnostics, profile: Profile) -> void:
	var painting: Node2D = _app._painting
	painting.background.show_paper(Papers.SHEET, 0, Vector2.ZERO, true)
	await profile._paint(Profile.MANY)
	if _app._playing:
		_app.toggle_playing()
	for stroke: Node2D in painting.strokes:
		var each := PackedFloat32Array()
		each.resize(stroke.points.size())
		each.fill(0.8)
		var all: Array[PackedFloat32Array] = [each, each, each]
		stroke.show_shades(all)
	meter.visible = false
	meter.set_process(false)
	await _seconds(4.0) # Seca y con la música parada
	paused = true # Ni la hoja se mece: así dos fotos son del mismo instante
	painting.paints.tell(&"swell", 0.5) # y siempre en el mismo punto del pulso
	painting.paints.tell(&"turn", 0.2)
	for stroke: Node2D in painting.strokes:
		stroke._ink.set_instance_shader_parameter(&"fresh", 0.0)
		for parameter: StringName in [&"activity", &"spark", &"strike"]:
			stroke._tell_ink(parameter, 0.6 if parameter == &"activity" else 0.0)
	painting.background._day.material.set_shader_parameter("clock", 100.0)
	var looks := {}
	for case: Array in [["papel", {}], ["trazos", {count = 20}], ["matices", {count = 20, shades = "todos"}], ["reales", {count = 20, shades = "reales"}],
			["agua", {count = 20, shades = "todos", pieces = ["agua"]}], ["eco", {count = 20, shades = "todos", pieces = ["eco"]}],
			["brisa", {count = 20, shades = "todos", pieces = ["brisa"]}]]:
		looks[case[0]] = await _look(profile, case[1])
	for pair: Array in [["papel", "trazos"], ["trazos", "agua"], ["trazos", "eco"], ["trazos", "brisa"], ["brisa", "matices"]]:
		_check(_compare(looks[pair[0]], looks[pair[1]]) > 20, "Se nota la diferencia entre «%s» y «%s»" % pair)
	var sheet: ShaderMaterial = painting.background._day.material
	for case: Array in [["Papel", {}], ["Colinas", {paper = Papers.HILLS}], ["Niebla", {paper = Papers.MIST}]]:
		var still := await _look(profile, case[1])
		var own := sheet.shader
		sheet.shader = painting.background.DAY_SHEET # La que sabe hacer también la transición
		var apart := _compare(still, await _look(profile, case[1]))
		_check(own != sheet.shader and apart == 0, "%s: la hoja quieta se ve igual que la entera (%d)" % [case[0], apart])
		sheet.shader = own
	var flat := _compare(looks.papel, await _look(profile, {count = 20, ink = "lisa"}))
	_check(flat == 0, "La tinta lisa no pinta nada (%d)" % flat)
	var again := _compare(looks.trazos, await _look(profile, {count = 20}))
	_check(again == 0, "Quitar y poner no deja rastro (%d)" % again)
	for ratio: float in [1.5, 1.0]:
		var small := await _look(profile, {count = 20, scale = ratio})
		var expected := Vector2i((root.get_visible_rect().size * ratio).round())
		_check(small.get_size() == expected, "A otra resolucion, la ventana se pinta a %s" % small.get_size())
		small.resize(looks.trazos.get_width(), looks.trazos.get_height(), Image.INTERPOLATE_BILINEAR)
		var mean: float = looks.trazos.compute_image_metrics(small, false).mean
		_check(mean < 3.0, "  y se ve lo mismo, menos nitido (%.2f niveles de media)" % mean)
	profile._show(Profile.NORMAL)
	paused = false
	meter.visible = true
	meter.set_process(true)
	_check(_app._start_anew(), "Lienzo nuevo para el perfil")


func _look(profile: Profile, look: Dictionary) -> Image:
	profile._show(Profile.NORMAL.merged(look, true))
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var image := RenderingServer.texture_2d_get(RenderingServer.viewport_get_texture(root.get_viewport_rid()))
	image.convert(Image.FORMAT_RGBAH)
	image.linear_to_srgb()
	image.convert(Image.FORMAT_RGB8)
	if not _shots.is_empty():
		image.save_png(_shots.path_join("perfil_%s.png" % "_".join(PackedStringArray(look.values().map(func(one: Variant) -> String: return str(one)))).validate_filename()))
	return image


## Los niveles, de 255, que cambia el píxel que más.
func _compare(a: Image, b: Image) -> int:
	return roundi(a.compute_image_metrics(b, false).max) if a.get_size() == b.get_size() else 255


func _shot(name: String) -> void:
	if not _shots.is_empty():
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(_shots.path_join("perfil_%s.png" % name))


func _seconds(time: float) -> void:
	await create_timer(time).timeout


func _check(ok: bool, label: String) -> void:
	print("[%s] %s" % [" OK " if ok else "FALLO", label])
	if not ok:
		_failures += 1
