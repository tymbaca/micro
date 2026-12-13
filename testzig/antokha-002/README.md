# antokha-002

ESP32-C3 + PCA9685: проверка, что драйвер отвечает и серва дёргается.
Каждые 2 секунды канал 0 перекидывается из края в край (1.0 мс ↔ 2.0 мс).

Всё на Zig. Файлов `.c` нет, `src/idf.h` — только список IDF-заголовков,
из него build генерит биндинги в кэш.

## Проводка

| ESP32-C3 | PCA9685 |
|---|---|
| 3V3 | VCC |
| GND | GND |
| GPIO8 | SDA |
| GPIO9 | SCL |
| — | OE → GND |

V+ — отдельное питание серв 5–6 В, минус общий с платой. Серва сигналом —
на канал 0.

## Сборка

Сначала python, потом IDF — export.sh берёт первый `python3` из PATH, и
системный 3.14 venv от IDF не подойдёт:

```bash
export PATH="$HOME/.local/share/uv/python/cpython-3.12-linux-x86_64-gnu/bin:$PATH"
source ~/esp/esp-idf/export.sh
zig build
zig build flash -Dport=/dev/ttyACM0
zig build monitor -Dport=/dev/ttyACM0
```

Если IDF не поднят в текущем шелле, пути передаются флагами:

```bash
zig build -Didf=$HOME/esp/esp-idf \
          -Dpython=$HOME/.local/share/uv/python/cpython-3.12-linux-x86_64-gnu/bin
```

Прошивка: `build/antokha_002.bin`.

## Что менять

`src/main.zig`:

- `CHANNEL` — канал 0..15;
- `MIN_US` / `MAX_US` — крайние положения (гоняй в 1000..2000, чтобы не
  упираться в механический упор);
- `PERIOD_MS` — период перекидывания;
- `PCA_ADDR` — 0x40 или 0x41 (второй драйвер).

Лог:

```
[antokha2] start
[antokha2] pca9685 0x40, prescale 121 -> 50 Hz
[antokha2] channel 0 -> 2000 us
[antokha2] channel 0 -> 1000 us
```

## Заметки

- `src/led_blink.zig` (мигание синим светодиодом на GPIO8) лежит в истории
  git, если понадобится снова: `git show <commit>:testzig/antokha-002/src/main.zig`.
- `spec/leg/bare/spec.yaml` — разводка питания, к этому тесту не относится.
