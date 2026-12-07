const std = @import("std");

pub const vec = @import("vec.zig");
pub const config = @import("config.zig");
pub const servo_map = @import("servo_map.zig");
pub const leg = @import("leg.zig");
pub const body = @import("body.zig");
pub const gait = @import("gait.zig");
pub const controller = @import("controller.zig");
pub const input = @import("input.zig");
pub const hexapod = @import("hexapod.zig");

pub const ports = struct {
    pub const servo_bus = @import("ports/servo_bus.zig");
    pub const imu = @import("ports/imu.zig");
    pub const clock = @import("ports/clock.zig");
};

// Без этого `zig test` берёт только тесты самого root-файла: импорты ленивые,
// и тесты в соседних файлах в бинарь не попадают.
comptime {
    _ = @import("vec.zig");
    _ = @import("config.zig");
    _ = @import("servo_map.zig");
    _ = @import("leg.zig");
    _ = @import("body.zig");
    _ = @import("gait.zig");
    _ = @import("controller.zig");
    _ = @import("input.zig");
    _ = @import("hexapod.zig");
}
