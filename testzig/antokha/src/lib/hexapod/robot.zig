const std = @import("std");
const vec = @import("vec.zig");
const body = @import("body.zig");
const config = @import("config.zig");
const leg_mod = @import("leg.zig");
const gait_mod = @import("gait.zig");
const controller_mod = @import("controller.zig");
const servo_map = @import("servo_map.zig");
const input = @import("input.zig");
const ServoBus = @import("ports/servo_bus.zig").ServoBus;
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

pub const Robot = struct {
    cfg: config.Config,
    attach: [6]body.AttachPoint,
    legs: [6]leg_mod.Leg,
    channels: [config.SERVO_COUNT]servo_map.Channel,
    controller: controller_mod.Controller,
    gait: gait_mod.Gait,
    bus: ServoBus,
    imu_port: ImuPort,
    clock: Clock,
    tel: Telemetry = .{},

    pub fn init(cfg: config.Config, bus: ServoBus, imu_port: ImuPort, clock: Clock) Robot {
        var r = Robot{
            .cfg = cfg,
            .attach = body.attachPoints(cfg.body_radius),
            .legs = undefined,
            .channels = undefined,
            .controller = controller_mod.Controller.init(.{}),
            .gait = gait_mod.Gait.init(.{}, body.attachPoints(cfg.body_radius)),
            .bus = bus,
            .imu_port = imu_port,
            .clock = clock,
        };
        for (0..6) |i| {
            r.legs[i] = .{ .geom = cfg.legs[i], .limits = cfg.limits };
        }
        for (0..config.SERVO_COUNT) |i| {
            const lim = cfg.limits[i % 3];
            r.channels[i] = .{
                .angle_min = lim.angle_min,
                .angle_max = lim.angle_max,
                .deadband = cfg.servo.deadband,
            };
        }
        return r;
    }

    pub fn reset(self: *Robot) void {
        self.controller = controller_mod.Controller.init(.{});
        self.gait = gait_mod.Gait.init(self.gait.params, self.attach);
        self.tel = .{};
    }

    pub fn tick(self: *Robot, dt: f32, cmd: Command) void {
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

        self.bus.write(&self.tel.targets, self.clock.now_ms());
    }

    pub fn telemetry(self: *const Robot) *const Telemetry {
        return &self.tel;
    }
};

const FakeBus = struct {
    last: [config.SERVO_COUNT]f32 = @splat(0),
    calls: usize = 0,

    fn write(ctx: ?*anyopaque, targets: []const f32, t: u32) void {
        _ = t;
        const self: *FakeBus = @ptrCast(@alignCast(ctx.?));
        @memcpy(self.last[0..targets.len], targets);
        self.calls += 1;
    }
};

fn testRobot(bus: *FakeBus) Robot {
    return Robot.init(config.default(), .{ .ctx = bus, .write_fn = FakeBus.write }, .{}, .{});
}

test "tick writes 18 finite targets" {
    var bus = FakeBus{};
    var robot = testRobot(&bus);
    for (0..10) |_| robot.tick(0.005, .{});
    try std.testing.expectEqual(@as(usize, 10), bus.calls);
    for (bus.last) |a| try std.testing.expect(std.math.isFinite(a));
}

test "walking changes the servo targets" {
    var bus = FakeBus{};
    var robot = testRobot(&bus);
    robot.tick(0.005, .{});
    const first = bus.last;
    for (0..40) |_| robot.tick(0.005, .{ .vx = 0.15 });
    try std.testing.expect(!std.mem.eql(f32, &first, &bus.last));
}

test "targets never exceed servo limits" {
    var bus = FakeBus{};
    var robot = testRobot(&bus);
    for (0..600) |_| {
        robot.tick(0.005, .{ .vx = 0.3, .omega = 2.0 });
        for (robot.telemetry().targets) |a| try std.testing.expect(@abs(a) <= 1.5708 + 1e-3);
    }
}

test "reset returns to the start pose" {
    var bus = FakeBus{};
    var robot = testRobot(&bus);
    for (0..100) |_| robot.tick(0.005, .{ .vx = 0.15, .omega = 0.5 });
    robot.reset();
    robot.tick(0.005, .{});
    try std.testing.expectApproxEqAbs(@as(f32, 0), robot.telemetry().pose.pos.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0), robot.telemetry().pose.yaw, 1e-5);
}

test "standing robot is not fallen without imu" {
    var bus = FakeBus{};
    var robot = testRobot(&bus);
    for (0..10) |_| robot.tick(0.005, .{});
    try std.testing.expect(!robot.telemetry().fallen);
}
