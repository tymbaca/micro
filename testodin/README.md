# testodin

ESP32-C3 + Odin (форк с `freestanding_riscv32`): прошивка целиком на Odin,
рантайм ESP-IDF на месте. C-файлов в проекте нет.

- `main/main.odin` — экспортирует `app_main` (`proc "c"`), который вызывает
  `main_task` из IDF; мигает светодиодом на GPIO8 через `gpio_set_level` и
  `vTaskDelay` (foreign-декларации IDF/FreeRTOS).
- `main/CMakeLists.txt` — `odin build -build-mode:object` собирает `odin.o`,
  который линкуется в IDF-прошивку.

## Сборка

```bash
make                 # собрать и прошить
make flash-monitor   # собрать, прошить и открыть монитор
make build           # только собрать
make monitor         # монитор порта (Ctrl+] — выход)
make clean           # снести build и sdkconfig
make PORT=/dev/ttyUSB0   # другой порт
```

Makefile сам подхватывает python 3.12, `~/esp/esp-idf/export.sh` и `sg dialout`.
Компилятор Odin по умолчанию берётся из `../../Odin/odin`, можно переопределить:
`ODIN=/path/to/odin idf.py build`.
