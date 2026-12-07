const std = @import("std");

comptime {
    _ = @import("vec.zig");
    _ = @import("config.zig");
    _ = @import("servo_map.zig");
}

test "root compiles" {
    try std.testing.expect(true);
}
