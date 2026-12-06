// Заголовок, который gcc препроцессит, а zig translate-c превращает в биндинги.
// Здесь только то, что нужно звать из Zig: IDF сам делает всю работу.

#ifndef ESP_PLATFORM
#define ESP_PLATFORM 1
#endif
#ifndef IDF_VER
#define IDF_VER "v6.1.1"
#endif
#define SOC_MMU_PAGE_SIZE CONFIG_MMU_PAGE_SIZE
#define SOC_XTAL_FREQ_MHZ CONFIG_XTAL_FREQ

#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "driver/gpio.h"
#include "driver/spi_master.h"
#include "esp_lcd_panel_io.h"
#include "esp_lcd_io_spi.h"
#include "esp_heap_caps.h"
