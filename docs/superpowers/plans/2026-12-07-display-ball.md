# display: шарик на ST7735S — план

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Проект `testzig/display` для ESP32-C3, который выводит на 128x160 ST7735S шарик, летающий и отскакивающий от краёв.

**Architecture:** C-часть на ESP-IDF поднимает SPI2, `esp_lcd_panel_io_spi` и свой драйвер панели `st7735.c` (вкладка `esp_lcd_panel_t`). Zig-задача держит физику шарика, рисует кадр 128x160 RGB565 в DMA-буфер и отдаёт его через `esp_lcd_panel_draw_bitmap`.

**Tech Stack:** Zig 0.17.1 (freestanding riscv32-esp, статическая библиотека), ESP-IDF v6.1.1 (`esp_lcd`, `spi_master`), esptool для прошивки.

**Spec:** `docs/superpowers/specs/2026-12-07-display-ball-design.md`

## Global Constraints

- Цель: esp32c3, Zig 0.17.1, IDF v6.1.1, Python из `~/esp/esp-idf/../` — как в `testzig/wifilist/build.zig`, не менять общую схему сборки.
- Пины: SCK=GPIO6, SDA=GPIO7, CS=GPIO10, DC=GPIO1, RST=GPIO0, BL=GPIO5. Не использовать GPIO2/8/9/18/19.
- Размер экрана 128x160, RGB565, байты big-endian в буфере.
- Команды сборки: `zig build`, `zig build flash`. Порт по умолчанию `/dev/ttyACM0`, переопределяется `-Dport=`.
- Тесты — аппаратные: сборка + прошивка + визуальная проверка. Никаких юнит-тестов.

## Review Focus

- Картинка зеркальная или смещена на 1-2 px → правится `MADCTL`/`gap` в `st7735.c`, значения вынести в константы.
- Цвета инвертированы или красный/синий поменяны местами → `invert_color`/`rgb_ele_order`.
- Шарик залипает в углу после отскока → физика на целочисленных координатах с проверкой границ.
- Экран белый/мусор → SPI-режим, DC, частота, init-последовательность.
- Прошивка не стартует или ребутится → консоль `USB_SERIAL_JTAG`, стек задачи.

---

### Task 1: Каркас проекта и пустая сборка

**Files:**
- Create: `testzig/display/.gitignore`, `build.zig`, `build.zig.zon`, `CMakeLists.txt`, `sdkconfig.defaults`
- Create: `testzig/display/src/idf.h`, `src/display.zig`
- Create: `testzig/display/main/CMakeLists.txt`, `main/display.h`, `main/main.c`

**Interfaces:**
- Produces: `zig_display_task(void *arg)` — экспортируется из `src/display.zig`, пока пустая заглушка с `vTaskDelay`; `zig_display_ctx_t` из `main/display.h`; `libzig_display.a` в `zig-out/lib/`.

- [ ] **Step 1: Скопировать схему сборки из wifilist**

`build.zig` — копия `testzig/wifilist/build.zig` с заменой: `name = "zig_display"`, root `src/display.zig`, `project()` в `CMakeLists.txt` → `display`, дефолты `-Dport`. `build.zig.zon`: `.name = .display`, fingerprint любой новый, `paths` = build.zig, build.zig.zon, src, main.
`sdkconfig.defaults`: `CONFIG_IDF_TARGET="esp32c3"`, `CONFIG_ESPTOOLPY_FLASHSIZE_4MB=y`, `CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG=y`.
`.gitignore`: `.zig-cache/`, `zig-out/`, `build/`, `sdkconfig`, `sdkconfig.old`.

- [ ] **Step 2: Заголовки и заглушки**

`main/display.h`:
```c
#pragma once
#include "esp_lcd_types.h"
typedef struct {
    esp_lcd_panel_handle_t panel;
    uint16_t *fb;
    int w, h;
} zig_display_ctx_t;
```
`src/idf.h`: `#define ESP_PLATFORM 1`, `#define IDF_VER "v6.1.1"`, `#define SOC_MMU_PAGE_SIZE CONFIG_MMU_PAGE_SIZE`, `#define SOC_XTAL_FREQ_MHZ CONFIG_XTAL_FREQ`, затем `#include "esp_lcd_panel_ops.h"`, `"esp_lcd_io_spi.h"`, `"esp_heap_caps.h"`, `"freertos/FreeRTOS.h"`, `"freertos/task.h"`, `"display.h"`.
`src/display.zig`: `const c = @import("c");` `export fn zig_display_task(arg: ?*anyopaque) void { _ = arg; while (true) c.vTaskDelay(1000); }`
`main/main.c`: `app_main` пишет `printf("display boot\n")` через `fflush`/`vTaskDelay` и больше ничего.
`main/CMakeLists.txt`: `idf_component_register(SRCS "main.c" INCLUDE_DIRS "." PRIV_REQUIRES esp_lcd esp_driver_spi esp_driver_gpio)` + блок подключения `libzig_display.a` (как в wifilist).

- [ ] **Step 3: Собрать**

Run: `cd testzig/display && zig build`
Expected: `zig-out/lib/libzig_display.a` есть, `build/display.bin` есть, ошибок нет.

- [ ] **Step 4: Прошить и посмотреть лог**

Run: `zig build flash monitor` (Ctrl+] выход)
Expected: в логе `display boot`.

- [ ] **Step 5: Коммит**

```bash
git add testzig/display && git commit -m "display: каркас проекта на IDF + Zig"
```
(если репозиторий не git — пропустить)

---

### Task 2: Драйвер ST7735S и заливка экрана

**Files:**
- Create: `testzig/display/main/st7735.h`, `main/st7735.c`
- Modify: `testzig/display/main/main.c`, `main/CMakeLists.txt`

**Interfaces:**
- Consumes: `zig_display_ctx_t` из `main/display.h`.
- Produces: `esp_err_t st7735_new_panel(const esp_lcd_panel_io_handle_t io, const esp_lcd_panel_dev_config_t *cfg, esp_lcd_panel_handle_t *ret_panel);` — `main.c` создаёт ctx только после успешного `esp_lcd_panel_init`.

- [ ] **Step 1: Написать `st7735.c`**

По структуре `esp_lcd_panel_st7789.c`: `typedef struct { esp_lcd_panel_t base; esp_lcd_panel_io_handle_t io; gpio_num_t reset_gpio_num; bool reset_level; int x_gap, y_gap; } st7735_panel_t;`
Реализовать: `reset` (gpio high/low 100 ms), `init` (последовательность: `0x01` SWRESET +120 ms, `0x11` SLPOUT +120 ms, `0xB1 0x01 0x2C 0x2D`, `0xB2 0x01 0x2C 0x2D`, `0xB3 0x01 0x2C 0x2D 0x01 0x2C 0x2D`, `0xB4 0x07`, `0xC0 0xA2 0x02 0x84`, `0xC1 0xC5`, `0xC2 0x0A 0x00`, `0xC3 0x8A 0x2A`, `0xC4 0x8A 0xEE`, `0xC5 0x0E`, `0x20` INVOFF, `0x36 0xC8` MADCTL, `0x3A 0x05` COLMOD, `0xE0`+16 gamma, `0xE1`+16 gamma, `0x13` NORON, `0x29` DISPON +100 ms), `draw_bitmap` (CASET/RASET с `x_gap`/`y_gap`, затем `esp_lcd_panel_io_tx_color`), `del`, `mirror`, `swap_xy`, `invert_color` (`0x21`/`0x20` + переинициализация MADCTL), `set_gap`, `disp_on_off`.
`esp_lcd_panel_ops.h` требует `draw_bitmap`; `set_brightness` и `disp_sleep` можно оставить `NULL`.
Константы `ST7735_MADCTL`, `ST7735_X_GAP`, `ST7735_Y_GAP` — в начале файла.
`st7735.h`: `#pragma once`, `#include "esp_lcd_panel_io.h"`, `#include "esp_lcd_panel_dev.h"`, объявление `st7735_new_panel`.

- [ ] **Step 2: Поднять шину и панель в `main.c`**

```c
spi_bus_config_t bus = { .sclk_io_num = 6, .mosi_io_num = 7, .miso_io_num = -1,
                         .quadwp_io_num = -1, .quadhd_io_num = -1, .max_transfer_sz = 128*160*2 };
spi_bus_initialize(SPI2_HOST, &bus, SPI_DMA_CH_AUTO);
esp_lcd_panel_io_spi_config_t io_cfg = { .cs_gpio_num = 10, .dc_gpio_num = 1, .spi_mode = 0,
    .pclk_hz = 40*1000*1000, .trans_queue_depth = 10, .lcd_cmd_bits = 8, .lcd_param_bits = 8 };
esp_lcd_new_panel_io_spi(SPI2_HOST, &io_cfg, &io);
esp_lcd_panel_dev_config_t pcfg = { .reset_gpio_num = 0, .rgb_ele_order = LCD_RGB_ELEMENT_ORDER_RGB,
                                    .bits_per_pixel = 16 };
st7735_new_panel(io, &pcfg, &panel);
esp_lcd_panel_reset(panel); esp_lcd_panel_init(panel);
esp_lcd_panel_invert_color(panel, true); esp_lcd_panel_disp_on_off(panel, true);
```
BL: `gpio_config` на GPIO5 output, `gpio_set_level(5, 1)`.
Буфер: `heap_caps_malloc(128*160*2, MALLOC_CAP_DMA)`.

- [ ] **Step 3: Однотонная заливка для проверки**

Перед стартом задачи в `main.c` заполнить буфер цветом (0xF800 в big-endian, т.е. байты `0xF8,0x00`) и вызвать `esp_lcd_panel_draw_bitmap(panel, 0, 0, 128, 160, fb)`, `vTaskDelay(pdMS_TO_TICKS(1000))`.
Ожидаемо: экран красный (если синий — поменять порядок байт, если белый — смотреть init/SPI).

- [ ] **Step 4: Собрать и прошить**

Run: `cd testzig/display && zig build flash monitor`
Expected: чистый красный экран, в логе нет `esp_lcd: ...` ошибок.

- [ ] **Step 5: Коммит**

```bash
git add testzig/display && git commit -m "display: драйвер ST7735S и проверочная заливка"
```

---

### Task 3: Шарик на Zig

**Files:**
- Modify: `testzig/display/src/display.zig`, `testzig/display/main/main.c`

**Interfaces:**
- Consumes: `zig_display_task`, `zig_display_ctx_t` (panel/fb/w/h).
- Produces: готовое приложение.

- [ ] **Step 1: Написать `src/display.zig`**

```zig
const BALL_R: i32 = 6;
const STEP: i32 = 3;          // px за кадр, fixed 8.8 -> 3*256
const FRAME_MS: u32 = 33;
```
Состояние: `x: i32 = 64*256`, `y: i32 = 80*256`, `vx: i32 = 2*256`, `vy: i32 = 1.5*256`. Позиция — центр в fixed 8.8.
Кадр: `@memset(fb, bg)` (bg = 0x0000), закрасить круг квадратом/по пикселям (проверка `dx*dx + dy*dy <= r*r`), конвертировать цвет в big-endian при записи (`0xFFFF`), затем `c.esp_lcd_panel_draw_bitmap(ctx.panel, 0, 0, ctx.w, ctx.h, @ptrCast(ctx.fb))`, `c.vTaskDelay(pdMS_TO_TICKS(FRAME_MS))`.
Границы: если `x - r < 0` или `x + r > w*256` — инвертировать `vx` и зажать в границы.
Цвет шарика циклически меняется при отскоке из списка `{0xF800, 0x07E0, 0x001F, 0xFFE0, 0xF81F, 0x07FF}`.

- [ ] **Step 2: Запустить задачу из `main.c`**

`xTaskCreate(zig_display_task, "zig_display", 4096, &ctx, 5, NULL);` после инициализации панели; заливку из Task 2 убрать.

- [ ] **Step 3: Собрать, прошить, проверить**

Run: `cd testzig/display && zig build flash monitor`
Expected: шарик летает, отскакивает от всех четырёх краёв, не выходит за границы, картинка без мусора и не мигает.

- [ ] **Step 4: Коммит**

```bash
git add testzig/display && git commit -m "display: шарик с отскоками"
```

---

### Task 4: Подгонка под панель

**Files:**
- Modify: `testzig/display/main/st7735.c` (константы `ST7735_MADCTL`, `ST7735_X_GAP`, `ST7735_Y_GAP`), при необходимости `src/display.zig` (`FRAME_MS`, скорость).

- [ ] **Step 1: Проверить ориентацию и смещение**

Если картинка зеркальна по X/Y — поправить MADCTL-биты (`MX 0x40`, `MY 0x80`, `MV 0x20`). Если сдвинута — `gap` 0..2 px. Пересобрать, прошить, убедиться, что шарик касается краёв ровно.

- [ ] **Step 2: Подобрать скорость, если нужно**

`FRAME_MS` 33 → 25/50, скорость 1.5-3 px/кадр.

- [ ] **Step 3: Коммит**

```bash
git add testzig/display && git commit -m "display: подгонка ориентации и скорости"
```
