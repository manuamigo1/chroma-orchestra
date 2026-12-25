# Vídeo .mp4 con el codificador del sistema. Como audio_device, es lo único que conoce su API: dsp_core no se entera.
# Para otra plataforma basta otro .cpp que implemente VideoWriter.
find_package(Threads REQUIRED)

add_library(video_writer STATIC
    src/nv12.cpp
    src/video_export.cpp
    $<IF:$<BOOL:${WIN32}>,src/media_foundation_writer.cpp,src/no_video_writer.cpp>
)
target_include_directories(video_writer PUBLIC include)
target_link_libraries(video_writer PUBLIC dsp_core PRIVATE Threads::Threads)
if(WIN32)
    target_link_libraries(video_writer PRIVATE mfplat mfreadwrite mfuuid ole32 delayimp)
    # Las ediciones N de Windows no traen Media Foundation: sin la carga diferida no se abriría ni la app.
    target_link_options(video_writer INTERFACE /DELAYLOAD:mfplat.dll /DELAYLOAD:mfreadwrite.dll)
endif()
if(MSVC)
    target_compile_options(video_writer PRIVATE /W4 /wd4324 /permissive- /utf-8)
endif()

if(BUILD_TESTING)
    add_executable(video_writer_test tests/video_writer_test.cpp)
    target_include_directories(video_writer_test PRIVATE src)
    target_link_libraries(video_writer_test PRIVATE video_writer)
    if(WIN32)
        target_link_libraries(video_writer_test PRIVATE mfplat mfreadwrite mfuuid ole32 propsys)
    endif()
    if(MSVC)
        target_compile_options(video_writer_test PRIVATE /W4 /wd4324 /permissive- /utf-8)
    endif()
    add_test(NAME video_writer COMMAND video_writer_test)
endif()
