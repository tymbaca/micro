const std = @import("std");
const body = @import("body.zig");
const vec = @import("vec.zig");

pub const Command = struct {
    /// Вперёд/назад, м/с.
    vx: f32 = 0,
    /// Влево/вправо, м/с.
    vy: f32 = 0,
    /// Поворот, рад/с (плюс — влево).
    omega: f32 = 0,
    /// Смещение высоты корпуса от базовой, м.
    height: f32 = 0,
    pitch: f32 = 0,
    roll: f32 = 0,
};

pub const Controller = struct {
    cmd: Command = .{},
    current: body.Pose = .{},
    base_height: f32 = 0.08,
    max_accel: f32 = 0.5,
    max_omega_accel: f32 = 6.0,
    max_dt: f32 = 0.05,

    pub fn init(cmd: Command) Controller {
        var c = Controller{};
        c.current.pos.z = c.base_height + cmd.height;
        c.current.pitch = cmd.pitch;
        c.current.roll = cmd.roll;
        return c;
    }

    pub fn pose(self: Controller) body.Pose {
        return self.current;
    }

    pub fn update(self: *Controller, dt_raw: f32, target: Command) void {
        const dt = std.math.clamp(dt_raw, 0, self.max_dt);

        self.cmd.vx = approach(self.cmd.vx, target.vx, self.max_accel * dt);
        self.cmd.vy = approach(self.cmd.vy, target.vy, self.max_accel * dt);
        self.cmd.omega = approach(self.cmd.omega, target.omega, self.max_omega_accel * dt);

        const yaw = self.current.yaw;
        const dx = (self.cmd.vx * @cos(yaw) - self.cmd.vy * @sin(yaw)) * dt;
        const dy = (self.cmd.vx * @sin(yaw) + self.cmd.vy * @cos(yaw)) * dt;

        self.current.pos.x += dx;
        self.current.pos.y += dy;
        self.current.yaw = vec.wrapAngle(yaw + self.cmd.omega * dt);
        self.current.pos.z = self.base_height + target.height;
        self.current.pitch = target.pitch;
        self.current.roll = target.roll;
    }
};

fn approach(current: f32, target: f32, max_delta: f32) f32 {
    const d = std.math.clamp(target - current, -max_delta, max_delta);
    return current + d;
}

test "forward for one second moves the virtual body" {
    var c = Controller.init(.{});
    for (0..200) |_| c.update(0.005, .{ .vx = 0.15 });
    try std.testing.expect(c.pose().pos.x > 0.10);
    try std.testing.expect(c.pose().pos.x < 0.16);
}

test "zero command stops the body" {
    var c = Controller.init(.{});
    for (0..100) |_| c.update(0.005, .{ .vx = 0.15 });
    for (0..100) |_| c.update(0.005, .{});
    const x = c.pose().pos.x;
    for (0..200) |_| c.update(0.005, .{});
    try std.testing.expectApproxEqAbs(x, c.pose().pos.x, 1e-4);
}

test "dt spike is clamped" {
    var c = Controller.init(.{});
    c.update(5.0, .{ .vx = 0.15 });
    try std.testing.expect(c.pose().pos.x < 0.01);
}

test "turning left changes yaw" {
    var c = Controller.init(.{});
    for (0..100) |_| c.update(0.005, .{ .omega = 1.0 });
    try std.testing.expect(c.pose().yaw > 0.2);
}

test "body height follows the command" {
    var c = Controller.init(.{});
    c.update(0.005, .{ .height = -0.02 });
    try std.testing.expectApproxEqAbs(@as(f32, 0.06), c.pose().pos.z, 1e-5);
}

test "negative dt does not move the body backwards" {
    var c = Controller.init(.{});
    for (0..50) |_| c.update(0.005, .{ .vx = 0.15 });
    const x = c.pose().pos.x;
    c.update(-1.0, .{ .vx = 0.15 });
    try std.testing.expect(c.pose().pos.x >= x);
}
