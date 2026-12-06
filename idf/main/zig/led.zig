// Zig-часть прошивки. Компилируется в libzig_led.a и линкуется с IDF.
// FreeRTOS и драйверы уже подняты C-кодом, zig их просто вызывает через extern.

const LED_GPIO: c_int = 8;

extern fn gpio_set_level(pin: c_int, level: u32) c_int;
extern fn vTaskDelay(ticks: u32) void;
extern fn printf(fmt: [*:0]const u8, ...) c_int;

// наша C-функция из main.c
extern fn app_log(msg: [*:0]const u8) void;

const zig_version = @import("builtin").zig_version_string;

export fn zig_task(_: ?*anyopaque) void {
    app_log("zig: таск запущен, мигаю");
    _ = printf("[zig] собрано zig %s\n", zig_version ++ "");

    var on = true;
    while (true) {
        // синий светодиод активен по низкому уровню
        _ = gpio_set_level(LED_GPIO, if (on) 0 else 1);
        on = !on;
        vTaskDelay(25); // 25 тиков * 10мс = 250мс при configTICK_RATE_HZ=100
    }
}
