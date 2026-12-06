// ST7735S (128x160) + летающий шарик. Всё в Zig: GPIO, SPI, инициализация
// панели, кадры и app_main. C в проекте — пустой файл для сборки.

const std = @import("std");
const c = @import("c");

extern fn printf(fmt: [*:0]const u8, ...) c_int;

const W: i32 = 128;
const H: i32 = 160;

const PIN_SCLK: c.gpio_num_t = 6;
const PIN_MOSI: c.gpio_num_t = 7;
const PIN_CS: c.gpio_num_t = 10;
const PIN_DC: c.gpio_num_t = 1;
const PIN_RST: c.gpio_num_t = 0;
const PIN_BL: c.gpio_num_t = 5;

const PCLK_HZ: c_uint = 40 * 1000 * 1000;

const MADCTL: u8 = 0xC8; // MY|MX|BGR, красная вкладка
const X_GAP: i32 = 0;
const Y_GAP: i32 = 0;

const BALL_R: i32 = 6;
const STEP: i32 = 2;
const FRAME_MS: u32 = 30;
const COLORS = [_]u16{ 0xF800, 0x07E0, 0x001F, 0xFFE0, 0xF81F, 0x07FF, 0xFFFF };

var s_io: ?*c.esp_lcd_panel_io_t = null;
var s_fb: [*]u16 = undefined;

fn fail(comptime msg: [*:0]const u8) noreturn {
    _ = printf("[display] FAIL: %s\n", msg);
    while (true) c.vTaskDelay(100);
}

fn check(err: c.esp_err_t, comptime msg: [*:0]const u8) void {
    if (err != c.ESP_OK) fail(msg);
}

fn delayMs(ms: u32) void {
    c.vTaskDelay(@intCast((ms + 9) / 10)); // тик 10 мс
}

fn txCmd(cmd: u8, data: []const u8) void {
    const p: ?*const anyopaque = if (data.len == 0) null else @ptrCast(data.ptr);
    check(c.esp_lcd_panel_io_tx_param(s_io.?, cmd, p, data.len), "tx_param");
}

fn be(rgb: u16) u16 {
    return (rgb >> 8) | (rgb << 8);
}

fn lcdReset() void {
    _ = c.gpio_set_level(PIN_RST, 1);
    delayMs(20);
    _ = c.gpio_set_level(PIN_RST, 0);
    delayMs(20);
    _ = c.gpio_set_level(PIN_RST, 1);
    delayMs(120);
}

fn lcdInit() void {
    txCmd(0x01, &.{}); // SWRESET
    delayMs(120);
    txCmd(0x11, &.{}); // SLPOUT
    delayMs(120);

    txCmd(0xB1, &.{ 0x01, 0x2C, 0x2D }); // FRMCTR1
    txCmd(0xB2, &.{ 0x01, 0x2C, 0x2D }); // FRMCTR2
    txCmd(0xB3, &.{ 0x01, 0x2C, 0x2D, 0x01, 0x2C, 0x2D }); // FRMCTR3
    txCmd(0xB4, &.{0x07}); // INVCTR
    txCmd(0xC0, &.{ 0xA2, 0x02, 0x84 }); // PWCTR1
    txCmd(0xC1, &.{0xC5}); // PWCTR2
    txCmd(0xC2, &.{ 0x0A, 0x00 }); // PWCTR3
    txCmd(0xC3, &.{ 0x8A, 0x2A }); // PWCTR4
    txCmd(0xC4, &.{ 0x8A, 0xEE }); // PWCTR5
    txCmd(0xC5, &.{0x0E}); // VMCTR1

    txCmd(0x20, &.{}); // INVOFF
    txCmd(0x36, &.{MADCTL});
    txCmd(0x3A, &.{0x05}); // 16 bpp

    txCmd(0xE0, &.{
        0x02, 0x1C, 0x07, 0x12, 0x37, 0x32, 0x29, 0x2D,
        0x29, 0x25, 0x2B, 0x39, 0x00, 0x01, 0x03, 0x10,
    }); // GMCTRP1
    txCmd(0xE1, &.{
        0x03, 0x1D, 0x07, 0x06, 0x2E, 0x2C, 0x29, 0x2D,
        0x2E, 0x2E, 0x37, 0x3F, 0x00, 0x00, 0x02, 0x10,
    }); // GMCTRN1

    txCmd(0x13, &.{}); // NORON
    delayMs(10);
    txCmd(0x29, &.{}); // DISPON
    delayMs(100);
}

fn setWindow(x0: i32, y0: i32, x1: i32, y1: i32) void {
    const xs = x0 + X_GAP;
    const xe = x1 + X_GAP;
    const ys = y0 + Y_GAP;
    const ye = y1 + Y_GAP;

    const caset = [4]u8{
        @intCast(xs >> 8),        @intCast(xs & 0xFF),
        @intCast((xe - 1) >> 8),  @intCast((xe - 1) & 0xFF),
    };
    const raset = [4]u8{
        @intCast(ys >> 8),        @intCast(ys & 0xFF),
        @intCast((ye - 1) >> 8),  @intCast((ye - 1) & 0xFF),
    };
    txCmd(0x2A, &caset); // CASET
    txCmd(0x2B, &raset); // RASET
}

fn drawFull() void {
    setWindow(0, 0, W, H);
    check(c.esp_lcd_panel_io_tx_color(s_io.?, 0x2C, @ptrCast(s_fb), @intCast(W * H * 2)), "tx_color");
}

fn initHw() void {
    var gpio_cfg: c.gpio_config_t = std.mem.zeroes(c.gpio_config_t);
    gpio_cfg.mode = @intCast(c.GPIO_MODE_OUTPUT);
    gpio_cfg.pin_bit_mask = (1 << 0) | (1 << 5); // RST и LED
    check(c.gpio_config(&gpio_cfg), "gpio_config");

    var bus: c.spi_bus_config_t = std.mem.zeroes(c.spi_bus_config_t);
    // порядок iocfg: mosi, miso, sclk, quadwp, quadhd, data4..data7
    bus.unnamed_0.iocfg = .{ @intCast(PIN_MOSI), -1, @intCast(PIN_SCLK), -1, -1, -1, -1, -1, -1 };
    bus.max_transfer_sz = W * H * 2;
    check(c.spi_bus_initialize(c.SPI2_HOST, &bus, c.SPI_DMA_CH_AUTO), "spi_bus_initialize");

    var io_cfg: c.esp_lcd_panel_io_spi_config_t = std.mem.zeroes(c.esp_lcd_panel_io_spi_config_t);
    io_cfg.cs_gpio_num = PIN_CS;
    io_cfg.dc_gpio_num = PIN_DC;
    io_cfg.spi_mode = 0;
    io_cfg.pclk_hz = PCLK_HZ;
    io_cfg.trans_queue_depth = 10;
    io_cfg.lcd_cmd_bits = 8;
    io_cfg.lcd_param_bits = 8;

    var handle: c.esp_lcd_panel_io_handle_t = null;
    check(c.esp_lcd_new_panel_io_spi(@intCast(c.SPI2_HOST), &io_cfg, &handle), "new_panel_io_spi");
    s_io = handle;

    const raw = c.heap_caps_malloc(@intCast(W * H * 2), @intCast(c.MALLOC_CAP_DMA | c.MALLOC_CAP_8BIT));
    s_fb = @ptrCast(@alignCast(raw orelse fail("no framebuffer")));
}

fn runBall() void {
    const w: i32 = W;
    const h: i32 = H;
    const bg = be(0x0000);

    var x: i32 = @divTrunc(w, 2) << 8;
    var y: i32 = @divTrunc(h, 2) << 8;
    var vx: i32 = STEP << 8;
    var vy: i32 = (STEP - 1) << 8;
    var color: u16 = be(COLORS[0]);
    var color_idx: usize = 0;

    const r = BALL_R << 8;
    const max_x = (w << 8) - r;
    const max_y = (h << 8) - r;

    while (true) {
        x += vx;
        y += vy;

        var bounce = false;
        if (x < r) {
            x = r;
            vx = -vx;
            bounce = true;
        } else if (x > max_x) {
            x = max_x;
            vx = -vx;
            bounce = true;
        }
        if (y < r) {
            y = r;
            vy = -vy;
            bounce = true;
        } else if (y > max_y) {
            y = max_y;
            vy = -vy;
            bounce = true;
        }
        if (bounce) {
            color_idx = (color_idx + 1) % COLORS.len;
            color = be(COLORS[color_idx]);
        }

        @memset(s_fb[0..@intCast(w * h)], bg);

        const cx = x >> 8;
        const cy = y >> 8;
        var dy: i32 = -BALL_R;
        while (dy <= BALL_R) : (dy += 1) {
            var dx: i32 = -BALL_R;
            while (dx <= BALL_R) : (dx += 1) {
                if (dx * dx + dy * dy > BALL_R * BALL_R) continue;
                const px = cx + dx;
                const py = cy + dy;
                if (px < 0 or py < 0 or px >= w or py >= h) continue;
                s_fb[@intCast(py * w + px)] = color;
            }
        }

        drawFull();
        delayMs(FRAME_MS);
    }
}

export fn app_main() void {
    initHw();
    lcdReset();
    lcdInit();
    _ = c.gpio_set_level(PIN_BL, 1); // подсветка
    _ = printf("[display] st7735 %dx%d ready\n", @as(c_int, W), @as(c_int, H));

    // красная заливка на старте: сразу видно, что панель живая
    @memset(s_fb[0..@intCast(W * H)], be(0xF800));
    drawFull();
    delayMs(500);

    runBall();
}
