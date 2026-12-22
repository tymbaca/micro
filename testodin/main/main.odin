package main

import "core:c"

// Символы ESP-IDF и FreeRTOS резолвит финальная линковка IDF-прошивки.
foreign {
	vTaskDelay         :: proc(ticks: u32) ---
	printf             :: proc(fmt: cstring, #c_vararg args: ..any) -> c.int ---
}

LED_GPIO         : gpio_num_t : .GPIO_NUM_8
TICKS_PER_SECOND :: 100

// Точка входа IDF: FreeRTOS-задача main_task вызывает app_main из C.
// Контекст Odin тут не нужен, только foreign-вызовы.
@(export)
app_main :: proc "c" () {
	printf("[odin] app_main: size_of(ptr)=%d\n", size_of(rawptr))

	gpio_reset_pin(LED_GPIO)
	gpio_set_direction(LED_GPIO, .GPIO_MODE_OUTPUT)

	printf("[odin] blink loop start: GPIO%d, %d Hz\n", LED_GPIO, TICKS_PER_SECOND)

	level: c.uint = 1
	for {
		gpio_set_level(LED_GPIO, level)
		level = 1 - level
		vTaskDelay(TICKS_PER_SECOND/8)
	}
}
