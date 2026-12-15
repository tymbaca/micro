// PCA9685 на ESP32-C3: ждём драйвер на шине и качаем серву 1000 ↔ 2000 мкс.
// Пока драйвер не найден, прошивка каждые 2 секунды пересканирует шину
// и печатает состояние линий — можно чинить проводку на ходу, не перепрошиваясь.

const std = @import("std");
const c = @import("c");

extern fn printf(fmt: [*:0]const u8, ...) c_int;

// --- шина -------------------------------------------------------------------

const PIN_SDA: c_int = 8;
const PIN_SCL: c_int = 9;
// запасная пара: на некоторых платах GPIO8 занят светодиодом
const PIN_SDA_ALT: c_int = 4;
const PIN_SCL_ALT: c_int = 5;
const I2C_HZ: u32 = 100_000;

const PCA_ADDRS = [_]u16{ 0x40, 0x41 };
const PCA_MODE1: u8 = 0x00;
const PCA_PRESLEEP_OFF: u8 = 0x01;
const PCA_PRESCALE: u8 = 0xFE;
const PCA_LED0_ON_L: u8 = 0x06;

const SERVO_HZ: u32 = 50;
const OSC_HZ: u32 = 25_000_000;

// --- что качаем -------------------------------------------------------------

const CHANNELS: u8 = 16;
const MIN_US: u16 = 1000;
const MAX_US: u16 = 2000;
const PERIOD_MS: u32 = 2000;

var s_bus: c.i2c_master_bus_handle_t = null;
var s_dev: c.i2c_master_dev_handle_t = null;
var s_sda: c_int = PIN_SDA;
var s_scl: c_int = PIN_SCL;

fn fail(comptime msg: [*:0]const u8) noreturn {
    _ = printf("[antokha2] FAIL: %s\n", msg);
    while (true) delayMs(1000);
}

fn delayMs(ms: u32) void {
    c.vTaskDelay(@intCast(@max(ms / 10, 1))); // CONFIG_FREERTOS_HZ=100
}

fn writeBytes(buf: []const u8) bool {
    return c.i2c_master_transmit(s_dev, buf.ptr, buf.len, 100) == c.ESP_OK;
}

fn writeReg(reg: u8, value: u8) bool {
    const buf = [2]u8{ reg, value };
    return writeBytes(&buf);
}

fn openBus(sda: c_int, scl: c_int) c.i2c_master_bus_handle_t {
    var conf = std.mem.zeroes(c.i2c_master_bus_config_t);
    conf.i2c_port = c.I2C_NUM_0;
    conf.sda_io_num = @intCast(sda);
    conf.scl_io_num = @intCast(scl);
    conf.unnamed_0.clk_source = c.I2C_CLK_SRC_DEFAULT;
    conf.glitch_ignore_cnt = 7;
    // внутренние подтяжки: если на модуле их нет, шина не висит в воздухе
    conf.flags.__bitfields_1 = 1;

    var bus: c.i2c_master_bus_handle_t = null;
    if (c.i2c_new_master_bus(&conf, &bus) != c.ESP_OK) return null;
    return bus;
}

/// Поднимает шину на паре и ищет PCA9685. true, если нашёл и добавил устройство.
fn tryPair(sda: c_int, scl: c_int) bool {
    const bus = openBus(sda, scl) orelse {
        _ = printf("[antokha2] SDA=%d SCL=%d: шина не поднялась\n", sda, scl);
        return false;
    };

    for (PCA_ADDRS) |addr| {
        if (c.i2c_master_probe(bus, addr, 20) == c.ESP_OK) {
            _ = printf("[antokha2] SDA=%d SCL=%d: нашёл 0x%02x\n", sda, scl, @as(c_int, addr));
            s_bus = bus;
            s_sda = sda;
            s_scl = scl;

            var dev_conf = std.mem.zeroes(c.i2c_device_config_t);
            dev_conf.dev_addr_length = c.I2C_ADDR_BIT_LEN_7;
            dev_conf.device_address = addr;
            dev_conf.scl_speed_hz = I2C_HZ;
            if (c.i2c_master_bus_add_device(bus, &dev_conf, &s_dev) != c.ESP_OK) {
                _ = printf("[antokha2] add_device упал\n");
                _ = c.i2c_del_master_bus(bus);
                return false;
            }
            return true;
        }
    }

    _ = printf("[antokha2] SDA=%d SCL=%d: PCA9685 не ответил\n", sda, scl);
    _ = c.i2c_del_master_bus(bus);
    return false;
}

fn initPca9685() void {
    const prescale: u8 = @intCast((OSC_HZ + (4096 * SERVO_HZ) / 2) / (4096 * SERVO_HZ) - 1);

    if (!writeReg(PCA_MODE1, 0x10)) fail("mode1 sleep");
    if (!writeReg(PCA_PRESCALE, prescale)) fail("prescale");
    if (!writeReg(PCA_MODE1, 0x20)) fail("mode1 wake");
    if (!writeReg(PCA_MODE1, 0xA0)) fail("mode1 restart");
    delayMs(1);

    _ = printf("[antokha2] pca9685 0x%02x, prescale %u -> %u Hz\n", @as(c_int, PCA_ADDRS[0]), @as(c_uint, prescale), @as(c_uint, SERVO_HZ));
}

fn setPulseUs(channel: u8, us: u16) void {
    const counts: u16 = @intCast((@as(u32, us) * 4096 + 10_000) / 20_000);
    const reg = PCA_LED0_ON_L + 4 * channel;
    const buf = [5]u8{ reg, 0, 0, @intCast(counts & 0xff), @intCast(counts >> 8) };
    if (!writeBytes(&buf)) fail("servo write");
}

pub export fn app_main() callconv(.c) void {
    _ = printf("[antokha2] start\n");

    var attempt: u32 = 0;
    while (true) {
        attempt += 1;
        // нечётные попытки — основная пара, чётные — запасная
        const ok = if (attempt % 2 == 1)
            tryPair(PIN_SDA, PIN_SCL)
        else
            tryPair(PIN_SDA_ALT, PIN_SCL_ALT);

        if (ok) break;
        _ = printf("[antokha2] попытка %u, повтор через 2 с\n", @as(c_uint, attempt));
        delayMs(2000);
    }

    initPca9685();

    // По одному каналу за раз: все 16 разом 3-амперный buck не тянет,
    // V+ проседает и сервы начинают дёргаться вразнобой.
    var ch: usize = 0;
    while (true) {
        const idx: u8 = @intCast(ch);
        setPulseUs(idx, MAX_US);
        _ = printf("[antokha2] канал %u -> %u мкс\n", @as(c_uint, idx), @as(c_uint, MAX_US));
        delayMs(PERIOD_MS);

        setPulseUs(idx, MIN_US);
        _ = printf("[antokha2] канал %u -> %u мкс\n", @as(c_uint, idx), @as(c_uint, MIN_US));
        delayMs(PERIOD_MS);

        ch = (ch + 1) % CHANNELS;
    }
}
