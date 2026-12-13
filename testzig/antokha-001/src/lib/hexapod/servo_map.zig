const std = @import("std");

pub const Channel = struct {
    trim_us: i16 = 0,
    invert: bool = false,
    min_pulse_us: u16 = 500,
    max_pulse_us: u16 = 2500,
    angle_min: f32 = -1.5708,
    angle_max: f32 = 1.5708,
    /// Мёртвая зона, рад.
    deadband: f32 = 0.01,

    pub fn mg90s() Channel {
        return .{};
    }
};

pub const Pulse = struct {
    us: u16,
    clamped: bool,
};

pub fn toPulse(ch: Channel, angle: f32) Pulse {
    var t = (angle - ch.angle_min) / (ch.angle_max - ch.angle_min);
    var clamped = false;
    if (t < 0) {
        t = 0;
        clamped = true;
    } else if (t > 1) {
        t = 1;
        clamped = true;
    }
    if (ch.invert) t = 1.0 - t;

    const span = @as(f32, @floatFromInt(ch.max_pulse_us - ch.min_pulse_us));
    const raw = @as(f32, @floatFromInt(ch.min_pulse_us)) + t * span + @as(f32, @floatFromInt(ch.trim_us));
    const us: u16 = @intFromFloat(std.math.clamp(raw, 0, 65535));
    return .{ .us = us, .clamped = clamped };
}

pub fn fromPulse(ch: Channel, us: u16) f32 {
    const span = @as(f32, @floatFromInt(ch.max_pulse_us - ch.min_pulse_us));
    if (span == 0) return ch.angle_min;
    var t = (@as(f32, @floatFromInt(us)) - @as(f32, @floatFromInt(ch.min_pulse_us)) - @as(f32, @floatFromInt(ch.trim_us))) / span;
    t = std.math.clamp(t, 0, 1);
    if (ch.invert) t = 1.0 - t;
    return ch.angle_min + t * (ch.angle_max - ch.angle_min);
}

pub fn applyDeadband(ch: Channel, angle: f32, prev: f32) f32 {
    if (@abs(angle - prev) < ch.deadband) return prev;
    return angle;
}

test "pulse roundtrip at zero" {
    const ch = Channel.mg90s();
    const out = toPulse(ch, 0);
    try std.testing.expect(@abs(fromPulse(ch, out.us)) < 0.02);
}

test "angle outside limits clamps and flags" {
    const ch = Channel.mg90s();
    const out = toPulse(ch, 3.0);
    try std.testing.expect(out.clamped);
    try std.testing.expectEqual(@as(u16, 2500), out.us);
}

test "centre angle gives middle pulse" {
    const ch = Channel.mg90s();
    const out = toPulse(ch, 0);
    try std.testing.expect(!out.clamped);
    try std.testing.expectEqual(@as(u16, 1500), out.us);
}

test "invert flips direction" {
    var ch = Channel.mg90s();
    ch.invert = true;
    const a = toPulse(ch, 0.5).us;
    const b = toPulse(Channel.mg90s(), -0.5).us;
    try std.testing.expect(@abs(@as(i32, a) - @as(i32, b)) <= 2);
}

test "deadband holds previous angle" {
    const ch = Channel.mg90s();
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), applyDeadband(ch, 0.504, 0.5), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.52), applyDeadband(ch, 0.52, 0.5), 1e-6);
}
