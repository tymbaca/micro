cmake_minimum_required(VERSION 3.16)

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(display)

# Кода на C в проекте нет: прошивка целиком приходит из zig-out/lib.
# Папки main тоже нет, поэтому префаб-библиотеку вставляем сразу в esp-idf-цель.
set(ZIG_LIB "${CMAKE_CURRENT_LIST_DIR}/zig-out/lib/libzig_display.a")
# Первый configure идёт до сборки zig-библиотеки: кладём пустой архив-заглушку,
# настоящий libzig_display.a zig перезапишет до линковки прошивки.
if(NOT EXISTS "${ZIG_LIB}")
    file(MAKE_DIRECTORY "${CMAKE_CURRENT_LIST_DIR}/zig-out/lib")
    execute_process(COMMAND ar rcs "${ZIG_LIB}")
endif()

add_prebuilt_library(zig_display_lib "${ZIG_LIB}")
target_link_libraries(${CMAKE_PROJECT_NAME}.elf PRIVATE zig_display_lib)

# Архив стоит в конце линковки, когда libesp_lcd.a уже пройдена.
# Объявляем её символы нужными с самого начала.
foreach(sym esp_lcd_new_panel_io_spi esp_lcd_panel_io_tx_param esp_lcd_panel_io_tx_color)
    target_link_options(${CMAKE_PROJECT_NAME}.elf PRIVATE "-Wl,--undefined=${sym}")
endforeach()
