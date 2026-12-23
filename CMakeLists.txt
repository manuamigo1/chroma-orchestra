cmake_minimum_required(VERSION 3.25)
project(chroma_orchestra LANGUAGES CXX)

# Toolchain fijado en CLAUDE.md: en Windows solo MSVC 2022 (19.30 - 19.49).
if(WIN32 AND (NOT MSVC OR MSVC_VERSION LESS 1930 OR MSVC_VERSION GREATER_EQUAL 1950))
    message(FATAL_ERROR "En Windows se requiere MSVC 2022. Usa: cmake --preset msvc2022")
endif()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

option(BUILD_TESTING "Compilar los tests" ON)
if(BUILD_TESTING)
    enable_testing()
endif()

add_subdirectory(dsp_core)
