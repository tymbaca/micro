const std = @import("std");
const vec = @import("vec.zig");
const config = @import("config.zig");

pub const Joints = struct {
    yaw: f32 = 0,
    pitch: f32 = 0,
    knee: f32 = 0,
};

pub const Result = struct {
    joints: Joints,
    clamped: bool,
};

pub const Leg = struct {
    geom: config.LegGeom = .{},
    limits: [3]config.Limits = config.default_limits,

    /// Точка лапы в системе ноги: начало в оси coxa, +X вдоль coxa, +Z вверх.
    pub fn forward(self: Leg, q: Joints) vec.Vec3 {
        const g = self.geom;
        const u = g.coxa + g.femur * @cos(q.pitch) + g.tibia * @cos(q.pitch + q.knee);
        const z = g.femur * @sin(q.pitch) + g.tibia * @sin(q.pitch + q.knee);
        return .{ .x = u * @cos(q.yaw), .y = u * @sin(q.yaw), .z = z };
    }

    pub fn inverse(self: Leg, target: vec.Vec3) Result {
        const g = self.geom;
        const eps = 1e-4;

        var yaw = std.math.atan2(target.y, target.x);
        if (target.x == 0 and target.y == 0) yaw = 0;

        const u = @sqrt(target.x * target.x + target.y * target.y) - g.coxa;
        const d_raw = @sqrt(u * u + target.z * target.z);

        const d_min = @abs(g.femur - g.tibia) + eps;
        const d_max = g.femur + g.tibia - eps;
        const d = std.math.clamp(d_raw, d_min, d_max);
        var clamped = d != d_raw;

        const cos_gamma = std.math.clamp((g.femur * g.femur + g.tibia * g.tibia - d * d) /
            (2.0 * g.femur * g.tibia), -1.0, 1.0);
        const gamma = std.math.acos(cos_gamma);

        const cos_alpha = std.math.clamp((g.femur * g.femur + d * d - g.tibia * g.tibia) /
            (2.0 * g.femur * d), -1.0, 1.0);
        const pitch = std.math.atan2(target.z, u) + std.math.acos(cos_alpha);
        const knee = -(std.math.pi - gamma);

        const yaw_c = std.math.clamp(yaw, self.limits[0].angle_min, self.limits[0].angle_max);
        const pitch_c = std.math.clamp(pitch, self.limits[1].angle_min, self.limits[1].angle_max);
        const knee_c = std.math.clamp(knee, self.limits[2].angle_min, self.limits[2].angle_max);
        if (pitch_c != pitch or knee_c != knee or yaw_c != yaw) clamped = true;

        return .{
            .joints = .{ .yaw = yaw_c, .pitch = pitch_c, .knee = knee_c },
            .clamped = clamped,
        };
    }

    pub fn reachable(self: Leg, target: vec.Vec3) bool {
        return !self.inverse(target).clamped;
    }
};

fn testLeg() Leg {
    return .{};
}

test "inverse then forward returns the same point" {
    const leg = testLeg();
    const targets = [_]vec.Vec3{
        .{ .x = 0.08, .y = 0.0, .z = -0.08 },
        .{ .x = 0.10, .y = 0.05, .z = -0.05 },
        .{ .x = 0.05, .y = -0.06, .z = -0.10 },
    };
    for (targets) |t| {
        const r = leg.inverse(t);
        const back = leg.forward(r.joints);
        try std.testing.expectApproxEqAbs(t.x, back.x, 1e-3);
        try std.testing.expectApproxEqAbs(t.y, back.y, 1e-3);
        try std.testing.expectApproxEqAbs(t.z, back.z, 1e-3);
        try std.testing.expect(!r.clamped);
    }
}

test "far target is clamped, not NaN" {
    const r = testLeg().inverse(.{ .x = 1.0, .y = 0.0, .z = -0.2 });
    try std.testing.expect(r.clamped);
    try std.testing.expect(std.math.isFinite(r.joints.knee));
    try std.testing.expect(std.math.isFinite(r.joints.pitch));
}

test "too close target is clamped" {
    const r = testLeg().inverse(.{ .x = 0.026, .y = 0.0, .z = 0.0 });
    try std.testing.expect(r.clamped);
}

test "target on the coxa axis does not produce NaN" {
    const r = testLeg().inverse(.{ .x = 0.0, .y = 0.0, .z = 0.0 });
    try std.testing.expect(std.math.isFinite(r.joints.yaw));
    try std.testing.expect(std.math.isFinite(r.joints.pitch));
    try std.testing.expect(std.math.isFinite(r.joints.knee));
}

test "knee is bent downward for a target below" {
    const r = testLeg().inverse(.{ .x = 0.09, .y = 0, .z = -0.09 });
    try std.testing.expect(r.joints.knee < 0);
}

test "yaw follows the target direction" {
    // yaw ограничен ±1.2 рад, поэтому берём направление внутри зоны
    const r = testLeg().inverse(.{ .x = 0.06, .y = 0.05, .z = -0.08 });
    const expected = std.math.atan2(@as(f32, 0.05), @as(f32, 0.06));
    try std.testing.expectApproxEqAbs(expected, r.joints.yaw, 0.05);
}

test "reachable rejects a stretched leg" {
    try std.testing.expect(!testLeg().reachable(.{ .x = 0.5, .y = 0, .z = 0 }));
    try std.testing.expect(testLeg().reachable(.{ .x = 0.09, .y = 0, .z = -0.08 }));
}
