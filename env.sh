#!/usr/bin/env bash
# source ./env.sh   (bash или zsh)
# активирует .venv с esptool и находит порт платы

if [ -n "${ZSH_VERSION:-}" ]; then
  _esp_src="${(%):-%x}"
elif [ -n "${BASH_VERSION:-}" ]; then
  _esp_src="${BASH_SOURCE[0]}"
  if [ "$_esp_src" = "$0" ]; then
    echo "этот файл надо source-ить, а не запускать:" >&2
    echo "  source ./env.sh" >&2
    unset _esp_src
    return 1 2>/dev/null || exit 1
  fi
else
  echo "env.sh: нужен bash или zsh" >&2
  return 1 2>/dev/null || exit 1
fi

_esp_root=$(cd "$(dirname "$_esp_src")" && pwd)
unset _esp_src

if [ ! -f "$_esp_root/.venv/bin/activate" ]; then
  echo "нет .venv, создай:" >&2
  echo "  python3 -m venv .venv && .venv/bin/pip install esptool" >&2
  unset _esp_root
  return 1
fi

# shellcheck disable=SC1091
source "$_esp_root/.venv/bin/activate"
export ESP_ROOT="$_esp_root"
unset _esp_root

ESP_PORT=$(find /dev -maxdepth 1 \( -name 'ttyUSB*' -o -name 'ttyACM*' \) 2>/dev/null | sort | head -n 1)
export ESP_PORT

if [ -z "$ESP_PORT" ]; then
  echo "порт не найден: /dev/ttyUSB* и /dev/ttyACM* пустые" >&2
  echo "на windows: usbipd attach --wsl --busid <BUSID>" >&2
elif [ -r "$ESP_PORT" ] && [ -w "$ESP_PORT" ]; then
  echo "ESP_PORT=$ESP_PORT ok"
elif getent group dialout | cut -d: -f4 | tr ',' '\n' | grep -qx "$(id -un)"; then
  echo "ESP_PORT=$ESP_PORT — ты в dialout, но группа применится после перезапуска wsl" >&2
  echo "сейчас так: sg dialout -c 'esptool -p $ESP_PORT flash-id'" >&2
  echo "или на windows: wsl --shutdown и открыть заново" >&2
else
  echo "нет прав на $ESP_PORT, добавь себя:" >&2
  echo "  sudo usermod -aG dialout $(id -un) && wsl --shutdown" >&2
fi

esp() { esptool -p "${ESP_PORT:?ESP_PORT не задан}" "$@"; }

echo "venv: $(command -v esptool)"
echo "доступно: esptool, esp, python, pip"
echo "список команд: esptool --help"
