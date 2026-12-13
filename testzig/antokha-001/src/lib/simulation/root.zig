const std = @import("std");
const b3 = @import("box3d");
const hex = @import("hexapod");

pub const servo_model = @import("servo_model.zig");
pub const world = @import("world.zig");
pub const imu_model = @import("imu_model.zig");
pub const simulator = @import("simulator.zig");
pub const record = @import("record.zig");
pub const ui = @import("ui.zig");

comptime {
    _ = servo_model;
    _ = world;
    _ = imu_model;
    _ = simulator;
    _ = record;
    _ = ui;
}

test "box3d header is reachable" {
    const def = b3.b3DefaultWorldDef();
    try std.testing.expect(def.gravity.y != 0 or def.gravity.z != 0);
    _ = hex.config.default();
}
