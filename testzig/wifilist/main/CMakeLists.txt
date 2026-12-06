# Zig собирает libzig_wifi.a, ESP-IDF её линкует.
# Сборку целиком гоняет ../build.zig, вручную этот CMake обычно не нужен.

idf_component_register(
    SRCS "main.c"
    INCLUDE_DIRS "."
    PRIV_REQUIRES esp_wifi esp_netif nvs_flash esp_event
)

set(ZIG_LIB "${CMAKE_CURRENT_LIST_DIR}/../zig-out/lib/libzig_wifi.a")
if(NOT EXISTS "${ZIG_LIB}")
    message(FATAL_ERROR "нет ${ZIG_LIB} — сначала zig build")
endif()

add_prebuilt_library(zig_wifi_lib "${ZIG_LIB}")
target_link_libraries(${COMPONENT_LIB} INTERFACE zig_wifi_lib)
