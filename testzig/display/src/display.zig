// ST7735S (128x160): скан WiFi и список сетей на экране.
// Всё в Zig: GPIO, SPI, панель, WiFi, отрисовка, app_main.

const std = @import("std");
const c = @import("c");
const font = @import("font5x7.zig");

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

const CHAR_W: i32 = 6;
const CHAR_H: i32 = 8;
const MAX_APS = 20;
const MAX_ROWS = 9;
const ROWS_Y: i32 = 12;
const ROW_H: i32 = 16;
const SCAN_INTERVAL_MS: u32 = 10_000;

fn be(rgb: u16) u16 {
    return (rgb >> 8) | (rgb << 8);
}
const C_BG = be(0x0000);
const C_FG = be(0xFFFF);
const C_DIM = be(0x8410);
const C_ACCENT = be(0x07FF);

var s_io: ?*c.esp_lcd_panel_io_t = null;
var s_fb: [*]u16 = undefined;
var s_records: [MAX_APS]c.wifi_ap_record_t = undefined;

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

// --- панель ---------------------------------------------------------------

fn txCmd(cmd: u8, data: []const u8) void {
    const p: ?*const anyopaque = if (data.len == 0) null else @ptrCast(data.ptr);
    check(c.esp_lcd_panel_io_tx_param(s_io.?, cmd, p, data.len), "tx_param");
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
        @intCast(xs >> 8),       @intCast(xs & 0xFF),
        @intCast((xe - 1) >> 8), @intCast((xe - 1) & 0xFF),
    };
    const raset = [4]u8{
        @intCast(ys >> 8),       @intCast(ys & 0xFF),
        @intCast((ye - 1) >> 8), @intCast((ye - 1) & 0xFF),
    };
    txCmd(0x2A, &caset); // CASET
    txCmd(0x2B, &raset); // RASET
}

fn drawFull() void {
    setWindow(0, 0, W, H);
    check(c.esp_lcd_panel_io_tx_color(s_io.?, 0x2C, @ptrCast(s_fb), @intCast(W * H * 2)), "tx_color");
}

// --- рисование ------------------------------------------------------------

fn putPixel(x: i32, y: i32, color: u16) void {
    if (x < 0 or y < 0 or x >= W or y >= H) return;
    s_fb[@intCast(y * W + x)] = color;
}

fn fillRect(x: i32, y: i32, w: i32, h: i32, color: u16) void {
    var ry: i32 = 0;
    while (ry < h) : (ry += 1) {
        var rx: i32 = 0;
        while (rx < w) : (rx += 1) putPixel(x + rx, y + ry, color);
    }
}

fn drawChar(ch: u8, x: i32, y: i32, color: u16) void {
    const glyph = font.FONT_5X7[if (ch >= 0x20 and ch <= 0x7E) ch - 0x20 else '?' - 0x20];
    var col: usize = 0;
    while (col < 5) : (col += 1) {
        var row: usize = 0;
        while (row < 7) : (row += 1) {
            if ((glyph[col] >> @intCast(row)) & 1 != 0) {
                putPixel(x + @as(i32, @intCast(col)), y + @as(i32, @intCast(row)), color);
            }
        }
    }
}

fn drawText(text: []const u8, x: i32, y: i32, color: u16) void {
    const max_chars = @divTrunc(W - x, CHAR_W);
    var i: usize = 0;
    while (i < text.len and i < max_chars) : (i += 1) {
        drawChar(text[i], x + @as(i32, @intCast(i)) * CHAR_W, y, color);
    }
}

// --- WiFi -----------------------------------------------------------------

fn wifiCfg() c.wifi_init_config_t {
    // WIFI_INIT_CONFIG_DEFAULT() из IDF v6.1.1
    return .{
        .osi_funcs = &c.g_wifi_osi_funcs,
        .wpa_crypto_funcs = c.g_wifi_default_wpa_crypto_funcs,
        .static_rx_buf_num = 10,
        .dynamic_rx_buf_num = 32,
        .tx_buf_type = 1,
        .static_tx_buf_num = 0,
        .dynamic_tx_buf_num = 32,
        .rx_mgmt_buf_type = 0,
        .rx_mgmt_buf_num = 5,
        .cache_tx_buf_num = 0,
        .csi_enable = 0,
        .ampdu_rx_enable = 1,
        .ampdu_tx_enable = 1,
        .amsdu_tx_enable = 0,
        .nvs_enable = 1,
        .nano_enable = 0,
        .rx_ba_win = 6,
        .wifi_task_core_id = 0,
        .beacon_max_len = 752,
        .mgmt_sbuf_num = 32,
        .feature_caps = 3233, // 1<<0 | 1<<5 | 1<<7 | 1<<10 | 1<<11
        .sta_disconnected_pm = true,
        .espnow_max_encrypt_num = 7,
        .tx_hetb_queue_num = 1,
        .dump_hesigb_enable = false,
        .privacy_enhancements = false,
        .rmac_auto_reset_int = 0,
        .wifi_task_stack_size = 6656,
        .magic = 523190095,
    };
}

fn wifiInit() void {
    const err = c.nvs_flash_init();
    if (err != c.ESP_OK) {
        _ = c.nvs_flash_erase();
        check(c.nvs_flash_init(), "nvs");
    }
    var cfg = wifiCfg();
    check(c.esp_event_loop_create_default(), "event_loop"); // чтобы wifi не ругался на post event
    check(c.esp_wifi_init(&cfg), "wifi_init");
    check(c.esp_wifi_set_mode(@intCast(c.WIFI_MODE_STA)), "wifi_mode");
    check(c.esp_wifi_start(), "wifi_start");
}

fn sortByRssi(records: []c.wifi_ap_record_t) void {
    var i: usize = 1;
    while (i < records.len) : (i += 1) {
        const cur = records[i];
        var j: usize = i;
        while (j > 0 and records[j - 1].rssi < cur.rssi) : (j -= 1) {
            records[j] = records[j - 1];
        }
        records[j] = cur;
    }
}

fn scan() usize {
    var cfg: c.wifi_scan_config_t = std.mem.zeroes(c.wifi_scan_config_t);
    cfg.show_hidden = true;
    check(c.esp_wifi_scan_start(&cfg, true), "scan_start");

    var found: u16 = 0;
    check(c.esp_wifi_scan_get_ap_num(&found), "ap_num");

    var n: u16 = @min(found, MAX_APS);
    check(c.esp_wifi_scan_get_ap_records(&n, &s_records), "ap_records");

    const list = s_records[0..n];
    sortByRssi(list);
    _ = printf("[display] найдено %d сетей\n", @as(c_int, n));
    return n;
}

fn ssidText(ap: *const c.wifi_ap_record_t) []const u8 {
    var len: usize = 0;
    while (len < ap.ssid.len and ap.ssid[len] != 0) : (len += 1) {}
    if (len == 0) return "<hidden>";
    return ap.ssid[0..len];
}

// --- экран ----------------------------------------------------------------

fn render(n: usize, scanning: bool) void {
    fillRect(0, 0, W, H, C_BG);

    var hbuf: [24]u8 = undefined;
    const head = std.fmt.bufPrint(&hbuf, "wifi {d}{s}", .{
        n,
        if (scanning) " scan" else "",
    }) catch "wifi";
    drawText(head, 2, 1, C_ACCENT);
    fillRect(0, 10, W, 1, C_DIM);

    var row: usize = 0;
    while (row < n and row < MAX_ROWS) : (row += 1) {
        const ap = &s_records[row];
        const y = ROWS_Y + @as(i32, @intCast(row)) * ROW_H;

        drawText(ssidText(ap), 2, y, C_FG);

        var mbuf: [24]u8 = undefined;
        const meta = std.fmt.bufPrint(&mbuf, "{d}dBm ch{d}", .{
            ap.rssi,
            ap.primary,
        }) catch "";
        drawText(meta, 2, y + CHAR_H, C_DIM);
    }

    drawFull();
}

// --- старт ----------------------------------------------------------------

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

export fn app_main() void {
    initHw();
    lcdReset();
    lcdInit();
    _ = c.gpio_set_level(PIN_BL, 1); // подсветка
    _ = printf("[display] st7735 %dx%d ready\n", @as(c_int, W), @as(c_int, H));

    wifiInit();
    _ = printf("[display] wifi ok\n");

    var n: usize = 0;
    while (true) {
        render(n, true);
        n = scan();
        render(n, false);
        delayMs(SCAN_INTERVAL_MS);
    }
}
