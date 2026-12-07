const std = @import("std");
const vec = @import("vec.zig");

pub const LegGeom = struct {
    /// Горизонтальное звено от оси coxa до оси femur.
    coxa: f32 = 0.025,
    /// Бедро.
    femur: f32 = 0.050,
    /// Голень.
    tibia: f32 = 0.065,
    /// Радиус сферы лапы.
    foot_radius: f32 = 0.003,
    /// Смещение оси coxa относительно точки крепления на корпусе.
    rest_offset: vec.Vec3 = .{},
};

pub const Masses = struct {
    body: f32 = 0.060,
    battery: f32 = 0.090,
    electronics: f32 = 0.042,
    /// Одна серва MG90S.
    servo: f32 = 0.0134,
    link_coxa: f32 = 0.004,
    link_femur: f32 = 0.005,
    link_tibia: f32 = 0.004,
    foot: f32 = 0.001,
};

pub const ServoSpec = struct {
    /// Момент, который серва держит без просадки, Н·м.
    stall_torque: f32 = 0.20,
    /// Максимальная скорость вала, рад/с.
    max_speed: f32 = 13.0,
    /// Мёртвая зона, рад.
    deadband: f32 = 0.01,
    stall_current: f32 = 0.9,
    idle_current: f32 = 0.008,
};

pub const Limits = struct {
    angle_min: f32 = -1.5708,
    angle_max: f32 = 1.5708,
};

/// Пределы по типам сочленений: yaw, pitch, knee (абсолютные углы IK).
/// Колено в минусе: так оно складывается в рабочую позу.
pub const default_limits = [_]Limits{
    .{ .angle_min = -1.20, .angle_max = 1.20 },
    .{ .angle_min = -1.40, .angle_max = 1.40 },
    .{ .angle_min = -2.20, .angle_max = -0.20 },
};

pub const LEG_COUNT = 6;
pub const JOINTS_PER_LEG = 3;
pub const SERVO_COUNT = LEG_COUNT * JOINTS_PER_LEG;

pub const Config = struct {
    body_radius: f32 = 0.055,
    body_thickness: f32 = 0.005,
    legs: [LEG_COUNT]LegGeom = .{ .{}, .{}, .{}, .{}, .{}, .{} },
    mass: Masses = .{},
    servo: ServoSpec = .{},
    limits: [3]Limits = default_limits,
    /// channels[leg][joint] — канал на своей плате.
    channels: [LEG_COUNT][JOINTS_PER_LEG]u8 = .{
        .{ 0, 1, 2 },
        .{ 3, 4, 5 },
        .{ 6, 7, 8 },
        .{ 0, 1, 2 },
        .{ 3, 4, 5 },
        .{ 6, 7, 8 },
    },
    /// board[leg] — номер PCA9685 для этой ноги.
    board: [LEG_COUNT]u8 = .{ 0, 0, 0, 1, 1, 1 },

    pub fn servoIndex(leg: usize, joint: usize) usize {
        return leg * JOINTS_PER_LEG + joint;
    }
};

pub fn default() Config {
    return .{};
}

pub fn totalMass(c: Config) f32 {
    const m = c.mass;
    return m.body + m.battery + m.electronics +
        @as(f32, @floatFromInt(SERVO_COUNT)) * m.servo +
        @as(f32, @floatFromInt(LEG_COUNT)) * (m.link_coxa + m.link_femur + m.link_tibia + m.foot);
}

test "default mass is about 517 grams" {
    try std.testing.expectApproxEqAbs(@as(f32, 0.517), totalMass(default()), 0.01);
}

test "no channel is used twice on a board" {
    const c = default();
    var seen: [32]bool = @splat(false);
    for (0..LEG_COUNT) |leg| {
        for (c.channels[leg]) |ch| {
            const idx: usize = @as(usize, c.board[leg]) * 16 + ch;
            try std.testing.expect(!seen[idx]);
            seen[idx] = true;
        }
    }
}

test "each leg has three joints on one board" {
    const c = default();
    for (0..LEG_COUNT) |leg| {
        for (c.channels[leg]) |ch| try std.testing.expect(ch < 16);
    }
    try std.testing.expectEqual(@as(u8, 0), c.board[0]);
    try std.testing.expectEqual(@as(u8, 1), c.board[5]);
}

test "servo index is unique" {
    const c = default();
    _ = c;
    try std.testing.expectEqual(@as(usize, 17), Config.servoIndex(5, 2));
}
