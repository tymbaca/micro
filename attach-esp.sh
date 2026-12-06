#!/usr/bin/env bash
# Пробрасывает USB-порт ESP32-C3 из Windows в WSL через usbipd.
#   ./attach-esp.sh          найти плату по VID:PID и прицепить
#   ./attach-esp.sh 2-3      прицепить конкретный BUSID
# После каждого переподключения платы запускать заново.
set -euo pipefail

VID_PID="${ESP_VID_PID:-303a:1001}" # USB-Serial/JTAG у ESP32-C3

if ! command -v usbipd.exe >/dev/null 2>&1; then
    echo "нет usbipd.exe. Поставь usbipd-win: winget install usbipd" >&2
    exit 1
fi

busid="${1:-}"
if [ -z "$busid" ]; then
    busid=$(usbipd.exe list 2>/dev/null | awk -v id="$VID_PID" '$2 == id { print $1; exit }')
fi
if [ -z "$busid" ]; then
    echo "не нашёл устройство $VID_PID. Видно вот это:" >&2
    usbipd.exe list >&2
    exit 1
fi

line=$(usbipd.exe list 2>/dev/null | awk -v b="$busid" '$1 == b')
if [[ "$line" == *"Not shared"* ]]; then
    echo "$busid не расшарен, делаю bind (нужен админ)..."
    if ! usbipd.exe bind --busid "$busid"; then
        echo "bind не прошёл. Один раз в PowerShell от админа:" >&2
        echo "  usbipd bind --busid $busid" >&2
        exit 1
    fi
fi

# уже прицеплен — usbipd ругнётся, это не ошибка
usbipd.exe attach --wsl --busid "$busid" || true

for _ in $(seq 1 20); do
    port=$(ls /dev/ttyACM* /dev/ttyUSB* 2>/dev/null | head -1 || true)
    if [ -n "$port" ]; then
        echo "порт готов: $port"
        exit 0
    fi
    sleep 0.5
done

echo "прицепил $busid, но /dev/ttyACM* так и не появился" >&2
exit 1
