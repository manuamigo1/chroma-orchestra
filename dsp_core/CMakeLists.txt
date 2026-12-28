# dsp_core: sin Godot, sin godot-cpp y sin miniaudio (regla 1 de CLAUDE.md).
add_library(dsp_core STATIC
    src/engine.cpp
    src/bow.cpp
    src/bow_take.cpp
    src/pluck.cpp
    src/breath.cpp
    src/mirror_voice.cpp
    src/room.cpp
    src/send_fx.cpp
    src/own_scenes.cpp
    src/scene_arranger.cpp
    src/scene_file.cpp
    src/piece.cpp
    src/offline_render.cpp
    src/score_recorder.cpp
    src/wav_file.cpp
)
target_include_directories(dsp_core PUBLIC include)
target_compile_features(dsp_core PUBLIC cxx_std_20)

if(MSVC)
    target_compile_options(dsp_core PRIVATE /W4 /permissive- /utf-8)
else()
    target_compile_options(dsp_core PRIVATE -Wall -Wextra)
endif()

if(BUILD_TESTING)
    add_executable(dsp_test tests/dsp_test.cpp)
    target_link_libraries(dsp_test PRIVATE dsp_core)
    if(MSVC)
        target_compile_options(dsp_test PRIVATE /W4 /permissive- /utf-8)
        # En Debug, MSVC reserva a la vez todas las escenas temporales de una función.
        target_link_options(dsp_test PRIVATE /STACK:8388608)
    endif()

    # Las piezas libres de derechos que lleva la app.
    target_compile_definitions(dsp_test PRIVATE CHROMA_PIECES_DIR="${PROJECT_SOURCE_DIR}/godot/pieces")

    file(MAKE_DIRECTORY ${PROJECT_SOURCE_DIR}/out)
    foreach(group basico render transiciones voces capas instrumentos volumen conjunto lienzo
                  escenas cambio escena1 escena2 escena3 escena4 densa respira tacto minuto0 minuto3
                  gesto compas borrar contraste mezcla7 actividad pedal
                  color acorde motivo mascara huecos herramientas slice11
                  agua eco brisa matices slice12 espejo reflejo slice12b
                  secciones costuras suite slice13
                  sala mono ataque arco
                  niveles exportar partitura pieza
                  frotar arcos mano slice19a viola slice21a soplo sopladas slice21c
                  pulsar pulso slice20a slice19c apagar)
        add_test(NAME dsp_${group}
                 COMMAND dsp_test ${PROJECT_SOURCE_DIR}/out/test_viola.wav ${group})
    endforeach()
endif()
