const std = @import("std");

comptime {
    _ = @import("vec.zig");
}

test "root compiles" {
    try std.testing.expect(true);
}
