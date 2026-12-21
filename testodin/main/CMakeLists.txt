# Прошивка целиком на Odin: app_main экспортируется из main.odin и вызывается
# IDF-шным main_task. Компилятор odin должен быть в PATH.

set(ODIN_SRC "${CMAKE_CURRENT_LIST_DIR}/main.odin")
set(ODIN_OBJ "${CMAKE_CURRENT_BINARY_DIR}/odin.o")

# Готовый объектник идёт в SRCS компонента как внешний: попадает в libmain.a
# и линкуется по обычным правилам IDF, без --undefined=app_main.
idf_component_register(
    SRCS "${ODIN_OBJ}"
    INCLUDE_DIRS "."
    PRIV_REQUIRES esp_driver_gpio
)

# Предварительный проход IDF (component_get_requirements) исполняет CMakeLists
# в script-режиме, где команды сборки запрещены.
if(NOT CMAKE_BUILD_EARLY_EXPANSION)
    set_source_files_properties("${ODIN_OBJ}" PROPERTIES
        GENERATED TRUE
        EXTERNAL_OBJECT TRUE
    )

    # odin build -out:odin без расширения пишет один объектник odin.o
    add_custom_command(
        OUTPUT "${ODIN_OBJ}"
        COMMAND odin build "${ODIN_SRC}"
                -file
                -target:freestanding_riscv32
                -build-mode:object
                -no-entry-point
                -no-thread-local
                -reloc-mode:static
                -o:speed
                -out:"${CMAKE_CURRENT_BINARY_DIR}/odin"
        DEPENDS "${ODIN_SRC}"
        COMMENT "odin: odin.o"
        VERBATIM
    )
endif()
