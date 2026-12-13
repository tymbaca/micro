const vec = @import("../vec.zig");

pub const ImuSample = struct {
    /// Ускорение в системе корпуса, м/с².
    accel: vec.Vec3 = .{},
    /// Угловая скорость, рад/с.
    gyro: vec.Vec3 = .{},
    /// Магнитное поле, условные единицы.
    mag: vec.Vec3 = .{},
    pressure_pa: f32 = 0,
    valid: bool = false,
};

pub const Imu = struct {
    ctx: ?*anyopaque = null,
    read_fn: *const fn (?*anyopaque) ImuSample = zero,

    pub fn read(self: Imu) ImuSample {
        return self.read_fn(self.ctx);
    }

    fn zero(_: ?*anyopaque) ImuSample {
        return .{};
    }
};
