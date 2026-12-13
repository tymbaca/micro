// ESP32-C3: мигаем синим светодиодом на плате раз в секунду.
// Светодиод на GPIO8, active-low: 0 — горит, 1 — погас.
// Всё в Zig: gpio_config, gpio_set_level, app_main.

const std = @import("std");
const c = @import("c");

extern fn printf(fmt: [*:0]const u8, ...) c_int;

const PIN_LED: u5 = 8;
const PERIOD_MS: u32 = 1000;

fn fail(comptime msg: [*:0]const u8) noreturn {
    _ = printf("[antokha-002] FAIL: %s\n", msg);
    while (true) c.vTaskDelay(100);
}

fn check(err: c.esp_err_t, comptime msg: [*:0]const u8) void {
    if (err != c.ESP_OK) fail(msg);
}

fn delayMs(ms: u32) void {
    c.vTaskDelay(@intCast((ms + 9) / 10)); // тик 10 мс
}

fn ledInit() void {
    var cfg: c.gpio_config_t = std.mem.zeroes(c.gpio_config_t);
    cfg.pin_bit_mask = @as(u64, 1) << PIN_LED;
    cfg.mode = @intCast(c.GPIO_MODE_OUTPUT);
    cfg.pull_up_en = @intCast(c.GPIO_PULLUP_DISABLE);
    cfg.pull_down_en = @intCast(c.GPIO_PULLDOWN_DISABLE);
    cfg.intr_type = @intCast(c.GPIO_INTR_DISABLE);
    check(c.gpio_config(&cfg), "gpio_config");
    _ = c.gpio_set_level(PIN_LED, 1); // сразу погасить
}

export fn app_main() void {
    ledInit();
    _ = printf("[antokha-002] blinky on gpio %d, %d ms\n", @as(c_int, PIN_LED), @as(c_int, PERIOD_MS));

    var on = false;
    while (true) {
        on = !on;
        _ = c.gpio_set_level(PIN_LED, @intFromBool(!on));
        delayMs(PERIOD_MS);
    }
}
