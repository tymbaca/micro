#include <stdio.h>

#include "driver/gpio.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

#define LED_GPIO 8

/* из zig-библиотеки */
extern void zig_task(void *arg);

/* вызывается из zig */
void app_log(const char *msg)
{
    printf("[C] %s\n", msg);
}

void app_main(void)
{
    gpio_reset_pin(LED_GPIO);
    gpio_set_direction(LED_GPIO, GPIO_MODE_OUTPUT);

    printf("[C] app_main: рантайм IDF поднят, запускаю zig-таск\n");
    xTaskCreate(zig_task, "zig", 4096, NULL, 5, NULL);
}
