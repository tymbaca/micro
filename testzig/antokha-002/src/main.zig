// PCA9685 на ESP32-C3: каждые 2 секунды качаем серву из края в край.
// Всё на Zig, ни одного .c/.h в проекте: биндинги IDF генерятся в кэше сборки.

const std = @import("std");
const c = @import("c");

extern fn printf(fmt: [*:0]const u8, ...) c_int;

// --- шина -------------------------------------------------------------------

const PIN_SDA = 8;
const PIN_SCL = 9;
// запасная пара пинов: на некоторых платах GPIO8 занят светодиодом
const PIN_SDA_ALT = 4;
const PIN_SCL_ALT = 5;
const I2C_HZ: u32 = 400_000;

const PCA_ADDR: u16 = 0x40;
const PCA_MODE1: u8 = 0x00;
const PCA_MODE2: u8 = 0x01;
const PCA_PRESCALE: u8 = 0xFE;
const PCA_LED0_ON_L: u8 = 0x06;

const SERVO_HZ: u32 = 50;
const OSC_HZ: u32 = 25_000_000;

// --- что качаем -------------------------------------------------------------

const CHANNEL: u8 = 0;
const MIN_US: u16 = 1000; // один край
const MAX_US: u16 = 2000; // другой край
const PERIOD_MS: u32 = 2000;

var s_bus: c.i2c_master_bus_handle_t = null;
var s_dev: c.i2c_master_dev_handle_t = null;

fn fail(comptime msg: [*:0]const u8) noreturn {
    _ = printf("[antokha2] FAIL: %s\n", msg);
    while (true) delayMs(1000);
}

fn check(err: c.esp_err_t, comptime msg: [*:0]const u8) void {
    if (err != c.ESP_OK) fail(msg);
}

fn delayMs(ms: u32) void {
    // CONFIG_FREERTOS_HZ=100 -> тик 10 мс
    c.vTaskDelay(@intCast((ms + 9) / 10));
}

fn writeBytes(buf: []const u8) void {
    check(
        c.i2c_master_transmit(s_dev, buf.ptr, buf.len, 1000),
        "i2c write failed",
    );
}

fn writeReg(reg: u8, value: u8) void {
    const buf = [2]u8{ reg, value };
    writeBytes(&buf);
}

/// Пробегает адреса и печатает всё, что отвечает на шине.
fn scanBus(bus: c.i2c_master_bus_handle_t) u32 {
    var found: u32 = 0;
    var addr: u16 = 0x08;
    while (addr < 0x78) : (addr += 1) {
        if (c.i2c_master_probe(bus, addr, 50) == c.ESP_OK) {
            _ = printf("[antokha2]   found 0x%02x\n", @as(c_int, addr));
            found += 1;
        }
    }
    return found;
}

/// Пробует пару пинов: поднимает шину, сканирует, гасит.
fn probePair(sda: c_int, scl: c_int) u32 {
    var bus_conf = std.mem.zeroes(c.i2c_master_bus_config_t);
    bus_conf.i2c_port = c.I2C_NUM_0;
    bus_conf.sda_io_num = @intCast(sda);
    bus_conf.scl_io_num = @intCast(scl);
    bus_conf.unnamed_0.clk_source = c.I2C_CLK_SRC_DEFAULT;
    bus_conf.glitch_ignore_cnt = 7;
    // встроенные подтяжки: если на модуле их нет или VCC не подан,
    // шина хотя бы не висит в воздухе
    bus_conf.flags.__bitfields_1 = 1;

    var bus: c.i2c_master_bus_handle_t = null;
    if (c.i2c_new_master_bus(&bus_conf, &bus) != c.ESP_OK) {
        _ = printf("[antokha2] SDA=%d SCL=%d: bus failed\n", sda, scl);
        return 0;
    }
    _ = printf("[antokha2] SDA=%d SCL=%d:\n", sda, scl);
    const found = scanBus(bus);
    _ = c.i2c_del_master_bus(bus);
    return found;
}

fn initBus() void {
    var bus_conf = std.mem.zeroes(c.i2c_master_bus_config_t);
    bus_conf.i2c_port = c.I2C_NUM_0;
    bus_conf.sda_io_num = PIN_SDA;
    bus_conf.scl_io_num = PIN_SCL;
    bus_conf.unnamed_0.clk_source = c.I2C_CLK_SRC_DEFAULT;
    bus_conf.glitch_ignore_cnt = 7;
    check(c.i2c_new_master_bus(&bus_conf, &s_bus), "i2c bus init");

    var dev_conf = std.mem.zeroes(c.i2c_device_config_t);
    dev_conf.dev_addr_length = c.I2C_ADDR_BIT_LEN_7;
    dev_conf.device_address = PCA_ADDR;
    dev_conf.scl_speed_hz = I2C_HZ;
    check(c.i2c_master_bus_add_device(s_bus, &dev_conf, &s_dev), "pca9685 not found");
}

fn initPca9685() void {
    // Шина серв: 50 Гц. prescale = round(25e6 / (4096 * 50)) - 1
    const prescale: u8 = @intCast((OSC_HZ + (4096 * SERVO_HZ) / 2) / (4096 * SERVO_HZ) - 1);

    writeReg(PCA_MODE1, 0x10); // sleep
    writeReg(PCA_PRESCALE, prescale);
    writeReg(PCA_MODE1, 0x20); // wake, restart
    writeReg(PCA_MODE2, 0x04); // totem-pole outputs
    delayMs(1);

    _ = printf("[antokha2] pca9685 0x%02x, prescale %u -> %u Hz\n", PCA_ADDR, prescale, SERVO_HZ);
}

/// Импульс в микросекундах -> счётчики PCA9685 и запись в канал.
fn setPulseUs(channel: u8, us: u16) void {
    const counts: u16 = @intCast((@as(u32, us) * 4096 + 10_000) / 20_000);
    const reg = PCA_LED0_ON_L + 4 * channel;
    const buf = [5]u8{
        reg,
        0,
        0,
        @intCast(counts & 0xff),
        @intCast(counts >> 8),
    };
    writeBytes(&buf);
}

pub export fn app_main() callconv(.c) void {
    _ = printf("[antokha2] start\n");

    if (probePair(PIN_SDA, PIN_SCL) == 0) {
        _ = printf("[antokha2] на 8/9 пусто, пробую 4/5\n");
        _ = probePair(PIN_SDA_ALT, PIN_SCL_ALT);
    }

    initBus();
    initPca9685();

    var high = true;
    while (true) {
        const us = if (high) MAX_US else MIN_US;
        setPulseUs(CHANNEL, us);
        _ = printf("[antokha2] channel %u -> %u us\n", CHANNEL, us);
        delayMs(PERIOD_MS);
        high = !high;
    }
}
