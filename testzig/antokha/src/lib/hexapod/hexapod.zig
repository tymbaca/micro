const std = @import("std");
const vec = @import("vec.zig");
const body = @import("body.zig");
const config = @import("config.zig");
const leg_mod = @import("leg.zig");
const gait_mod = @import("gait.zig");
const controller_mod = @import("controller.zig");
const servo_map = @import("servo_map.zig");
const input = @import("input.zig");
const ImuPort = @import("ports/imu.zig").Imu;
const ImuSample = @import("ports/imu.zig").ImuSample;
const Clock = @import("ports/clock.zig").Clock;

pub const Command = controller_mod.Command;
pub const Keys = input.Keys;

pub const Telemetry = struct {
    /// Углы по всем 18 сервам, рад.
    targets: [config.SERVO_COUNT]f32 = @splat(0),
    /// Цель упёрлась в предел сервы или в рабочую зону ноги.
    clamped: [config.SERVO_COUNT]bool = @splat(false),
    pose: body.Pose = .{},
    gait_phase: f32 = 0,
    support: gait_mod.Support = .{},
    imu: ImuSample = .{},
    fallen: bool = false,
};

/// Сам робот: ноги, походка, контроллер и датчики.
/// Про физику и сервоприводы ничего не знает: после step() отдаёт целевые
/// углы, а применяет их либо симуляция (к world), либо прошивка (к PCA9685).
pub const Hexapod = struct {
    cfg: config.Config,
    attach: [6]body.AttachPoint,
    legs: [6]leg_mod.Leg,
    channels: [config.SERVO_COUNT]servo_map.Channel,
    controller: controller_mod.Controller,
    gait: gait_mod.Gait,
    imu_port: ImuPort,
    clock: Clock,
    tel: Telemetry = .{},

    pub fn init(cfg: config.Config, imu_port: ImuPort, clock: Clock) Hexapod {
        var h = Hexapod{
            .cfg = cfg,
            .attach = body.attachPoints(cfg.body_radius),
            .legs = undefined,
            .channels = undefined,
            .controller = controller_mod.Controller.init(.{}),
            .gait = gait_mod.Gait.init(.{}, body.attachPoints(cfg.body_radius)),
            .imu_port = imu_port,
            .clock = clock,
        };
        h.applyConfig(cfg);
        return h;
    }

    /// Сменить конфиг на лету: геометрия ног, каналы, пределы.
    pub fn applyConfig(self: *Hexapod, cfg: config.Config) void {
        self.cfg = cfg;
        self.attach = body.attachPoints(cfg.body_radius);
        for (0..6) |i| {
            self.legs[i] = .{ .geom = cfg.legs[i], .limits = cfg.limits };
        }
        for (0..config.SERVO_COUNT) |i| {
            const lim = cfg.limits[i % 3];
            self.channels[i] = .{
                .angle_min = lim.angle_min,
                .angle_max = lim.angle_max,
                .deadband = cfg.servo.deadband,
            };
        }
        self.gait.setParams(self.gait.params, self.attach);
    }

    pub fn reset(self: *Hexapod) void {
        self.controller = controller_mod.Controller.init(.{});
        self.gait = gait_mod.Gait.init(self.gait.params, self.attach);
        self.tel = .{};
    }

    /// Посчитать шаг. Целевые углы кладутся в telemetry().targets,
    /// читать их через getServoValue().
    pub fn step(self: *Hexapod, dt: f32, cmd: Command) void {
        self.controller.update(dt, cmd);
        const pose = self.controller.pose();

        const feet = self.gait.update(dt, .{
            .x = self.controller.cmd.vx,
            .y = self.controller.cmd.vy,
        }, self.controller.cmd.omega, self.attach);

        for (0..6) |li| {
            const p_leg = body.bodyToLeg(self.attach[li], feet[li].target);
            const res = self.legs[li].inverse(p_leg);
            const angles = [3]f32{ res.joints.yaw, res.joints.pitch, res.joints.knee };
            for (0..3) |ji| {
                const idx = config.Config.servoIndex(li, ji);
                const lim = self.cfg.limits[ji];
                const a = std.math.clamp(angles[ji], lim.angle_min, lim.angle_max);
                self.tel.targets[idx] = a;
                self.tel.clamped[idx] = res.clamped or a != angles[ji];
            }
        }

        self.tel.pose = pose;
        self.tel.gait_phase = self.gait.phase;
        self.tel.support = self.gait.supportPolygon(feet, pose);
        self.tel.imu = self.imu_port.read();
        if (self.tel.imu.valid) {
            const a = self.tel.imu.accel;
            self.tel.fallen = a.len() < 4.0;
        }
    }

    /// Целевой угол сервы, рад. leg 0..5, joint 0..2 (coxa, femur, tibia).
    pub fn getServoValue(self: *const Hexapod, leg: usize, joint: usize) f32 {
        if (leg > 5 or joint > 2) return 0;
        return self.tel.targets[config.Config.servoIndex(leg, joint)];
    }

    /// Время последнего тика для прошивки, мс.
    pub fn nowMs(self: *const Hexapod) u32 {
        return self.clock.now_ms();
    }

    pub fn telemetry(self: *const Hexapod) *const Telemetry {
        return &self.tel;
    }

    pub fn setPolicy(self: *Hexapod, policy: gait_mod.Policy) void {
        self.gait.setPolicy(policy);
    }
};

test "step produces 18 finite servo values" {
    var hx = Hexapod.init(config.default(), .{}, .{});
    for (0..10) |_| hx.step(0.005, .{});
    for (0..6) |leg| {
        for (0..3) |joint| {
            try std.testing.expect(std.math.isFinite(hx.getServoValue(leg, joint)));
        }
    }
    try std.testing.expectEqual(@as(f32, 0), hx.getServoValue(9, 9));
}

test "walking changes the servo targets" {
    var hx = Hexapod.init(config.default(), .{}, .{});
    hx.step(0.005, .{});
    const first = hx.telemetry().targets;
    for (0..40) |_| hx.step(0.005, .{ .vx = 0.15 });
    try std.testing.expect(!std.mem.eql(f32, &first, &hx.telemetry().targets));
}

test "targets never exceed servo limits" {
    var hx = Hexapod.init(config.default(), .{}, .{});
    for (0..600) |_| {
        hx.step(0.005, .{ .vx = 0.3, .omega = 2.0 });
        for (0..3) |joint| {
            const lim = config.default().limits[joint];
            for (0..6) |leg| {
                const v = hx.getServoValue(leg, joint);
                try std.testing.expect(v >= lim.angle_min - 1e-3 and v <= lim.angle_max + 1e-3);
            }
        }
    }
}

test "reset returns to the start pose" {
    var hx = Hexapod.init(config.default(), .{}, .{});
    for (0..100) |_| hx.step(0.005, .{ .vx = 0.15, .omega = 0.5 });
    hx.reset();
    hx.step(0.005, .{});
    try std.testing.expectApproxEqAbs(@as(f32, 0), hx.telemetry().pose.pos.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0), hx.telemetry().pose.yaw, 1e-5);
}

test "standing robot is not fallen without imu" {
    var hx = Hexapod.init(config.default(), .{}, .{});
    for (0..10) |_| hx.step(0.005, .{});
    try std.testing.expect(!hx.telemetry().fallen);
}
