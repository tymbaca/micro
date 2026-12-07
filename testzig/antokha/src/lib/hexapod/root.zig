const std = @import("std");

pub const vec = @import("vec.zig");
pub const config = @import("config.zig");
pub const servo_map = @import("servo_map.zig");
pub const leg = @import("leg.zig");
pub const body = @import("body.zig");
pub const gait = @import("gait.zig");
pub const controller = @import("controller.zig");
pub const input = @import("input.zig");
pub const robot = @import("robot.zig");

pub const ports = struct {
    pub const servo_bus = @import("ports/servo_bus.zig");
    pub const imu = @import("ports/imu.zig");
    pub const clock = @import("ports/clock.zig");
};

test "root compiles" {
    try std.testing.expect(true);
}
