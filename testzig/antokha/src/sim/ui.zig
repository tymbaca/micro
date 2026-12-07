const std = @import("std");
const rl = @import("raylib");

/// Нуль-терминированная строка в буфере вызывающего.
pub fn textZ(buf: []u8, comptime fmt: []const u8, args: anytype) [:0]const u8 {
    return std.fmt.bufPrintSentinel(buf, fmt, args, 0) catch "?";
}

/// Приводит угол в (-pi, pi].
pub fn wrapAngle(a: f32) f32 {
    const two_pi = 2.0 * std.math.pi;
    var r = @mod(a + std.math.pi, two_pi);
    if (r < 0) r += two_pi;
    return r - std.math.pi;
}

pub const Rect = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,

    pub fn contains(self: Rect, mx: f32, my: f32) bool {
        return mx >= self.x and mx <= self.x + self.w and my >= self.y and my <= self.y + self.h;
    }
};

/// Отображение координаты мыши в значение слайдера с клампом по краям.
pub fn valueFromX(min: f32, max: f32, rect: Rect, x: f32) f32 {
    if (rect.w <= 0) return min;
    const t = std.math.clamp((x - rect.x) / rect.w, 0, 1);
    return min + t * (max - min);
}

pub const Slider = struct {
    label: []const u8,
    min: f32,
    max: f32,
    /// Значение, которое правим.
    value: *f32,
    /// Формат для подписи, например "{d:.3}".
    fmt: []const u8 = "{d:.3}",
    rect: Rect = .{ .x = 0, .y = 0, .w = 200, .h = 16 },

    pub fn setFromMouse(self: Slider, mx: f32) void {
        self.value.* = valueFromX(self.min, self.max, self.rect, mx);
    }

    pub fn draw(self: Slider) void {
        const bg = rl.Color{ .r = 40, .g = 44, .b = 52, .a = 255 };
        const fg = rl.Color{ .r = 90, .g = 160, .b = 240, .a = 255 };
        const t = std.math.clamp((self.value.* - self.min) / (self.max - self.min), 0, 1);
        rl.drawRectangleRec(.{ .x = self.rect.x, .y = self.rect.y + self.rect.h - 4, .width = self.rect.w, .height = 4 }, bg);
        rl.drawRectangleRec(.{ .x = self.rect.x, .y = self.rect.y + self.rect.h - 4, .width = self.rect.w * t, .height = 4 }, fg);
        rl.drawCircleV(.{ .x = self.rect.x + self.rect.w * t, .y = self.rect.y + self.rect.h - 2 }, 5, fg);
        var buf: [96]u8 = undefined;
        const text = textZ(&buf, "{s} {d:.3}", .{ self.label, self.value.* });
        rl.drawText(text, @intFromFloat(self.rect.x), @intFromFloat(self.rect.y - 2), 12, rl.Color{ .r = 200, .g = 200, .b = 205, .a = 255 });
    }
};

test "slider maps x to value and clamps" {
    const rect = Rect{ .x = 0, .y = 0, .w = 100, .h = 20 };
    try std.testing.expectApproxEqAbs(@as(f32, 0.10), valueFromX(0.02, 0.10, rect, 150), 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.06), valueFromX(0.02, 0.10, rect, 50), 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.02), valueFromX(0.02, 0.10, rect, -10), 1e-5);
}

test "wrapAngle stays in range" {
    try std.testing.expectApproxEqAbs(-std.math.pi, wrapAngle(3.0 * std.math.pi), 1e-4);
    try std.testing.expectApproxEqAbs(0.1, wrapAngle(0.1), 1e-6);
    try std.testing.expect(@abs(wrapAngle(100.0)) <= std.math.pi + 1e-4);
}

test "rect contains" {
    const r = Rect{ .x = 10, .y = 10, .w = 20, .h = 5 };
    try std.testing.expect(r.contains(15, 12));
    try std.testing.expect(!r.contains(31, 12));
}
