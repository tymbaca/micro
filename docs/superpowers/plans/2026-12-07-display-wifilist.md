# display: список WiFi на ST7735S — план

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Вместо шарика — скан WiFi каждые 10 с и вывод топа сетей на экран 128x160.

**Architecture:** Всё в `src/display.zig` (без C). Шрифт 5x7 таблицей в `src/font5x7.zig`. Кадр: заголовок `wifi N` + до 9 сетей, по 2 строки (SSID, `-62 dBm ch11`). Скан блокирующий, перед ним рисуется метка `scan`.

**Tech Stack:** Zig 0.17.1, ESP-IDF v6.1.1 (`esp_wifi`, `nvs_flash`, `esp_lcd`), ST7735S 128x160.

**Spec:** `docs/superpowers/specs/2026-12-07-display-ball-design.md`

## Global Constraints

- Без C: `app_main`, WiFi, отрисовка — в Zig.
- Шрифт 5x7 (6x8 px на символ), ASCII 0x20..0x7e, остальное — `?`.
- 128x160, RGB565 big-endian в буфере, полный кадр через `esp_lcd_panel_io_tx_color`.
- Топ-10 сетей по RSSI, на экран влезает 9. Пустой SSID — `<hidden>`.
- Сборка: `zig build`, прошивка `zig build flash`.

## Review Focus

- WiFi не стартует без NVS → `nvs_flash_erase` + повтор.
- `esp_wifi_scan_start` возвращает ошибку при повторном вызове раньше 2 с → интервал 10 с.
- Длинный SSID вылезает за экран → обрезка по 21 символу.
- Непечатаемые байты в SSID → `?`.
- Падение из-за RAM (fb 40 КБ + WiFi буферы) → проверять лог загрузки.

---

### Task 1: Шрифт и текст на экране

**Files:** Create `src/font5x7.zig`; Modify `src/display.zig`

- [ ] Таблица глифов 95x5 (Adafruit 5x7, BSD) — сгенерирована скриптом из `glcdfont.c`.
- [ ] `putPixel`, `fillRect`, `drawChar`, `drawText` (границы, `?` для не-ASCII).
- [ ] Проверка: `zig build`, на экране заголовок `wifi 0` на чёрном фоне.

### Task 2: WiFi init + scan

**Files:** Modify `src/idf.h`, `src/display.zig`

- [ ] `idf.h`: `esp_wifi.h`, `nvs_flash.h`.
- [ ] `wifiCfg()` — значения `WIFI_INIT_CONFIG_DEFAULT()` вручную (translate-c не может инициализировать константу с extern-полями).
- [ ] `wifiInit()`: nvs init/erase, `esp_wifi_init`, mode STA, start.
- [ ] `scan()`: блокирующий скан, до 20 записей, сортировка по RSSI.
- [ ] Проверка: в логе `[display] wifi ok`, `найдено N`.

### Task 3: Отрисовка списка

**Files:** Modify `src/display.zig`

- [ ] `render(n, scanning)`: заголовок + 9 сетей по 2 строки.
- [ ] Цикл: `render(old)` → `scan` → `render(new)` → `vTaskDelay` 10 с.
- [ ] Шар и его константы удалены.
- [ ] Проверка: `zig build flash`, список сетей на экране, раз в 10 с обновляется.
