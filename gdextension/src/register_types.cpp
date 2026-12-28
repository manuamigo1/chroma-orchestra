#include <gdextension_interface.h>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>

#include "audio_bridge.h"
#include "bow_take.h"
#include "safe_file.h"
#include "score_bridge.h"
#include "stroke_halo.h"

namespace {

void initialize(godot::ModuleInitializationLevel level) {
    if (level != godot::MODULE_INITIALIZATION_LEVEL_SCENE) return;
    GDREGISTER_CLASS(ScoreBridge); // Antes: el puente la devuelve
    GDREGISTER_CLASS(AudioBridge);
    GDREGISTER_CLASS(BowTake);
    GDREGISTER_CLASS(StrokeHalo);
    GDREGISTER_ABSTRACT_CLASS(SafeFile);
}

void uninitialize(godot::ModuleInitializationLevel) {}

} // namespace

extern "C" GDExtensionBool GDE_EXPORT chroma_library_init(
    GDExtensionInterfaceGetProcAddress get_proc_address, GDExtensionClassLibraryPtr library,
    GDExtensionInitialization* initialization) {
    godot::GDExtensionBinding::InitObject init(get_proc_address, library, initialization);
    init.register_initializer(initialize);
    init.register_terminator(uninitialize);
    init.set_minimum_library_initialization_level(godot::MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}
