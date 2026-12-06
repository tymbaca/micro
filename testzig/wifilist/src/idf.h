// Заголовок, который gcc препроцессит, а zig translate-c превращает в биндинги.

#ifndef ESP_PLATFORM
#define ESP_PLATFORM 1
#endif
#ifndef IDF_VER
#define IDF_VER "v6.1.1"
#endif
#define SOC_MMU_PAGE_SIZE CONFIG_MMU_PAGE_SIZE
#define SOC_XTAL_FREQ_MHZ CONFIG_XTAL_FREQ

#include "esp_wifi.h"
