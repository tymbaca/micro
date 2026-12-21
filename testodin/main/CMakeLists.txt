# Прошивка целиком на Odin: app_main экспортируется из main.odin и вызывается
# IDF-шным main_task. Путь до компилятора можно передать через окружение:
# ODIN=/path/to/odin idf.py build

idf_component_register(
    INCLUDE_DIRS "."
    PRIV_REQUIRES esp_driver_gpio
)

if(NOT DEFINED ODIN)
    if(DEFINED ENV{ODIN})
        set(ODIN "$ENV{ODIN}")
    else()
        set(ODIN "${CMAKE_CURRENT_LIST_DIR}/../../Odin/odin")
    endif()
endif()

set(ODIN_SRC "${CMAKE_CURRENT_LIST_DIR}/main.odin")
set(ODIN_OBJ "${CMAKE_CURRENT_BINARY_DIR}/odin.o")
set(ODIN_LIB "${CMAKE_CURRENT_BINARY_DIR}/libodin.a")

# odin build -out:odin без расширения пишет один объектник odin.o
add_custom_command(
    OUTPUT "${ODIN_LIB}"
    COMMAND "${ODIN}" build "${ODIN_SRC}"
            -file
            -target:freestanding_riscv32
            -build-mode:object
            -no-entry-point
            -no-thread-local
            -reloc-mode:static
            -o:speed
            -out:"${CMAKE_CURRENT_BINARY_DIR}/odin"
    COMMAND "${CMAKE_AR}" rcs "${ODIN_LIB}" "${ODIN_OBJ}"
    DEPENDS "${ODIN_SRC}"
    BYPRODUCTS "${ODIN_OBJ}"
    COMMENT "odin: libodin.a"
    VERBATIM
)

add_custom_target(odin_lib_build DEPENDS "${ODIN_LIB}")

add_prebuilt_library(odin_lib "${ODIN_LIB}")
add_dependencies(odin_lib odin_lib_build)
target_link_libraries(${COMPONENT_LIB} INTERFACE odin_lib)
