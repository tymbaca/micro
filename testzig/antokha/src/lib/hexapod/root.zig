const std = @import("std");

comptime {
    _ = @import("vec.zig");
    _ = @import("config.zig");
    _ = @import("servo_map.zig");
    _ = @import("leg.zig");
    _ = @import("body.zig");
    _ = @import("gait.zig");
    _ = @import("controller.zig");
    _ = @import("input.zig");
    _ = @import("robot.zig");
}

test "root compiles" {
    try std.testing.expect(true);
}
