const std = @import("std");
const vec = @import("vec.zig");
const body = @import("body.zig");

pub const Policy = enum {
    /// Две группы по три ноги.
    tripod,
    /// По одной ноге в переносе, фронт-тыл по кругу.
    ripple,
};

pub const Params = struct {
    /// Длительность полного цикла, с.
    cycle_s: f32 = 0.6,
    /// Доля цикла, которую нога стоит на земле (для трипода).
    duty: f32 = 0.5,
    /// Полный ход лапы за цикл, м.
    stride: f32 = 0.030,
    /// Потолок шага, чтобы нога не вылетала из рабочей зоны.
    stride_max: f32 = 0.045,
    /// Высота подъёма лапы, м.
    lift: f32 = 0.015,
    /// Насколько лапа вынесена от точки крепления в стойке, м.
    stand: f32 = 0.060,
    /// Какая походка активна.
    policy: Policy = .tripod,
};

pub const FootCmd = struct {
    target: vec.Vec3,
    swing: bool,
    phase: f32,
};

pub const Support = struct {
    points: [6]vec.Vec3 = @splat(.{}),
    count: u8 = 0,
};

const tripod_offset = [6]f32{ 0.0, 0.5, 0.0, 0.5, 0.0, 0.5 };
const ripple_offset = [6]f32{ 0.0, 2.0 / 6.0, 4.0 / 6.0, 1.0 / 6.0, 3.0 / 6.0, 5.0 / 6.0 };

/// Сдвиг фазы ноги для выбранной походки.
pub fn legOffset(policy: Policy, leg: usize) f32 {
    return switch (policy) {
        .tripod => tripod_offset[leg],
        .ripple => ripple_offset[leg],
    };
}

/// Доля цикла в стойке. Трипод держит три ноги разом, ripple — пять.
pub fn effectiveDuty(params: Params) f32 {
    return switch (params.policy) {
        .tripod => params.duty,
        .ripple => 5.0 / 6.0,
    };
}

pub const Gait = struct {
    params: Params = .{},
    phase: f32 = 0,
    ground_z: f32 = 0,
    planted: [6]vec.Vec3 = @splat(.{}),
    swing_from: [6]vec.Vec3 = @splat(.{}),
    swing_to: [6]vec.Vec3 = @splat(.{}),
    prev_phase: [6]f32 = @splat(0),
    started: [6]bool = @splat(false),

    pub fn init(params: Params) Gait {
        return .{ .params = params };
    }

    fn frac(x: f32) f32 {
        return x - @floor(x);
    }

    fn neutral(self: *const Gait, pose: body.Pose, attach: body.AttachPoint) vec.Vec3 {
        const base = body.toWorld(pose, attach.local);
        const a = pose.yaw + attach.yaw;
        return .{
            .x = base.x + @cos(a) * self.params.stand,
            .y = base.y + @sin(a) * self.params.stand,
            .z = self.ground_z,
        };
    }

    pub fn update(
        self: *Gait,
        dt: f32,
        pose: body.Pose,
        cmd_xy: vec.Vec3,
        omega: f32,
        attach: [6]body.AttachPoint,
        ground_z: f32,
    ) [6]FootCmd {
        self.ground_z = ground_z;
        const cycle = @max(self.params.cycle_s, 1e-3);
        self.phase = frac(self.phase + @max(dt, 0) / cycle);

        const travel = cmd_xy.len();
        var dir = vec.Vec3{};
        if (travel > 1e-3) dir = cmd_xy.scale(1.0 / travel);

        var out: [6]FootCmd = undefined;
        for (0..6) |i| {
            const lp = frac(self.phase + legOffset(self.params.policy, i));
            const duty = effectiveDuty(self.params);
            const swing = lp >= duty;
            const np = self.neutral(pose, attach[i]);

            const r0 = vec.Vec3{ .x = attach[i].local.x, .y = attach[i].local.y };
            const r = r0.rotateZ(pose.yaw);
            const v_leg = cmd_xy.add(.{ .x = -omega * r.y, .y = omega * r.x });
            const speed_leg = v_leg.len();

            if (!self.started[i]) {
                self.planted[i] = np;
                self.started[i] = true;
                self.prev_phase[i] = lp;
            }

            if (swing and self.prev_phase[i] < duty) {
                self.swing_from[i] = self.planted[i];
                var d = dir;
                if (speed_leg > 1e-3) d = v_leg.scale(1.0 / speed_leg);
                if (d.len() < 1e-3) {
                    const a = pose.yaw + attach[i].yaw;
                    d = .{ .x = @cos(a), .y = @sin(a), .z = 0 };
                }
                // Шаг подстраивается под команду: за одну стойку корпус уедет
                // на v * duty * cycle, значит лапу надо поставить на половину
                // этого пути вперёд, иначе нога упрётся в предел зоны.
                const step = if (speed_leg > 1e-3)
                    std.math.clamp(speed_leg * duty * cycle, 0.003, self.params.stride_max)
                else
                    self.params.stride;
                self.swing_to[i] = np.add(d.scale(step * 0.5));
                self.swing_to[i].z = ground_z;
            }

            if (swing) {
                const span = @max(1.0 - duty, 1e-3);
                const t = std.math.clamp((lp - duty) / span, 0, 1);
                const p = self.swing_from[i].add(self.swing_to[i].sub(self.swing_from[i]).scale(t));
                out[i] = .{
                    .target = .{
                        .x = p.x,
                        .y = p.y,
                        .z = ground_z + self.params.lift * @sin(std.math.pi * t),
                    },
                    .swing = true,
                    .phase = lp,
                };
            } else {
                if (!swing and self.prev_phase[i] >= duty) {
                    self.planted[i] = self.swing_to[i];
                }
                out[i] = .{
                    .target = self.planted[i],
                    .swing = false,
                    .phase = lp,
                };
            }
            self.prev_phase[i] = lp;
        }
        return out;
    }

    /// Переключить походку на ходу: фаза сохраняется, ноги переносятся заново.
    pub fn setPolicy(self: *Gait, policy: Policy) void {
        if (self.params.policy == policy) return;
        self.params.policy = policy;
        self.started = @splat(false);
    }

    pub fn supportPolygon(self: *const Gait) Support {
        var s = Support{};
        for (0..6) |i| {
            if (self.started[i] and self.prev_phase[i] < effectiveDuty(self.params)) {
                s.points[s.count] = self.planted[i];
                s.count += 1;
            }
        }
        return s;
    }
};

fn testAttach() [6]body.AttachPoint {
    return body.attachPoints(0.055);
}

test "tripod groups are out of phase" {
    var g = Gait.init(.{});
    _ = g.update(0.0, .{}, .{}, 0, testAttach(), 0);
    const a_swing = g.prev_phase[0] >= g.params.duty or g.prev_phase[2] >= g.params.duty or g.prev_phase[4] >= g.params.duty;
    const b_swing = g.prev_phase[1] >= g.params.duty or g.prev_phase[3] >= g.params.duty or g.prev_phase[5] >= g.params.duty;
    try std.testing.expect(a_swing != b_swing);
}

test "stance fraction matches duty" {
    var g = Gait.init(.{});
    var stance: f32 = 0;
    const steps = 1000;
    for (0..steps) |_| {
        const c = g.update(0.0006, .{}, .{}, 0, testAttach(), 0);
        for (c) |x| {
            if (!x.swing) stance += 1;
        }
    }
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), stance / @as(f32, steps * 6), 0.02);
}

test "swing foot rises above ground and returns" {
    var g = Gait.init(.{});
    var max_z: f32 = -1e9;
    for (0..200) |_| {
        const c = g.update(0.003, .{}, .{}, 0, testAttach(), 0);
        max_z = @max(max_z, c[0].target.z);
    }
    try std.testing.expect(max_z > 0.010);
    try std.testing.expect(max_z < 0.020);
}

test "stance feet do not move" {
    var g = Gait.init(.{});
    var start: vec.Vec3 = .{};
    var seen = false;
    for (0..200) |_| {
        const c = g.update(0.003, .{}, .{}, 0, testAttach(), 0);
        if (!c[0].swing) {
            if (!seen) {
                start = c[0].target;
                seen = true;
            } else {
                try std.testing.expectApproxEqAbs(start.x, c[0].target.x, 1e-5);
                try std.testing.expectApproxEqAbs(start.y, c[0].target.y, 1e-5);
            }
        }
    }
}

test "foot does not teleport across the phase wrap" {
    var g = Gait.init(.{});
    var prev = g.update(0.0, .{}, .{}, 0, testAttach(), 0)[0].target;
    var worst: f32 = 0;
    for (0..2000) |_| {
        const t = g.update(0.001, .{}, .{}, 0, testAttach(), 0)[0].target;
        worst = @max(worst, t.sub(prev).len());
        prev = t;
    }
    try std.testing.expect(worst < 0.02);
}

test "ripple swings exactly one leg at a time" {
    var g = Gait.init(.{ .policy = .ripple });
    var worst: u8 = 0;
    for (0..600) |_| {
        const c = g.update(0.003, .{}, .{}, 0, testAttach(), 0);
        var n: u8 = 0;
        for (c) |x| {
            if (x.swing) n += 1;
        }
        worst = @max(worst, n);
    }
    try std.testing.expect(worst == 1);
}

test "ripple keeps five legs planted" {
    var g = Gait.init(.{ .policy = .ripple });
    for (0..20) |_| _ = g.update(0.003, .{}, .{}, 0, testAttach(), 0);
    try std.testing.expectEqual(@as(u8, 5), g.supportPolygon().count);
}

test "switching policy keeps the phase" {
    var g = Gait.init(.{});
    for (0..30) |_| _ = g.update(0.01, .{}, .{}, 0, testAttach(), 0);
    const phase = g.phase;
    g.setPolicy(.ripple);
    try std.testing.expectApproxEqAbs(phase, g.phase, 1e-6);
    for (0..20) |_| _ = g.update(0.003, .{}, .{}, 0, testAttach(), 0);
    try std.testing.expectEqual(@as(u8, 5), g.supportPolygon().count);
}

test "support polygon counts stance legs" {
    var g = Gait.init(.{});
    for (0..10) |_| _ = g.update(0.003, .{}, .{}, 0, testAttach(), 0);
    try std.testing.expectEqual(@as(u8, 3), g.supportPolygon().count);
}
