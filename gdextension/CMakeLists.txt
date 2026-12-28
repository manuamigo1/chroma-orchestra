# GDExtension: puente entre Godot y audio_device, y la malla de los matices.
if(NOT EXISTS ${CMAKE_CURRENT_SOURCE_DIR}/godot-cpp/CMakeLists.txt)
    message(FATAL_ERROR "Falta godot-cpp. Ejecuta: git submodule update --init")
endif()

# Debe coincidir con la versión de Godot fijada en CLAUDE.md.
set(GODOTCPP_API_VERSION "4.8" CACHE STRING "Version de la API de Godot" FORCE)
# Comparte cabeceras de la STL con dsp_core: el modo de excepciones debe ser el mismo.
set(GODOTCPP_DISABLE_EXCEPTIONS OFF CACHE BOOL "" FORCE)
add_subdirectory(godot-cpp)

add_library(chroma_gdextension SHARED
    src/audio_bridge.cpp
    src/bow_take.cpp
    src/register_types.cpp
    src/safe_file.cpp
    src/score_bridge.cpp
    src/stroke_halo.cpp
)
target_link_libraries(chroma_gdextension PRIVATE godot-cpp audio_device video_writer)

# El nombre debe coincidir con godot/bin/chroma.gdextension.
get_target_property(suffix godot-cpp GODOTCPP_SUFFIX)
set(output_dir "$<1:${PROJECT_SOURCE_DIR}/godot/bin>")
set_target_properties(chroma_gdextension PROPERTIES
    PREFIX "lib"
    OUTPUT_NAME "chroma${suffix}"
    CXX_VISIBILITY_PRESET hidden
    RUNTIME_OUTPUT_DIRECTORY "${output_dir}" # DLL
    LIBRARY_OUTPUT_DIRECTORY "${output_dir}" # .so / .dylib
)
