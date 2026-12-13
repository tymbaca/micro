const std = @import("std");
const controller = @import("controller.zig");

pub const Keys = struct {
    w: bool = false,
    s: bool = false,
    a: bool = false,
    d: bool = false,
    q: bool = false,
    e: bool = false,
    space: bool = false,
};

pub const forward_speed: f32 = 0.10;
pub const strafe_speed: f32 = 0.07;
pub const turn_speed: f32 = 0.5;

pub fn map(k: Keys) controller.Command {
    if (k.space) return .{};

    var cmd = controller.Command{};
    if (k.w and !k.s) cmd.vx = forward_speed;
    if (k.s and !k.w) cmd.vx = -forward_speed;
    if (k.q and !k.e) cmd.vy = strafe_speed;
    if (k.e and !k.q) cmd.vy = -strafe_speed;
    if (k.a and !k.d) cmd.omega = turn_speed;
    if (k.d and !k.a) cmd.omega = -turn_speed;
    return cmd;
}

test "A key turns, W does not" {
    const turn = map(.{ .a = true });
    try std.testing.expect(turn.omega > 0.3);
    try std.testing.expect(turn.vx == 0);
    const fwd = map(.{ .w = true });
    try std.testing.expect(fwd.vx > 0.05);
    try std.testing.expect(fwd.omega == 0);
}

test "W and S cancel out" {
    const cmd = map(.{ .w = true, .s = true });
    try std.testing.expect(cmd.vx == 0);
}

test "space stops everything" {
    const cmd = map(.{ .w = true, .a = true, .space = true });
    try std.testing.expect(cmd.vx == 0);
    try std.testing.expect(cmd.omega == 0);
}
