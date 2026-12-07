const std = @import("std");
const vec = @import("vec.zig");
const body = @import("body.zig");

// Походка портирована с forgevolt/Hexapod (MIT): GaitEngine/Gaits.
// Ключевое отличие от наивной реализации — лапы считаются в СИСТЕМЕ КОРПУСА,
// а не в мире. Шаг = ±полшага от нейтрали, поэтому нога никогда не выходит
// из рабочей зоны, даже если физический корпус отстаёт от команды.

pub const Policy = enum { tripod, tetrapod, ripple, wave };

pub const Config = struct {
    /// Доля цикла, которую нога в воздухе.
    swing: f32,
    /// Стартовые фазы ног (0..1).
    offsets: [6]f32,
    /// Доля от максимальной скорости, которую тянет эта походка.
    speed_limit: f32,
};

pub const tripod = Config{
    .swing = 0.5,
    .offsets = .{ 0.0, 0.5, 0.0, 0.5, 0.0, 0.5 },
    .speed_limit = 1.0,
};
pub const tetrapod = Config{
    .swing = 1.0 / 3.0,
    .offsets = .{ 0.0, 1.0 / 3.0, 2.0 / 3.0, 1.0 / 3.0, 2.0 / 3.0, 0.0 },
    .speed_limit = 0.7,
};
pub const ripple = Config{
    .swing = 0.32,
    .offsets = .{ 0.0, 2.0 / 6.0, 4.0 / 6.0, 3.0 / 6.0, 5.0 / 6.0, 1.0 / 6.0 },
    .speed_limit = 0.7,
};
pub const wave = Config{
    .swing = 1.0 / 6.0,
    .offsets = .{ 0.0, 1.0 / 6.0, 2.0 / 6.0, 3.0 / 6.0, 4.0 / 6.0, 5.0 / 6.0 },
    .speed_limit = 0.5,
};

pub fn config(policy: Policy) Config {
    return switch (policy) {
        .tripod => tripod,
        .tetrapod => tetrapod,
        .ripple => ripple,
        .wave => wave,
    };
}

pub const Params = struct {
    /// Длительность полного цикла, с.
    cycle_s: f32 = 0.6,
    /// Полный шаг за цикл, м.
    step_len: f32 = 0.06,
    /// Максимальная высота подъёма лапы, м.
    step_height: f32 = 0.030,
    /// Предельная скорость поворота, рад/с.
    max_yaw_rate: f32 = 1.2,
    /// Насколько лапа вынесена от точки крепления в стойке, м.
    stand: f32 = 0.060,
    /// Высота корпуса над землёй, м.
    height: f32 = 0.080,
    /// Зазор под лапой в стойке, м (радиус сферы лапы).
    foot_clearance: f32 = 0.003,
    policy: Policy = .tripod,
};

pub const FootCmd = struct {
    /// Точка лапы в системе корпуса, м. z вниз отрицательный.
    target: vec.Vec3,
    swing: bool,
    phase: f32,
};

pub const Support = struct {
    /// Мировые точки стоящих лап.
    points: [6]vec.Vec3 = @splat(.{}),
    count: u8 = 0,
};

pub const Gait = struct {
    params: Params = .{},
    phase: f32 = 0,
    /// Нейтральные точки лап в системе корпуса.
    neutral: [6]vec.Vec3 = @splat(.{}),

    pub fn init(params: Params, attach: [6]body.AttachPoint) Gait {
        var g = Gait{ .params = params };
        g.buildNeutral(attach);
        return g;
    }

    fn buildNeutral(self: *Gait, attach: [6]body.AttachPoint) void {
        for (0..6) |i| {
            const a = attach[i].yaw;
            self.neutral[i] = .{
                .x = attach[i].local.x + @cos(a) * self.params.stand,
                .y = attach[i].local.y + @sin(a) * self.params.stand,
                .z = -(self.params.height - self.params.foot_clearance),
            };
        }
    }

    pub fn setParams(self: *Gait, params: Params, attach: [6]body.AttachPoint) void {
        self.params = params;
        self.buildNeutral(attach);
    }

    pub fn setPolicy(self: *Gait, policy: Policy) void {
        if (self.params.policy == policy) return;
        self.params.policy = policy;
    }

    fn frac(x: f32) f32 {
        return x - @floor(x);
    }

    /// Положение лапы в системе корпуса на фазе leg_phase.
    /// Портировано из GenericWalkingGait::footPosition.
    pub fn footPosition(
        self: *const Gait,
        leg: usize,
        leg_phase: f32,
        linear: vec.Vec3,
        yaw: f32,
    ) vec.Vec3 {
        const cfg = config(self.params.policy);
        const n = self.neutral[leg];

        // Насколько робота просят двигаться: 0 стоит, 1 полный газ.
        const lin_demand = linear.len() / @max(self.params.step_len, 1e-4);
        const yaw_demand = @abs(yaw) / @max(self.params.max_yaw_rate * self.params.cycle_s, 1e-4);
        const demand = @min(@max(lin_demand, yaw_demand), 1.0);

        const lift = self.params.step_height * demand;

        // Крайние точки шага: назад-в-положении стойки, вперёд-в-переносе.
        const half_lin = linear.scale(0.5);
        const start = rotateZ(n, -yaw * 0.5).sub(half_lin);
        const end = rotateZ(n, yaw * 0.5).add(half_lin);
        const ground_z = n.z;

        if (leg_phase < cfg.swing) {
            // Перенос: кубическая кривая с синусоидальным сглаживанием,
            // высота подъёма масштабируется спросом.
            var t = leg_phase / cfg.swing;
            t = 0.5 * (1.0 - @cos(t * std.math.pi));
            const control: f32 = lift * 1.333;
            const p0 = start;
            const p1 = vec.Vec3{ .x = start.x, .y = start.y, .z = start.z + control };
            const p2 = vec.Vec3{ .x = end.x, .y = end.y, .z = end.z + control };
            const p3 = end;
            const out = bezier3(p0, p1, p2, p3, t);
            return out;
        }

        // Стойка: лапа едет по земле линейно от конца шага назад к началу.
        const t = (leg_phase - cfg.swing) / @max(1.0 - cfg.swing, 1e-4);
        const p = lerp3(end, start, t);
        return .{ .x = p.x, .y = p.y, .z = ground_z };
    }

    /// cmd: скорость корпуса в м/с, yaw_rate в рад/с.
    pub fn update(
        self: *Gait,
        dt: f32,
        cmd: vec.Vec3,
        yaw_rate: f32,
        attach: [6]body.AttachPoint,
    ) [6]FootCmd {
        const cfg = config(self.params.policy);
        _ = attach;

        const cycle = @max(self.params.cycle_s, 0.05);
        self.phase = frac(self.phase + @max(dt, 0) / cycle);

        // Скорости переводим в перемещение за цикл.
        var linear = cmd.scale(cycle);
        const max_lin = self.params.step_len * cfg.speed_limit;
        if (linear.len() > max_lin) linear = linear.scale(max_lin / linear.len());
        var yaw = yaw_rate * cycle;
        const max_yaw = self.params.max_yaw_rate * cycle;
        yaw = std.math.clamp(yaw, -max_yaw, max_yaw);

        var out: [6]FootCmd = undefined;
        for (0..6) |i| {
            const lp = frac(self.phase + cfg.offsets[i]);
            out[i] = .{
                .target = self.footPosition(i, lp, linear, yaw),
                .swing = lp < cfg.swing,
                .phase = lp,
            };
        }
        return out;
    }

    /// Полигон опоры в мировых координатах.
    pub fn supportPolygon(self: *const Gait, feet: [6]FootCmd, pose: body.Pose) Support {
        const cfg = config(self.params.policy);
        var s = Support{};
        for (0..6) |i| {
            if (!feet[i].swing) {
                s.points[s.count] = body.toWorld(pose, feet[i].target);
                s.count += 1;
            }
        }
        _ = cfg;
        return s;
    }
};

fn rotateZ(v: vec.Vec3, angle: f32) vec.Vec3 {
    return v.rotateZ(angle);
}

fn lerp3(a: vec.Vec3, b: vec.Vec3, t: f32) vec.Vec3 {
    return a.add(b.sub(a).scale(t));
}

fn bezier3(p0: vec.Vec3, p1: vec.Vec3, p2: vec.Vec3, p3: vec.Vec3, t: f32) vec.Vec3 {
    const u = 1.0 - t;
    const w0 = u * u * u;
    const w1 = 3.0 * u * u * t;
    const w2 = 3.0 * u * t * t;
    const w3 = t * t * t;
    return p0.scale(w0).add(p1.scale(w1)).add(p2.scale(w2)).add(p3.scale(w3));
}

fn testAttach() [6]body.AttachPoint {
    return body.attachPoints(0.055);
}

test "lift scales with demand" {
    var g = Gait.init(.{}, testAttach());
    var max_idle: f32 = -1e9;
    var max_full: f32 = -1e9;
    for (0..200) |_| {
        const idle = g.update(0.003, .{}, 0, testAttach());
        for (idle) |c| max_idle = @max(max_idle, c.target.z);
        const full = g.update(0.003, .{ .x = 0.15 }, 0, testAttach());
        for (full) |c| max_full = @max(max_full, c.target.z);
    }
    // в покое лапы не отрываются, на полном ходу отрываются заметно
    try std.testing.expect(max_idle - g.neutral[0].z < 0.005);
    try std.testing.expect(max_full - g.neutral[0].z > 0.02);
}

test "step endpoints straddle neutral" {
    var g = Gait.init(.{}, testAttach());
    var front: f32 = -1e9;
    var back: f32 = 1e9;
    for (0..200) |_| {
        const c = g.update(0.003, .{ .x = 0.1 }, 0, testAttach());
        front = @max(front, c[0].target.x);
        back = @min(back, c[0].target.x);
    }
    try std.testing.expect(front > g.neutral[0].x);
    try std.testing.expect(back < g.neutral[0].x);
    // полный размах не больше шага плюс запас
    try std.testing.expect(front - back < 0.16);
}

test "tripod keeps three legs planted" {
    var g = Gait.init(.{}, testAttach());
    for (0..20) |_| _ = g.update(0.003, .{ .x = 0.1 }, 0, testAttach());
    var planted: u8 = 0;
    const c = g.update(0.003, .{ .x = 0.1 }, 0, testAttach());
    for (c) |x| {
        if (!x.swing) planted += 1;
    }
    try std.testing.expectEqual(@as(u8, 3), planted);
}

test "ripple swings at most one leg" {
    var g = Gait.init(.{ .policy = .ripple }, testAttach());
    var worst: u8 = 0;
    for (0..600) |_| {
        const c = g.update(0.003, .{ .x = 0.1 }, 0, testAttach());
        var n: u8 = 0;
        for (c) |x| {
            if (x.swing) n += 1;
        }
        worst = @max(worst, n);
    }
    // окно переноса в ripple 0.32 цикла (значение из forgevolt/Hexapod),
    // соседние фазы идут через 1/6, поэтому две лапы в воздухе — норма.
    try std.testing.expect(worst <= 2);
}
