const std = @import("std");
const math = std.math;

// TODO: use @Vector here
pub const Vec3 = struct {
    x: f32 = 0,
    y: f32 = 0,
    z: f32 = 0,

    pub fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }

    pub fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }

    pub fn scale(a: Vec3, s: f32) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }

    pub fn neg(a: Vec3) Vec3 {
        return a.scale(-1);
    }

    pub fn dot(a: Vec3, b: Vec3) f32 {
        return a.x * b.x + a.y * b.y + a.z * b.z;
    }

    pub fn cross(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = a.y * b.z - a.z * b.y,
            .y = a.z * b.x - a.x * b.z,
            .z = a.x * b.y - a.y * b.x,
        };
    }

    pub fn mulComponents(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x * b.x, .y = a.y * b.y, .z = a.z * b.z };
    }

    pub fn len2(a: Vec3) f32 {
        return a.dot(a);
    }

    pub fn len(a: Vec3) f32 {
        return @sqrt(a.len2());
    }

    pub fn normalized(a: Vec3) Vec3 {
        const l = a.len();
        if (l < 1e-9) return .{};
        return a.scale(1.0 / l);
    }

    pub fn rotateX(a: Vec3, angle: f32) Vec3 {
        const c = @cos(angle);
        const s = @sin(angle);
        return .{ .x = a.x, .y = a.y * c - a.z * s, .z = a.y * s + a.z * c };
    }

    pub fn rotateY(a: Vec3, angle: f32) Vec3 {
        const c = @cos(angle);
        const s = @sin(angle);
        return .{ .x = a.x * c + a.z * s, .y = a.y, .z = -a.x * s + a.z * c };
    }

    pub fn rotateZ(a: Vec3, angle: f32) Vec3 {
        const c = @cos(angle);
        const s = @sin(angle);
        return .{ .x = a.x * c - a.y * s, .y = a.x * s + a.y * c, .z = a.z };
    }
};

pub const Euler = struct {
    roll: f32 = 0,
    pitch: f32 = 0,
    yaw: f32 = 0,
};

pub const Quat = struct {
    x: f32 = 0,
    y: f32 = 0,
    z: f32 = 0,
    w: f32 = 1,

    pub fn identity() Quat {
        return .{};
    }

    pub fn fromAxisAngle(axis: Vec3, angle: f32) Quat {
        const n = axis.normalized();
        const s = @sin(angle * 0.5);
        return .{ .x = n.x * s, .y = n.y * s, .z = n.z * s, .w = @cos(angle * 0.5) };
    }

    /// Поворот Z-Y-X: сначала yaw вокруг Z, потом pitch вокруг Y, потом roll вокруг X.
    pub fn fromEuler(e: Euler) Quat {
        const qz = Quat.fromAxisAngle(.{ .z = 1 }, e.yaw);
        const qy = Quat.fromAxisAngle(.{ .y = 1 }, e.pitch);
        const qx = Quat.fromAxisAngle(.{ .x = 1 }, e.roll);
        return qz.mul(qy).mul(qx);
    }

    pub fn mul(a: Quat, b: Quat) Quat {
        return .{
            .w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
            .x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
            .y = a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
            .z = a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        };
    }

    pub fn invert(q: Quat) Quat {
        return .{ .x = -q.x, .y = -q.y, .z = -q.z, .w = q.w };
    }

    pub fn rotateVec(q: Quat, v: Vec3) Vec3 {
        const u = Vec3{ .x = q.x, .y = q.y, .z = q.z };
        const t = u.cross(v).scale(2.0);
        return v.add(t.scale(q.w)).add(u.cross(t));
    }

    pub fn toEuler(q: Quat) Euler {
        const sin_pitch = std.math.clamp(2.0 * (q.w * q.y - q.z * q.x), -1.0, 1.0);
        return .{
            .roll = math.atan2(2.0 * (q.w * q.x + q.y * q.z), 1.0 - 2.0 * (q.x * q.x + q.y * q.y)),
            .pitch = math.asin(sin_pitch),
            .yaw = math.atan2(2.0 * (q.w * q.z + q.x * q.y), 1.0 - 2.0 * (q.y * q.y + q.z * q.z)),
        };
    }
};

/// Приводит угол в интервал (-pi, pi].
pub fn wrapAngle(a: f32) f32 {
    const two_pi = 2.0 * math.pi;
    var r = @mod(a + math.pi, two_pi);
    if (r < 0) r += two_pi;
    return r - math.pi;
}

test "rotateZ on unit x" {
    const v = Vec3{ .x = 1, .y = 0, .z = 0 };
    const r = v.rotateZ(std.math.pi / 2.0);
    try std.testing.expectApproxEqAbs(@as(f32, 0), r.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1), r.y, 1e-5);
}

test "vec arithmetic" {
    const a = Vec3{ .x = 1, .y = 2, .z = 3 };
    const b = Vec3{ .x = 4, .y = 5, .z = 6 };
    const s = a.add(b);
    try std.testing.expectApproxEqAbs(@as(f32, 5), s.x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 32), a.dot(b), 1e-6);
    const c = (Vec3{ .x = 1 }).cross(.{ .y = 1 });
    try std.testing.expectApproxEqAbs(@as(f32, 1), c.z, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 5), (Vec3{ .x = 3, .y = 4 }).len(), 1e-6);
}

test "quat roundtrip" {
    const q = Quat.fromAxisAngle(.{ .z = 1 }, 0.7);
    const v = Vec3{ .x = 0.3, .y = -0.4, .z = 0.2 };
    const back = q.invert().rotateVec(q.rotateVec(v));
    try std.testing.expectApproxEqAbs(v.x, back.x, 1e-5);
    try std.testing.expectApproxEqAbs(v.y, back.y, 1e-5);
    try std.testing.expectApproxEqAbs(v.z, back.z, 1e-5);
}

test "quat identity rotates nothing" {
    const v = Vec3{ .x = 0.1, .y = 0.2, .z = 0.3 };
    const r = Quat.identity().rotateVec(v);
    try std.testing.expectApproxEqAbs(v.x, r.x, 1e-6);
}

test "quat from euler keeps yaw" {
    const e = Quat.fromEuler(.{ .yaw = 0.9 }).toEuler();
    try std.testing.expectApproxEqAbs(@as(f32, 0.9), e.yaw, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0), e.pitch, 1e-5);
}

test "wrapAngle puts pi into range" {
    try std.testing.expectApproxEqAbs(-std.math.pi, wrapAngle(3.0 * std.math.pi), 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0), wrapAngle(2.0 * std.math.pi), 1e-5);
    try std.testing.expectApproxEqAbs(0.5, wrapAngle(0.5), 1e-6);
}
