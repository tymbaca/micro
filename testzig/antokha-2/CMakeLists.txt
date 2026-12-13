cmake_minimum_required(VERSION 3.16)

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(antokha2)

# Кода на C в проекте нет: прошивка целиком приходит из zig-out/lib.
set(ZIG_LIB "${CMAKE_CURRENT_LIST_DIR}/zig-out/lib/libzig_antokha2.a")
# Первый configure идёт до сборки zig-библиотеки: кладём пустой архив-заглушку,
# настоящий libzig_antokha2.a zig перезапишет до линковки прошивки.
if(NOT EXISTS "${ZIG_LIB}")
    file(MAKE_DIRECTORY "${CMAKE_CURRENT_LIST_DIR}/zig-out/lib")
    execute_process(COMMAND ar rcs "${ZIG_LIB}")
endif()

add_prebuilt_library(zig_antokha2_lib "${ZIG_LIB}")
target_link_libraries(${CMAKE_PROJECT_NAME}.elf PRIVATE zig_antokha2_lib)

# Архив стоит в конце линковки, когда libesp_driver_i2c.a уже пройдена.
# Объявляем её символы нужными с самого начала.
foreach(sym i2c_new_master_bus i2c_master_bus_add_device i2c_master_transmit)
    target_link_options(${CMAKE_PROJECT_NAME}.elf PRIVATE "-Wl,--undefined=${sym}")
endforeach()
