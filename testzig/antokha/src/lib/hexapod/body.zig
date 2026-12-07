const std = @import("std");
const vec = @import("vec.zig");

pub const AttachPoint = struct {
    leg_index: u8,
    /// Точка крепления в системе корпуса.
    local: vec.Vec3,
    /// Базовый поворот ноги вокруг Z в системе корпуса.
    yaw: f32,
};

/// Углы крепления ног по часовой, от +X: 0 = передняя правая.
pub const leg_angles = [6]f32{
    -std.math.pi / 6.0,
    -std.math.pi / 2.0,
    -5.0 * std.math.pi / 6.0,
    5.0 * std.math.pi / 6.0,
    std.math.pi / 2.0,
    std.math.pi / 6.0,
};

pub fn attachPoints(radius: f32) [6]AttachPoint {
    var out: [6]AttachPoint = undefined;
    for (leg_angles, 0..) |a, i| {
        out[i] = .{
            .leg_index = @intCast(i),
            .local = .{ .x = radius * @cos(a), .y = radius * @sin(a), .z = 0 },
            .yaw = a,
        };
    }
    return out;
}

pub const Pose = struct {
    pos: vec.Vec3 = .{},
    yaw: f32 = 0,
    pitch: f32 = 0,
    roll: f32 = 0,

    pub fn rotation(self: Pose) vec.Quat {
        return vec.Quat.fromEuler(.{ .roll = self.roll, .pitch = self.pitch, .yaw = self.yaw });
    }
};

pub fn toWorld(pose: Pose, local: vec.Vec3) vec.Vec3 {
    return pose.rotation().rotateVec(local).add(pose.pos);
}

pub fn toLocal(pose: Pose, world: vec.Vec3) vec.Vec3 {
    return pose.rotation().invert().rotateVec(world.sub(pose.pos));
}

pub fn legToWorld(pose: Pose, attach: AttachPoint, p_leg: vec.Vec3) vec.Vec3 {
    const in_body = attach.local.add(p_leg.rotateZ(attach.yaw));
    return toWorld(pose, in_body);
}

pub fn legToLocal(pose: Pose, attach: AttachPoint, world: vec.Vec3) vec.Vec3 {
    return toLocal(pose, world).sub(attach.local).rotateZ(-attach.yaw);
}

/// Точка в системе корпуса -> система конкретной ноги.
pub fn bodyToLeg(attach: AttachPoint, p_body: vec.Vec3) vec.Vec3 {
    return p_body.sub(attach.local).rotateZ(-attach.yaw);
}

test "identity pose keeps coordinates" {
    const p = Pose{};
    const w = toWorld(p, .{ .x = 1, .y = 2, .z = 3 });
    try std.testing.expectApproxEqAbs(@as(f32, 1), w.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 2), w.y, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 3), w.z, 1e-6);
}

test "toLocal is inverse of toWorld" {
    const p = Pose{ .pos = .{ .x = 0.1, .y = -0.2, .z = 0.05 }, .yaw = 0.4, .pitch = 0.1, .roll = -0.05 };
    const v = vec.Vec3{ .x = 0.03, .y = 0.02, .z = -0.01 };
    const back = toLocal(p, toWorld(p, v));
    try std.testing.expectApproxEqAbs(v.x, back.x, 1e-5);
    try std.testing.expectApproxEqAbs(v.y, back.y, 1e-5);
    try std.testing.expectApproxEqAbs(v.z, back.z, 1e-5);
}

test "attach points sit on the hexagon" {
    const a = attachPoints(0.055);
    for (a, 0..) |p, i| {
        const r = @sqrt(p.local.x * p.local.x + p.local.y * p.local.y);
        try std.testing.expectApproxEqAbs(@as(f32, 0.055), r, 1e-5);
        try std.testing.expectApproxEqAbs(@as(f32, 0), p.local.z, 1e-6);
        try std.testing.expectEqual(@as(u8, @intCast(i)), p.leg_index);
    }
}

test "front right leg points to negative y" {
    const a = attachPoints(0.1);
    try std.testing.expectApproxEqAbs(@as(f32, 0.1 * @cos(-std.math.pi / 6.0)), a[0].local.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -0.05), a[0].local.y, 1e-5);
}

test "leg point roundtrips through body frame" {
    const pose = Pose{ .pos = .{ .x = 0.02, .z = 0.1 }, .yaw = 0.3 };
    const attach = attachPoints(0.055)[3];
    const p = vec.Vec3{ .x = 0.07, .y = 0.01, .z = -0.09 };
    const back = legToLocal(pose, attach, legToWorld(pose, attach, p));
    try std.testing.expectApproxEqAbs(p.x, back.x, 1e-5);
    try std.testing.expectApproxEqAbs(p.y, back.y, 1e-5);
    try std.testing.expectApproxEqAbs(p.z, back.z, 1e-5);
}

test "pitch tilts the body forward" {
    const p = Pose{ .pitch = 0.2 };
    const front = toWorld(p, .{ .x = 0.1, .y = 0, .z = 0 });
    try std.testing.expect(front.z < -0.01);
}
