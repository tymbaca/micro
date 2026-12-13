const std = @import("std");
const hex = @import("hexapod");
const world_mod = @import("world.zig");
const imu_mod = @import("imu_model.zig");
const World = world_mod.World;
const ImuModel = imu_mod.ImuModel;

/// Симуляция: физический мир + робот + синтетический IMU.
/// Робот (`hex.Hexapod`) про мир не знает. Здесь мы его шагаем,
/// забираем целевые углы и применяем их к телам.
pub const Simulator = struct {
    allocator: std.mem.Allocator,
    cfg: hex.config.Config,
    world: *World,
    imu: ImuModel,
    robot: hex.hexapod.Hexapod,

    pub fn init(self: *Simulator, allocator: std.mem.Allocator, cfg: hex.config.Config) !void {
        self.allocator = allocator;
        self.cfg = cfg;
        self.world = try allocator.create(World);
        self.world.* = try World.init(allocator, cfg);
        self.imu = ImuModel.init(1234);

        self.robot = hex.hexapod.Hexapod.init(
            cfg,
            .{ .ctx = self, .read_fn = imuRead },
            .{},
        );
        self.syncCore();
        self.applyServos();
    }

    pub fn deinit(self: *Simulator) void {
        self.world.deinit();
        self.allocator.destroy(self.world);
    }

    /// Новая геометрия: пересобрать мир и робота.
    pub fn setConfig(self: *Simulator, cfg: hex.config.Config) !void {
        self.cfg = cfg;
        self.world.deinit();
        self.world.* = try World.init(self.allocator, cfg);
        self.robot.applyConfig(cfg);
        self.syncCore();
        self.applyServos();
    }

    /// Высота корпуса из физики должна совпасть с нейтралью походки.
    fn syncCore(self: *Simulator) void {
        self.robot.gait.params.height = self.world.height;
        self.robot.gait.setParams(self.robot.gait.params, self.robot.attach);
        self.robot.controller.base_height = self.world.height;
    }

    pub fn reset(self: *Simulator) void {
        self.world.deinit();
        self.world.* = World.init(self.allocator, self.cfg) catch return;
        self.robot.reset();
        self.applyServos();
    }

    /// Один тик: робот считает углы, физика исполняет.
    pub fn step(self: *Simulator, dt: f32, movement: hex.hexapod.Command) void {
        self.robot.step(dt, movement);
        self.applyServos();
        self.world.step(dt);
    }

    /// Взять целевые углы из робота и отдать их сочленениям.
    fn applyServos(self: *Simulator) void {
        var targets: [hex.config.SERVO_COUNT]f32 = undefined;
        for (0..6) |leg| {
            for (0..3) |joint| {
                targets[hex.config.Config.servoIndex(leg, joint)] = self.robot.getServoValue(leg, joint);
            }
        }
        self.world.setTargets(&targets);
    }

    pub fn telemetry(self: *const Simulator) *const hex.hexapod.Telemetry {
        return self.robot.telemetry();
    }

    pub fn bodyPose(self: *const Simulator) hex.body.Pose {
        return self.world.bodyPose();
    }

    pub fn bodyPos(self: *const Simulator) hex.vec.Vec3 {
        return self.world.bodyPos();
    }

    pub fn legPoints(self: *const Simulator, i: usize) [3]hex.vec.Vec3 {
        return self.world.legPoints(i);
    }

    pub fn footPos(self: *const Simulator, i: usize) hex.vec.Vec3 {
        return self.world.footPos(i);
    }

    pub fn motorTorque(self: *const Simulator, i: usize) f32 {
        return self.world.motorTorque(i);
    }

    pub fn setPolicy(self: *Simulator, p: hex.gait.Policy) void {
        self.robot.setPolicy(p);
    }

    pub fn policy(self: *const Simulator) hex.gait.Policy {
        return self.robot.gait.params.policy;
    }
};

fn imuRead(ctx: ?*anyopaque) hex.ports.imu.ImuSample {
    const s: *Simulator = @ptrCast(@alignCast(ctx.?));
    return s.imu.sample(s.world, world_mod.physics_dt);
}

test "simulator steps and stands" {
    const allocator = std.testing.allocator;
    var simu: Simulator = undefined;
    try simu.init(allocator, hex.config.default());
    defer simu.deinit();

    for (0..240) |_| simu.step(world_mod.physics_dt, .{});
    try std.testing.expect(simu.bodyPos().z > 0.05);
    try std.testing.expect(std.math.isFinite(simu.telemetry().targets[0]));
}
