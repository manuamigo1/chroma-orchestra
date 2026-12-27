extends RefCounted
## El único sitio del que los tests sacan el puente de verdad: con el altavoz callado desde antes de abrir el dispositivo.
## Todo lo demás (reloj, niveles, exportar) funciona igual. audio_bridge_check.gd vigila que nadie se lo salte.


static func bridge() -> Node:
	var audio: Node = ClassDB.instantiate("AudioBridge")
	audio.set_muted(true)
	return audio


## La app entera, sin añadir todavía al árbol: al entrar en él abre el dispositivo.
static func canvas() -> Node2D:
	var app: Node2D = load("res://scenes/main_canvas.tscn").instantiate()
	app.get_node("AudioBridge").set_muted(true)
	app._muted = true
	return app


## Los tests que podrían sonar: abren el puente por su cuenta o devuelven el sonido.
static func loud_tests() -> PackedStringArray:
	var opens := RegEx.create_from_string("instantiate\\(\"AudioBridge\"\\)|(?<!Fake)AudioBridge\\.new\\(|audio_smoke_test")
	var loud := PackedStringArray()
	for file in DirAccess.get_files_at("res://tests"):
		if file.get_extension() != "gd" or file == "quiet.gd":
			continue
		var code := FileAccess.get_file_as_string("res://tests/" + file)
		var is_real := "quiet.gd" in code # Con el puente falso, callarlo o no da igual
		if (opens.search(code) != null or is_real and "set_muted(false)" in code
				or "main_canvas.tscn" in code and "FakeAudioBridge.new()" not in code):
			loud.append(file)
	return loud
