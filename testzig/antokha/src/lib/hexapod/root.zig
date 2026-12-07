const std = @import("std");

comptime {
    _ = @import("vec.zig");
    _ = @import("config.zig");
}

test "root compiles" {
    try std.testing.expect(true);
}
