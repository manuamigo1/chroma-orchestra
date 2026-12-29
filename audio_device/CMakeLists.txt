# Salida de audio en vivo. Es el único target que conoce miniaudio.
find_package(Threads REQUIRED)

add_library(audio_device STATIC
    src/audio_device.cpp
    src/miniaudio_impl.cpp
    src/mix_export.cpp
    src/output_tuner.cpp
    src/replay_sound.cpp
    src/stream_health.cpp
)
target_include_directories(audio_device
    PUBLIC include
    PRIVATE ${PROJECT_SOURCE_DIR}/dsp_core/third_party
)
target_link_libraries(audio_device PUBLIC dsp_core PRIVATE Threads::Threads ${CMAKE_DL_LIBS})
# Solo se usa la capa de dispositivo. Deben ser iguales en todos los .cpp del target.
target_compile_definitions(audio_device PRIVATE
    MA_NO_DECODING MA_NO_ENCODING MA_NO_GENERATION
    MA_NO_RESOURCE_MANAGER MA_NO_NODE_GRAPH MA_NO_ENGINE
)
# C4324 avisa del relleno de alignas(64) en SpscQueue, que es intencionado.
if(MSVC)
    target_compile_options(audio_device PRIVATE /permissive- /utf-8)
    set_source_files_properties(src/audio_device.cpp PROPERTIES COMPILE_OPTIONS "/W4;/wd4324")
    set_source_files_properties(src/mix_export.cpp PROPERTIES COMPILE_OPTIONS "/W4;/wd4324")
    set_source_files_properties(src/replay_sound.cpp PROPERTIES COMPILE_OPTIONS "/W4;/wd4324")
endif()

if(BUILD_TESTING)
    add_executable(audio_device_test tests/audio_device_test.cpp)
    target_link_libraries(audio_device_test PRIVATE audio_device)
    if(MSVC)
        target_compile_options(audio_device_test PRIVATE /W4 /wd4324 /permissive- /utf-8)
        target_link_options(audio_device_test PRIVATE /STACK:8388608) # Como dsp_test: en Debug, las escenas temporales no caben
    endif()
    add_test(NAME audio_device COMMAND audio_device_test)
endif()
