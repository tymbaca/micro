cmake_minimum_required(VERSION 3.16)

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(antokha_002)

# Кода на C в проекте нет: прошивка целиком приходит из zig-out/lib.
# Папки main тоже нет, поэтому префаб-библиотеку вставляем сразу в esp-idf-цель.
set(ZIG_LIB "${CMAKE_CURRENT_LIST_DIR}/zig-out/lib/libzig_antokha002.a")
# Первый configure идёт до сборки zig-библиотеки: кладём пустой архив-заглушку,
# настоящий libzig_antokha002.a zig перезапишет до линковки прошивки.
if(NOT EXISTS "${ZIG_LIB}")
    file(MAKE_DIRECTORY "${CMAKE_CURRENT_LIST_DIR}/zig-out/lib")
    execute_process(COMMAND ar rcs "${ZIG_LIB}")
endif()

add_prebuilt_library(zig_antokha002_lib "${ZIG_LIB}")
target_link_libraries(${CMAKE_PROJECT_NAME}.elf PRIVATE zig_antokha002_lib)

# Архив стоит в конце линковки, когда libesp_system.a уже пройдена.
# Объявляем app_main нужным с самого начала.
target_link_options(${CMAKE_PROJECT_NAME}.elf PRIVATE "-Wl,--undefined=app_main")
