const std = @import("std");
const hex = @import("hexapod");
const sim = @import("sim.zig");
const World = sim.world.World;
const ImuModel = sim.imu_model.ImuModel;

/// Робот целиком: физический мир с телами, ядро (ноги, походка, контроллер)
/// и датчики. Наружу — только шаг и чтение состояния, как в TODO:
///   hexapod.step(dt, movement)
///   hexapod.getServoValue(legIdx, servoIdx)
pub const Hexapod = struct {
    allocator: std.mem.Allocator,
    cfg: hex.config.Config,
    /// Физика. Указатель на кучу, чтобы адрес не менялся при пересборке.
    world: *World,
    imu: ImuModel,
    robot: hex.robot.Robot,

    pub fn init(self: *Hexapod, allocator: std.mem.Allocator, cfg: hex.config.Config) !void {
        self.allocator = allocator;
        self.cfg = cfg;
        self.world = try allocator.create(World);
        self.world.* = try World.init(allocator, cfg);
        self.imu = ImuModel.init(1234);

        self.robot = hex.robot.Robot.init(
            cfg,
            .{ .ctx = self.world, .write_fn = busWrite },
            .{ .ctx = self, .read_fn = imuRead },
            .{},
        );
        self.syncCore();

        // Первый кадр: сервы стоят в стойке.
        self.robot.tick(0, .{});
    }

    pub fn deinit(self: *Hexapod) void {
        self.world.deinit();
        self.allocator.destroy(self.world);
    }

    /// Новый конфиг: геометрия меняется — пересобираем физику.
    pub fn setConfig(self: *Hexapod, cfg: hex.config.Config) !void {
        self.cfg = cfg;
        self.world.deinit();
        self.world.* = try World.init(self.allocator, cfg);
        self.robot.cfg = cfg;
        self.robot.attach = hex.body.attachPoints(cfg.body_radius);
        for (0..6) |i| self.robot.legs[i] = .{ .geom = cfg.legs[i], .limits = cfg.limits };
        for (0..hex.config.SERVO_COUNT) |i| {
            const lim = cfg.limits[i % 3];
            self.robot.channels[i].angle_min = lim.angle_min;
            self.robot.channels[i].angle_max = lim.angle_max;
        }
        self.syncCore();
        self.reset();
    }

    /// Высота и нейтраль походки должны совпадать с тем, что построила физика.
    fn syncCore(self: *Hexapod) void {
        self.robot.gait.params.height = self.world.height;
        self.robot.gait.setParams(self.robot.gait.params, self.robot.attach);
        self.robot.controller.base_height = self.world.height;
    }

    pub fn reset(self: *Hexapod) void {
        self.world.deinit();
        self.world.* = World.init(self.allocator, self.cfg) catch return;
        self.robot.reset();
        self.robot.tick(0, .{});
    }

    /// Один тик: ядро считает углы, физика их исполняет.
    pub fn step(self: *Hexapod, dt: f32, movement: hex.robot.Command) void {
        self.robot.tick(dt, movement);
        self.world.step(dt);
    }

    /// Целевой угол сервы, рад. legIdx 0..5, servoIdx 0..2 (coxa, femur, tibia).
    pub fn getServoValue(self: *const Hexapod, leg_idx: usize, servo_idx: usize) f32 {
        if (leg_idx > 5 or servo_idx > 2) return 0;
        return self.robot.telemetry().targets[hex.config.Config.servoIndex(leg_idx, servo_idx)];
    }

    pub fn telemetry(self: *const Hexapod) *const hex.robot.Telemetry {
        return self.robot.telemetry();
    }

    pub fn bodyPose(self: *const Hexapod) hex.body.Pose {
        return self.world.bodyPose();
    }

    pub fn bodyPos(self: *const Hexapod) hex.vec.Vec3 {
        return self.world.bodyPos();
    }

    pub fn legPoints(self: *const Hexapod, i: usize) [3]hex.vec.Vec3 {
        return self.world.legPoints(i);
    }

    pub fn footPos(self: *const Hexapod, i: usize) hex.vec.Vec3 {
        return self.world.footPos(i);
    }

    pub fn motorTorque(self: *const Hexapod, i: usize) f32 {
        return self.world.motorTorque(i);
    }

    pub fn setPolicy(self: *Hexapod, p: hex.gait.Policy) void {
        self.robot.gait.setPolicy(p);
    }

    pub fn policy(self: *const Hexapod) hex.gait.Policy {
        return self.robot.gait.params.policy;
    }
};

fn busWrite(ctx: ?*anyopaque, targets: []const f32, t_ms: u32) void {
    _ = t_ms;
    const w: *World = @ptrCast(@alignCast(ctx.?));
    if (targets.len != hex.config.SERVO_COUNT) return;
    var t: [hex.config.SERVO_COUNT]f32 = undefined;
    @memcpy(&t, targets);
    w.setTargets(&t);
}

fn imuRead(ctx: ?*anyopaque) hex.ports.imu.ImuSample {
    const h: *Hexapod = @ptrCast(@alignCast(ctx.?));
    return h.imu.sample(h.world, sim.world.physics_dt);
}

test "hexapod steps and exposes servo values" {
    const allocator = std.testing.allocator;
    var hx: Hexapod = undefined;
    try hx.init(allocator, hex.config.default());
    defer hx.deinit();

    for (0..120) |_| hx.step(sim.world.physics_dt, .{ .vx = 0.05 });

    const v = hx.getServoValue(0, 1);
    try std.testing.expect(std.math.isFinite(v));
    try std.testing.expect(@abs(v) > 0.001);
    try std.testing.expect(hx.bodyPos().z > 0.02);
    // индексы вне диапазона не ломают
    try std.testing.expectEqual(@as(f32, 0), hx.getServoValue(9, 9));
}
