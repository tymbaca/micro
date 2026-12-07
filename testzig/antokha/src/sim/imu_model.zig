const std = @import("std");
const vec = @import("hexapod").vec;
const body_mod = @import("hexapod").body;
const World = @import("world.zig").World;
const ImuSample = @import("hexapod").ports.imu.ImuSample;

pub const Noise = struct {
    accel_sigma: vec.Vec3 = .{ .x = 0.05, .y = 0.05, .z = 0.05 },
    gyro_sigma: vec.Vec3 = .{ .x = 0.02, .y = 0.02, .z = 0.02 },
    accel_bias: vec.Vec3 = .{},
    gyro_bias: vec.Vec3 = .{},
};

pub const ImuModel = struct {
    noise: Noise = .{},
    rng: std.Random.DefaultPrng,

    pub fn init(seed: u64) ImuModel {
        return .{ .rng = std.Random.DefaultPrng.init(seed) };
    }

    fn normal(self: *ImuModel) f32 {
        // Сумма 12 равномерных — нормальное распределение с sigma 1.
        var sum: f32 = 0;
        for (0..12) |_| sum += self.rng.random().float(f32);
        return sum - 6.0;
    }

    pub fn sample(self: *ImuModel, w: *const World, dt: f32) ImuSample {
        _ = dt;
        const pose = w.bodyPose();
        const rot = pose.rotation();

        // Специфическая сила: гравитация в системе корпуса.
        const gravity_body = rot.invert().rotateVec(.{ .z = 9.81 });
        const omega_world = w.bodyAngularVelocity();

        var noise_accel = vec.Vec3{
            .x = self.normal() * self.noise.accel_sigma.x,
            .y = self.normal() * self.noise.accel_sigma.y,
            .z = self.normal() * self.noise.accel_sigma.z,
        };
        noise_accel = noise_accel.add(self.noise.accel_bias);

        var noise_gyro = vec.Vec3{
            .x = self.normal() * self.noise.gyro_sigma.x,
            .y = self.normal() * self.noise.gyro_sigma.y,
            .z = self.normal() * self.noise.gyro_sigma.z,
        };
        noise_gyro = noise_gyro.add(self.noise.gyro_bias);

        return .{
            .accel = gravity_body.add(noise_accel),
            .gyro = rot.invert().rotateVec(omega_world).add(noise_gyro),
            .pressure_pa = 101325.0 - 1.2 * pose.pos.z,
            .valid = true,
        };
    }
};

test "standing robot reads gravity on z" {
    var w = try World.init(std.testing.allocator, @import("hexapod").config.default());
    defer w.deinit();
    var imu = ImuModel.init(1234);
    imu.noise = .{};
    for (0..240) |_| w.step(1.0 / 240.0);
    const s = imu.sample(&w, 1.0 / 240.0);
    try std.testing.expectApproxEqAbs(@as(f32, 9.81), s.accel.z, 0.3);
    try std.testing.expect(@abs(s.gyro.z) < 0.05);
}

test "noise is deterministic for a seed" {
    var imu1 = ImuModel.init(7);
    var imu2 = ImuModel.init(7);
    var w = try World.init(std.testing.allocator, @import("hexapod").config.default());
    defer w.deinit();
    const a = imu1.sample(&w, 0.01);
    const b = imu2.sample(&w, 0.01);
    try std.testing.expectEqual(a.accel.x, b.accel.x);
}
