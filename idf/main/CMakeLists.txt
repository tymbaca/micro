# Zig собирается в статическую библиотеку и линкуется вместе с IDF-компонентом.
# Путь до zig можно передать через окружение: ZIG=/path/to/zig idf.py build

idf_component_register(
    SRCS "main.c"
    INCLUDE_DIRS "."
    PRIV_REQUIRES esp_driver_gpio
)

if(NOT DEFINED ZIG)
    if(DEFINED ENV{ZIG})
        set(ZIG "$ENV{ZIG}")
    else()
        set(ZIG "$ENV{HOME}/opt/zig/zig")
    endif()
endif()

set(ZIG_SRC "${CMAKE_CURRENT_LIST_DIR}/zig/led.zig")
set(ZIG_LIB "${CMAKE_CURRENT_BINARY_DIR}/libzig_led.a")

add_custom_command(
    OUTPUT "${ZIG_LIB}"
    COMMAND "${ZIG}" build-lib "${ZIG_SRC}"
            -target riscv32-freestanding-eabi
            -mcpu generic_rv32+m+c
            -O small
            --name zig_led
            -femit-bin=${ZIG_LIB}
    DEPENDS "${ZIG_SRC}"
    COMMENT "zig: libzig_led.a"
    VERBATIM
)

add_custom_target(zig_led DEPENDS "${ZIG_LIB}")

add_prebuilt_library(zig_led_lib "${ZIG_LIB}")
add_dependencies(zig_led_lib zig_led)
target_link_libraries(${COMPONENT_LIB} INTERFACE zig_led_lib)
