extends RefCounted
## Lo provisional de la prueba en la tablet (Slice 22a), hasta que la interfaz se adapte de verdad. En el PC se imita con
## `-- --tablet`. El medidor arranca apagado; con `-- --diagnostico`, a la vista.

const SCENES := "res://escenas_privadas" # Solo están dentro de ese APK, nunca en el repositorio
const BASE := Vector2i(1152, 648) # La ventana para la que está hecha la barra


static func is_here() -> bool:
	return OS.has_feature("mobile") or "--tablet" in OS.get_cmdline_user_args()


static func wants_diagnostics() -> bool:
	return "--diagnostico" in OS.get_cmdline_user_args()


## Todo crece hasta que la barra cabe justa: en una pantalla tan densa, los botones medirían 4 mm. Antes de que nada
## pregunte cuánto mide la ventana.
static func enlarge(window: Window) -> void:
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	window.content_scale_size = BASE


## Donde la app puede escribir sin pedir permisos y se llega por USB: Android/data/<paquete>/files.
static func save_folder(kind: OS.SystemDir) -> String:
	return OS.get_system_dir(kind, false)
