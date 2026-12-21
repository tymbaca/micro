# Сборка и прошивка testodin (ESP32-C3).
#   make            — собрать и прошить
#   make flash      — то же самое
#   make build      — только собрать
#   make monitor    — открыть монитор порта
#   make flash-monitor — собрать, прошить и открыть монитор
#   make clean      — снести build и sdkconfig
#
# Переопределить порт: make PORT=/dev/ttyUSB0

SHELL := /bin/bash

PORT     ?= /dev/ttyACM0
PY_BIN   ?= $(HOME)/.local/share/uv/python/cpython-3.12-linux-x86_64-gnu/bin
IDF_PATH ?= $(HOME)/esp/esp-idf

# export.sh цепляет первый python3 из PATH, системный 3.14 ему не подходит;
# sg dialout нужен, если группа dialout ещё не применилась в текущей сессии WSL.
IDF = export PATH="$(PY_BIN):$$PATH"; source "$(IDF_PATH)/export.sh" >/dev/null 2>&1; idf.py -p "$(PORT)"
SG  = sg dialout -c

.PHONY: all build flash monitor flash-monitor clean

all: flash

build:
	$(SG) '$(IDF) build'

flash: build
	$(SG) '$(IDF) flash'

monitor:
	$(SG) '$(IDF) monitor'

flash-monitor: flash
	$(SG) '$(IDF) monitor'

clean:
	rm -rf build sdkconfig
