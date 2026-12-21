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
export PATH="$HOME/.local/share/uv/python/cpython-3.12-linux-x86_64-gnu/bin:$PATH"
source ~/esp/esp-idf/export.sh
idf.py build
idf.py -p /dev/ttyACM0 flash monitor
```

Компилятор Odin по умолчанию берётся из `../../Odin/odin`, можно переопределить:
`ODIN=/path/to/odin idf.py build`.
