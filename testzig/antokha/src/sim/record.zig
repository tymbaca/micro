const std = @import("std");
const hex = @import("hexapod");
const sim = @import("sim.zig");
const World = sim.world.World;
const ImuModel = sim.imu_model.ImuModel;

pub const Summary = struct {
    drift: f32 = 0,
    avg_speed: f32 = 0,
    max_saturation: f32 = 0,
    /// Максимальная высота лапы за прогон: лапа вообще отрывается от пола?
    max_foot_z: f32 = 0,
    max_pitch: f32 = 0,
    max_roll: f32 = 0,
    yaw: f32 = 0,
    max_current: f32 = 0,
    fell: bool = false,
    servo_hot: usize = 0,
};

const Ctx = struct {
    world: *World,
    imu: *ImuModel,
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
    const c: *Ctx = @ptrCast(@alignCast(ctx.?));
    return c.imu.sample(c.world, sim.world.physics_dt);
}

/// Прогнать робота без окна и записать телеметрию в CSV.
pub fn run(
    allocator: std.mem.Allocator,
    cfg: hex.config.Config,
    seconds: f32,
    cmd: hex.robot.Command,
    out: *std.ArrayList(u8),
) !Summary {
    var world = try World.init(allocator, cfg);
    defer world.deinit();
    var imu = ImuModel.init(42);
    var ctx = Ctx{ .world = &world, .imu = &imu };

    var robot = hex.robot.Robot.init(
        cfg,
        .{ .ctx = &world, .write_fn = busWrite },
        .{ .ctx = &ctx, .read_fn = imuRead },
        .{},
    );
    robot.controller.base_height = world.height;
    robot.gait.params.height = world.height;
    robot.gait.setParams(robot.gait.params, robot.attach);

    try out.appendSlice(allocator, "t,x,y,z,roll,pitch,yaw,support,saturated,current\n");

    const dt = sim.world.physics_dt;
    const steps: usize = @intFromFloat(seconds / dt);
    var max_sat: f32 = 0;
    var max_current: f32 = 0;
    var max_foot: f32 = 0;
    var max_pitch: f32 = 0;
    var max_roll: f32 = 0;
    var fell = false;
    var line: [256]u8 = undefined;

    for (0..steps) |i| {
        robot.tick(dt, cmd);
        world.step(dt);

        const pos = world.bodyPos();
        const tel = robot.telemetry();
        var sat: usize = 0;
        var current: f32 = 0;
        for (0..hex.config.SERVO_COUNT) |j| {
            if (tel.clamped[j]) sat += 1;
            current += sim.servo_model.current(cfg.servo, world.motorTorque(j));
        }
        const ratio: f32 = @as(f32, @floatFromInt(sat)) / 18.0;
        if (ratio > max_sat) max_sat = ratio;
        if (current > max_current) max_current = current;
        if (tel.fallen) fell = true;
        for (0..6) |k| max_foot = @max(max_foot, world.footPos(k).z);

        const p = world.bodyPose();
        max_pitch = @max(max_pitch, @abs(p.pitch));
        max_roll = @max(max_roll, @abs(p.roll));
        const s = std.fmt.bufPrint(&line, "{d:.4},{d:.4},{d:.4},{d:.4},{d:.4},{d:.4},{d:.4},{d},{d},{d:.3}\n", .{
            @as(f32, @floatFromInt(i)) * dt, pos.x, pos.y, pos.z, p.roll, p.pitch, p.yaw,
            tel.support.count, sat, current,
        }) catch "";
        try out.appendSlice(allocator, s);
    }

    const pos = world.bodyPos();
    var hot: usize = 0;
    for (0..hex.config.SERVO_COUNT) |j| {
        if (@abs(world.motorTorque(j)) >= cfg.servo.stall_torque * 0.95) hot += 1;
    }
    const drift = @sqrt(pos.x * pos.x + pos.y * pos.y);
    const final_pose = world.bodyPose();

    return .{
        .drift = drift,
        .yaw = final_pose.yaw,
        .avg_speed = if (seconds > 0) drift / seconds else 0,
        .max_saturation = max_sat,
        .max_foot_z = max_foot,
        .max_pitch = max_pitch,
        .max_roll = max_roll,
        .max_current = max_current,
        .fell = fell,
        .servo_hot = hot,
    };
}

test "csv has header and one row per step" {
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(std.testing.allocator);
    const summary = try run(std.testing.allocator, hex.config.default(), 0.1, .{}, &buf);
    var lines = std.mem.splitScalar(u8, buf.items, '\n');
    _ = lines.next();
    var n: usize = 0;
    while (lines.next()) |l| {
        if (l.len > 0) n += 1;
    }
    try std.testing.expect(n >= 24);
    try std.testing.expect(!summary.fell);
}

test "walking at full stick speed" {
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(std.testing.allocator);
    const summary = try run(std.testing.allocator, hex.config.default(), 2.0, .{ .vx = 0.15 }, &buf);
    std.debug.print("walk15: drift={d:.3} sat={d:.2} cur={d:.2} pitch={d:.2}\n", .{
        summary.drift, summary.max_saturation, summary.max_current, summary.max_pitch,
    });
    try std.testing.expect(!summary.fell);
}

test "turning in place does not tip over" {
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(std.testing.allocator);
    const summary = try run(std.testing.allocator, hex.config.default(), 2.0, .{ .omega = 0.8 }, &buf);
    std.debug.print("turn: yaw={d:.2} drift={d:.3} pitch={d:.2} roll={d:.2} cur={d:.2}\n", .{
        summary.yaw, summary.drift, summary.max_pitch, summary.max_roll, summary.max_current,
    });
    try std.testing.expect(!summary.fell);
    try std.testing.expect(@abs(summary.yaw) > 0.4);
    try std.testing.expect(summary.max_pitch < 0.5);
    try std.testing.expect(summary.max_roll < 0.5);
}

test "long tibia still stands and walks" {
    var cfg = hex.config.default();
    for (0..6) |i| cfg.legs[i].tibia = 0.100;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(std.testing.allocator);
    const summary = try run(std.testing.allocator, cfg, 2.0, .{ .vx = 0.08 }, &buf);
    std.debug.print("long tibia: drift={d:.3} sat={d:.2} cur={d:.2} pitch={d:.2} fell={}\n", .{
        summary.drift, summary.max_saturation, summary.max_current, summary.max_pitch, summary.fell,
    });
    try std.testing.expect(!summary.fell);
    try std.testing.expect(summary.max_pitch < 0.5);
    try std.testing.expect(summary.drift > 0.01);
}

test "walking forward does not fall and makes some headway" {
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(std.testing.allocator);
    const summary = try run(std.testing.allocator, hex.config.default(), 2.0, .{ .vx = 0.1 }, &buf);
    std.debug.print("walk: drift={d:.3} sat={d:.2} cur={d:.2} fell={} footz={d:.4} pitch={d:.2} roll={d:.2}\n", .{
        summary.drift, summary.max_saturation, summary.max_current, summary.fell, summary.max_foot_z,
        summary.max_pitch, summary.max_roll,
    });
    try std.testing.expect(!summary.fell);
    try std.testing.expect(summary.drift > 0.01);
}
