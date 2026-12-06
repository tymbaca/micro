// Скан wifi. Все типы и сигнатуры — из биндингов (@import("c")), собранных
// translate-c из реальных заголовков IDF.

const std = @import("std");
const c = @import("c");

const MAX_APS = 24;
const SCAN_INTERVAL_TICKS = 1000; // 10 c при configTICK_RATE_HZ = 100

extern fn printf(fmt: [*:0]const u8, ...) c_int;
extern fn vTaskDelay(ticks: u32) void;

fn authName(authmode: c.wifi_auth_mode_t) [*:0]const u8 {
    return switch (@as(c_int, @intCast(authmode))) {
        c.WIFI_AUTH_OPEN => "OPEN",
        c.WIFI_AUTH_WEP => "WEP",
        c.WIFI_AUTH_WPA_PSK => "WPA",
        c.WIFI_AUTH_WPA2_PSK => "WPA2",
        c.WIFI_AUTH_WPA_WPA2_PSK => "WPA/WPA2",
        c.WIFI_AUTH_ENTERPRISE => "WPA2-EAP",
        c.WIFI_AUTH_WPA3_PSK => "WPA3",
        c.WIFI_AUTH_WPA2_WPA3_PSK => "WPA2/WPA3",
        c.WIFI_AUTH_WAPI_PSK => "WAPI",
        c.WIFI_AUTH_OWE => "OWE",
        else => "?",
    };
}

export fn zig_task(_: ?*anyopaque) void {
    while (true) {
        scanAndLog();
        vTaskDelay(SCAN_INTERVAL_TICKS);
    }
}

fn scanAndLog() void {
    var cfg: c.wifi_scan_config_t = std.mem.zeroes(c.wifi_scan_config_t);
    cfg.show_hidden = true;

    if (c.esp_wifi_scan_start(&cfg, true) != c.ESP_OK) {
        _ = printf("[zig] esp_wifi_scan_start failed\n");
        return;
    }

    var found: u16 = 0;
    if (c.esp_wifi_scan_get_ap_num(&found) != c.ESP_OK) {
        _ = printf("[zig] esp_wifi_scan_get_ap_num failed\n");
        return;
    }

    var records: [MAX_APS]c.wifi_ap_record_t = undefined;
    var n: u16 = if (found > MAX_APS) MAX_APS else found;
    if (c.esp_wifi_scan_get_ap_records(&n, &records) != c.ESP_OK) {
        _ = printf("[zig] esp_wifi_scan_get_ap_records failed\n");
        return;
    }

    report(records[0..n]);
}

fn report(records: []c.wifi_ap_record_t) void {
    sortByRssi(records);

    _ = printf("\n[zig] сетей найдено: %d\n", @as(c_int, @intCast(records.len)));
    _ = printf("  %-32s %4s dBm %-3s %s\n", "SSID", "RSSI", "CH", "AUTH");

    for (records) |ap| {
        var name: [33]u8 = undefined;
        @memset(&name, 0);

        const len = ssidLen(&ap.ssid);
        if (len == 0) {
            @memcpy(name[0..8], "<hidden>");
        } else {
            @memcpy(name[0..len], ap.ssid[0..len]);
        }

        _ = printf(
            "  %-32s %4d     %-3d %s\n",
            &name,
            @as(c_int, ap.rssi),
            @as(c_int, ap.primary),
            authName(ap.authmode),
        );
    }
}

fn ssidLen(ssid: *const [33]u8) usize {
    for (ssid, 0..) |ch, i| {
        if (ch == 0) return i;
    }
    return ssid.len;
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
